'use strict';
const ROLES = ['generalManager','manager','warehouse','sales','dataEntry'];
const STATUSES = ['created','review','preparing','ready','dispatched','inTransit','delivered','returned','cancelled'];
// Business intent of an order. Kept separate from STATUSES (operational state)
// and from Click shipment states; only 'normal' maps to a plain Click setorder.
const ORDER_TYPES = ['normal','return','exchange','partial_receipt'];
const PERMISSIONS = ['viewAllOrders','editAllOrders','updateOrderStatus','sendToDelivery','viewReports','viewAmounts','manageEmployees','manageCompanies','managePages','viewSync','viewAudit','manageSettings'];
// Administrative hierarchy for employee/password actions. Higher rank may act on
// a strictly lower rank; equal or higher ranks are never administrable by a
// non-general-manager, regardless of permissions. This is the server mirror of
// SessionPolicy.canGrantRole in lib/live/gateway.dart.
const ROLE_RANK = Object.freeze({generalManager:50, manager:40, sales:30, warehouse:20, dataEntry:10});
function canAdministerMember(actor, targetRole) {
  if (!actor || actor.active !== true || !validRole(targetRole)) return false;
  if (actor.role === 'generalManager') return true;
  if (!can(actor, 'manageEmployees')) return false;
  // Only operational staff may be administered by a delegated manager.
  if (!['warehouse','sales','dataEntry'].includes(targetRole)) return false;
  // Strictly-lower rank only: peers and higher roles are out of scope.
  if ((ROLE_RANK[targetRole] || 0) >= (ROLE_RANK[actor.role] || 0)) return false;
  // Sales/warehouse accounts are team-scoped; only a warehouse lead or a
  // reviewer with cross-team visibility may administer them.
  if (['warehouse','sales'].includes(targetRole) &&
      actor.role !== 'warehouse' && !can(actor, 'viewAllOrders')) return false;
  // Warehouse accounts additionally require operational status-change rights.
  if (targetRole === 'warehouse' &&
      actor.role !== 'warehouse' && !can(actor, 'updateOrderStatus')) return false;
  return true;
}
const JORDAN_CITIES = new Set(['عمان','عمّان','إربد','الزرقاء','البلقاء','المفرق','جرش','عجلون','مادبا','الكرك','الطفيلة','معان','العقبة','الأغوار الشمالية','الأغوار الجنوبية']);
const CLOSED = new Set(['delivered','returned','cancelled']);
const REMOTE = new Set(['inTransit','delivered','returned']);
const TRANSITIONS = Object.freeze({
  created:['review','cancelled'], review:['preparing','cancelled'],
  preparing:['ready','cancelled'], ready:['delivered','cancelled'], dispatched:[],
  inTransit:[], delivered:[], returned:[], cancelled:[],
});
function can(user, perm) {return !!(user && user.active === true && (user.role === 'generalManager' || (Array.isArray(user.permissions)&&user.permissions.includes(perm))));}
function validRole(role) {return ROLES.includes(role);}
function validPermissions(perms) {return Array.isArray(perms) && perms.length <= PERMISSIONS.length && perms.every(p=>PERMISSIONS.includes(p));}
function canSeeOrder(user, order) {
  if (!user || user.active !== true) return false;
  if (user.role === 'generalManager' || user.role === 'warehouse' || can(user,'viewAllOrders')) return true;
  return order.createdBy === user.id || (user.role === 'sales' && (Array.isArray(user.authorizedCreatorIds)?user.authorizedCreatorIds.includes(order.createdBy):order.salesSupervisorId === user.id));
}
function canEditOrder(user, order) {
  if (!canSeeOrder(user, order) || !['created','review','preparing','ready'].includes(order.status) || dispatchBlocked(order)) return false;
  if (can(user, 'editAllOrders')) return true;
  return order.createdBy === user.id && ['created','review'].includes(order.status);
}
function allowedTransition(user, order, target) {
  if (!STATUSES.includes(target) || !canSeeOrder(user, order) || dispatchBlocked(order)) return false;
  if (!can(user,'updateOrderStatus') && !['generalManager','warehouse'].includes(user.role)) return false;
  if (target === 'delivered' && (order.status !== 'ready' || order.companyId || order.hasDelivery === true || order.trackingNumber || order.remoteStatus)) return false;
  return (TRANSITIONS[order.status] || []).includes(target);
}
function arabicDigits(value) {
  return String(value??'').replace(/[٠-٩۰-۹]/g,ch=>{
    const code=ch.charCodeAt(0);return String.fromCharCode(48+ (code>=0x6f0 ? code-0x6f0 : code-0x660));
  }).replace(/٫/g,'.');
}
function moneyMinor(value) {
  // Jordanian dinar has 3 decimal units (fils), keep an integer in Firestore.
  if (!['string','number'].includes(typeof value) || !/^\d+(?:\.\d{1,3})?$/.test(arabicDigits(value).trim())) throw new Error('invalid_amount');
  const n = Number(arabicDigits(value));
  if (!Number.isFinite(n) || n < 0 || n > 1000000) throw new Error('invalid_amount');
  return Math.round(n * 1000);
}
function validateOrderFields(data, {legacyCity=null, requireAddress=false} = {}) {
  const text = (key, max, required=true) => {
    const v = typeof data[key] === 'string' ? data[key].trim() : '';
    if (v.length > max || (required && !v)) throw new Error(`invalid_${key}`);
    return v;
  };
  const customer=text('customer',120), phone=text('phone',30), city=text('city',80),
    // A NEW order must carry the detailed street so the single Click
    // `Reciver_Address` always states a complete location (governorate + area +
    // street) and never just «محافظة - منطقة» — exactly the incomplete «العنوان»
    // the store reported. Editing a legacy order that has no street stays
    // possible: `requireAddress` is set true only by the createOrder path, never
    // by updateOrder.
    area=text('area',120), address=text('address',240,requireAddress), description=text('description',500);
  if(!JORDAN_CITIES.has(city) && city!==legacyCity) throw new Error('invalid_city');
  const extraPhone=text('extraPhone',30,false), note=text('note',600,false);
  // Quantity is hidden in the client form; the data field is retained for the
  // Click contract and defaults to 1 when the form does not send one.
  const rawQuantity = data.quantity == null || data.quantity === '' ? 1 : data.quantity;
  if (!['string','number'].includes(typeof rawQuantity)) throw new Error('invalid_quantity');
  const quantity = Number(arabicDigits(rawQuantity));
  if (!Number.isSafeInteger(quantity) || quantity < 1 || quantity > 10000) throw new Error('invalid_quantity');
  // English digits only, exactly 10, for both the primary and the optional phone.
  const phonePattern=/^[0-9]{10}$/;
  const cleanPhone=phone.replace(/[^0-9]/g,'');
  const cleanExtra=extraPhone.replace(/[^0-9]/g,'');
  // Reject any non-English/extra characters so the stored value is exactly 10 English digits.
  if (phone.replace(/[ ()-]/g,'') !== cleanPhone || !phonePattern.test(cleanPhone)) throw new Error('invalid_phone');
  // An empty extra phone is allowed; anything else must be 10 English digits.
  const extraRaw=extraPhone.replace(/[ ()-]/g,'');
  if (extraRaw !== '' && (extraRaw !== cleanExtra || !phonePattern.test(cleanExtra))) throw new Error('invalid_phone');
  const paymentMethod=text('paymentMethod',40,false)||'عند الاستلام';
  if (!['عند الاستلام','مدفوع مسبقاً'].includes(paymentMethod)) throw new Error('invalid_paymentMethod');
  const orderType=text('orderType',40,false)||'normal';
  if(!ORDER_TYPES.includes(orderType)) throw new Error('invalid_order_type');
  return {customer,phone:cleanPhone,city,area,address,description,extraPhone:cleanExtra,note,quantity,amountMinor:moneyMinor(data.amount),paymentMethod,orderType};
}
function validOrderType(value) { return ORDER_TYPES.includes(value); }
// Organization "electronic pages" (Facebook pages the client receives orders on).
// Only name is mandatory; the rest are optional free text/URLs.
function validatePageFields(data={}) {
  const text = (key, max, required=false) => {
    const v = typeof data[key] === 'string' ? data[key].trim() : '';
    if (v.length > max || (required && !v)) throw new Error(`invalid_${key}`);
    return v;
  };
  const name = text('name', 120, true);
  const facebookUrl = text('facebookUrl', 300, false);
  if (facebookUrl && !/^https?:\/\/[^\s]+$/i.test(facebookUrl)) throw new Error('invalid_page_url');
  const logoPath = text('logoPath', 400, false);
  const phone = text('phone', 30, false);
  const whatsapp = text('whatsapp', 30, false);
  const note = text('note', 600, false);
  const cleanDigits = v => v.replace(/[^0-9]/g, '');
  const phoneDigits = cleanDigits(phone), whatsappDigits = cleanDigits(whatsapp);
  if (phone && phoneDigits.length < 7) throw new Error('invalid_page_phone');
  if (whatsapp && whatsappDigits.length < 7) throw new Error('invalid_page_whatsapp');
  return {name, facebookUrl, logoPath, phone, whatsapp, note, phoneDigits, whatsappDigits};
}
function safeStatusMap(obj) {
  if(!obj || typeof obj !== 'object' || Array.isArray(obj)) throw new Error('invalid_status_map');
  const entries = Object.entries(obj);
  if(entries.length > 100) throw new Error('invalid_status_map');
  const map={};
  for(const [key,val] of entries) {
    if(key.length > 80 || !/^[a-zA-Z0-9_.-]{1,80}$/.test(key) || ['__proto__','constructor','prototype'].includes(key) || !['inTransit','delivered','returned','cancelled'].includes(val)) throw new Error('invalid_status_map');
    map[key] = val;
  }
  return map;
}
function dispatchBlocked(order) { return ['sending','sent','needs_review'].includes(order?.dispatchState); }
// Administrative correction is limited to orders that never entered a carrier
// contract. It can never fake Click states or bypass dispatch protection.
// Order is the canonical lifecycle order and MUST match the Flutter
// internalChangeableStatuses list (enforced by internal_status_contract.test.js).
const INTERNAL_CORRECTION_STATUSES = ['created','review','preparing','ready','delivered','cancelled'];
function canCorrectInternalStatus(order) {
  if (!order) return false;
  if (dispatchBlocked(order)) return false;
  // A carrier contract blocks an internal edit, so a manual status move can
  // never desync, cancel or re-send an external shipment. `companyId` alone is
  // NOT a contract: assigning a company does not send the shipment, so an
  // assigned-but-unsent order stays editable.
  if (order.hasDelivery === true || order.trackingNumber || order.clickOrderRef ||
      order.providerOrderId || order.remoteStatus) return false;
  // Allowlist, not blacklist: the CURRENT status must be one of the six internal
  // statuses. A carrier/dispatch status (dispatched/inTransit/returned) or any
  // unknown/legacy value is refused, so an internal edit can never silently
  // overwrite a state the internal flow does not own.
  if (!INTERNAL_CORRECTION_STATUSES.includes(order.status)) return false;
  return true;
}
function correctionTargets(order) {
  if (!canCorrectInternalStatus(order)) return [];
  return INTERNAL_CORRECTION_STATUSES.filter(target => {
    if (target === order.status) return false;
    // Internal completion keeps the same prerequisite as the normal flow.
    if (target === 'delivered') return order.status === 'ready' && !order.companyId;
    return true;
  });
}
// Unrestricted internal status changes (bulk/single). Any valid internal status
// may be set from any other one, at any time — including AFTER a confirmed
// dispatch, because the internal status is a separate field from the carrier
// lifecycle and editing it never touches an external shipment. The only guard
// is an in-flight or undetermined SEND (dispatchState sending/sent? no: sent is
// confirmed and editable; only sending/needs_review are unsafe to edit while a
// send is unresolved). Returns null when allowed, or a short reason otherwise.
function internalStatusChangeReason(user, order, target) {
  if (!order) return 'not-found';
  if (!INTERNAL_CORRECTION_STATUSES.includes(target)) return 'invalid_status';
  if (!canSeeOrder(user, order)) return 'permission-denied';
  if (!can(user, 'updateOrderStatus') &&
      !['generalManager', 'warehouse'].includes(user.role)) return 'permission-denied';
  // Never mutate an order while a send is in flight or undetermined. A sent
  // order (dispatchState 'sent') IS editable: only its internal status changes.
  if (['sending', 'needs_review'].includes(order.dispatchState)) return 'dispatch_active';
  // The current internal status must be resolvable (guards unknown/legacy
  // carrier states from being silently overwritten).
  if (internalStatusOf(order) === null) return 'unknown_internal_status';
  return null;
}
function canChangeInternalStatus(user, order, target) {
  return internalStatusChangeReason(user, order, target) === null;
}
// The order's INTERNAL status, independent of the carrier/dispatch lifecycle.
// New writes set `internalStatus`; legacy orders only have `status`. A legacy
// carrier status (dispatched/inTransit/returned) is NOT an internal status, so
// it resolves to null and the caller must fall back to a legacy-safe view.
function internalStatusOf(order) {
  if (!order) return null;
  if (typeof order.internalStatus === 'string' && INTERNAL_CORRECTION_STATUSES.includes(order.internalStatus)) return order.internalStatus;
  if (INTERNAL_CORRECTION_STATUSES.includes(order.status)) return order.status;
  return null;
}
// Manual internal delivery confirmation (the accounting step). «تم التسليم»
// is an internal, accounting decision taken by a human after reviewing the
// delivery company's statement; it is NEVER derived from a carrier status
// change. These bounds guard the optional statement reference, note and
// financial difference an operator may attach. Every field is optional, and a
// missing/invalid value is rejected rather than silently dropped.
const DELIVERY_CONFIRMATION_SOURCE = 'internal_review';
const MAX_STATEMENT_REF = 80;
const MAX_CONFIRMATION_NOTE = 300;
// Money is stored in thousandths (order_view exposes amountMinor/1000). The
// difference is bounded so a typo can never store an absurd number.
const MAX_DIFFERENCE_MINOR = 1e11;
function validateDeliveryConfirmation(meta) {
  const source = meta && typeof meta === 'object' && !Array.isArray(meta) ? meta : {};
  const statementRef = typeof source.statementRef === 'string' ? source.statementRef.trim() : '';
  if (statementRef.length > MAX_STATEMENT_REF) throw new Error('invalid_statement_ref');
  const note = typeof source.note === 'string' ? source.note.trim() : '';
  if (note.length > MAX_CONFIRMATION_NOTE) throw new Error('invalid_confirmation_note');
  let differenceMinor = null;
  const raw = source.differenceMinor;
  if (raw !== undefined && raw !== null && raw !== '') {
    const n = typeof raw === 'number' ? raw : Number(raw);
    if (!Number.isSafeInteger(n) || Math.abs(n) > MAX_DIFFERENCE_MINOR) throw new Error('invalid_difference');
    differenceMinor = n;
  }
  return {statementRef, note, differenceMinor};
}
// Carrier-deletion monitoring. `confirmed` means the delivery company itself
// signalled that the shipment no longer exists, or an authorized employee
// documented it from the company statement; `needs_review` is an unresolved
// suspicion kept out of the confirmed count. Nothing here is ever derived from a
// connection failure or from a single empty response.
const CARRIER_DELETION_STATES = ['needs_review', 'confirmed'];
const CARRIER_DELETION_SOURCES = ['manual', 'click_integration'];
const MAX_DELETION_REASON = 200;
const MAX_DELETION_NOTE = 300;
function validateCarrierDeletionSignal(meta) {
  const source = meta && typeof meta === 'object' && !Array.isArray(meta) ? meta : {};
  const state = typeof source.state === 'string' ? source.state.trim() : '';
  if (!CARRIER_DELETION_STATES.includes(state)) throw new Error('invalid_deletion_state');
  const origin = typeof source.source === 'string' && source.source.trim() ? source.source.trim() : 'manual';
  if (!CARRIER_DELETION_SOURCES.includes(origin)) throw new Error('invalid_deletion_source');
  // An automated integration observation can NEVER confirm a deletion on its own:
  // one missing response is a suspicion, not proof, and only an accountable human
  // (or a provider-confirmed deletion) may move it to `confirmed`.
  if (origin === 'click_integration' && state === 'confirmed') throw new Error('integration_requires_manual_confirmation');
  const reason = typeof source.reason === 'string' ? source.reason.trim() : '';
  if (!reason || reason.length > MAX_DELETION_REASON) throw new Error('invalid_deletion_reason');
  const note = typeof source.note === 'string' ? source.note.trim() : '';
  if (note.length > MAX_DELETION_NOTE) throw new Error('invalid_deletion_note');
  return {state, source: origin, reason, note};
}
// Who may create/confirm/clear a carrier-deletion record. It is an accounting
// control, so it is limited to the general manager, managers and the sync
// monitoring permission — never every list viewer.
function canManageCarrierDeletion(user) {
  if (!user) return false;
  return user.role === 'generalManager' || user.role === 'manager' || can(user, 'viewSync');
}
function canResolveDispatch(order, now=Date.now()) {
  // Dispatch may start from ANY internal status, so an uncertain/in-flight send
  // is resolvable regardless of the internal status (no 'ready' requirement).
  return (order?.dispatchState==='needs_review' ||
    (order?.dispatchState==='sending' && Number.isFinite(order.dispatchLockUntil?.toMillis?.()) && order.dispatchLockUntil.toMillis()<=now));
}
function documentId(value) {
  if (typeof value!=='string' || !/^[a-zA-Z0-9_-]{1,140}$/.test(value)) throw new Error('invalid_document_id');
  return value;
}
module.exports={ROLES,STATUSES,ORDER_TYPES,PERMISSIONS,ROLE_RANK,CLOSED,REMOTE,TRANSITIONS,JORDAN_CITIES,can,canSeeOrder,canEditOrder,allowedTransition,validRole,validPermissions,validOrderType,validateOrderFields,validatePageFields,safeStatusMap,arabicDigits,dispatchBlocked,canResolveDispatch,documentId,canAdministerMember,canCorrectInternalStatus,correctionTargets,INTERNAL_CORRECTION_STATUSES,internalStatusChangeReason,canChangeInternalStatus,internalStatusOf,DELIVERY_CONFIRMATION_SOURCE,validateDeliveryConfirmation,MAX_STATEMENT_REF,MAX_CONFIRMATION_NOTE,MAX_DIFFERENCE_MINOR,CARRIER_DELETION_STATES,CARRIER_DELETION_SOURCES,validateCarrierDeletionSignal,canManageCarrierDeletion,MAX_DELETION_REASON,MAX_DELETION_NOTE};
