'use strict';
const {arabicDigits, documentId, STATUSES, ORDER_TYPES, JORDAN_CITIES, CARRIER_DELETION_STATES}=require('./policy');
const {SHIPPING_STATUSES}=require('./shipping_status');
const {isDisplayState,displayStateOf,carrierStateOf,DISPLAY_REVIEW}=require('./display_status');
function normalizeCustomer(value) {
  return String(value||'').normalize('NFKC').toLocaleLowerCase('ar').trim()
    .replace(/[أإآ]/g,'ا').replace(/ى/g,'ي').replace(/ة/g,'ه').replace(/\s+/g,' ');
}
function searchDigits(value) { return arabicDigits(value).replace(/\D/g,''); }
// Whether a carrier CONFIRMED accepting the shipment. This is the SINGLE source
// of truth used by listOrders, searchOrders and dashboardStats so the queues and
// their counters always agree.
//
// The durable, indexable proof is the boolean `deliveryAccepted`, written by
// every real acceptance transition (dispatch success, manager resolution,
// reconcile, an API-confirmed sync) and set false at creation. Assignment alone
// is NOT acceptance. A bare `clickOrderRef` is NOT acceptance on its own: it is
// persisted BEFORE the vendor call and may accompany an unconfirmed attempt, so
// it never counts here.
function deliveryAccepted(order) {
  return !!(order && order.deliveryAccepted === true);
}
// A best-effort classification for LEGACY records written before the boolean
// existed, used ONLY by the backfill tool (never by the live queues, so the
// dashboard aggregate and the lists can never disagree). A legacy shipment is
// accepted only when a genuine carrier marker proves it: a confirmed Click API
// read, a real policy id assigned on acceptance, or a carrier tracking number.
function legacyDeliveryAccepted(order) {
  if (!order) return false;
  // An explicit durable value always wins over every heuristic.
  if (typeof order.deliveryAccepted === 'boolean') return order.deliveryAccepted;
  // When the dispatch lifecycle is known, only a confirmed 'sent' is accepted;
  // sending/needs_review/idle (or an empty string) are never acceptance, even
  // with a persisted reference that may predate acceptance.
  if (order.dispatchState === 'sent') return true;
  if (typeof order.dispatchState === 'string') return false;
  // True legacy records (no dispatchState key at all) rely on a genuine carrier
  // marker only.
  return order.shippingStatusSource === 'click_api' ||
    (typeof order.providerOrderId !== 'undefined' && order.providerOrderId !== null) ||
    (typeof order.trackingNumber === 'string' && order.trackingNumber.length > 0);
}
// Dispatch-state filter groups exposed to the UI, mapping to concrete
// `dispatchState` values. Kept in one place so the client and server agree.
const DISPATCH_GROUPS = Object.freeze({
  idle: ['idle'],
  sending: ['sending'],
  sent: ['sent'],
  review: ['needs_review'],
});
function parseFilters(data={}) {
  const filters={status:data.status||null,bucket:data.bucket||'all',companyId:data.companyId||null,createdBy:data.createdBy||null,
    pageId:data.pageId||null,orderType:data.orderType||null,city:data.city||null,area:data.area||null,
    dispatch:data.dispatch||null,shippingStatus:data.shippingStatus||null,display:data.display||null,unshipped:null,phone:null,barcode:null,product:null,note:null,deletion:null};
  if(filters.status&&!STATUSES.includes(filters.status))throw Error('invalid_status');
  // Delivery-company states are its own vocabulary, never an internal status.
  if(filters.shippingStatus&&!SHIPPING_STATUSES.includes(filters.shippingStatus))throw Error('invalid_shipping_status');
  // The ALL-store display facet: one operational state per order (internal
  // status, carrier state, unresolved send, or sent-but-unconfirmed). Validated
  // here so a typo can never silently widen a list.
  if(filters.display&&!isDisplayState(filters.display))throw Error('invalid_display_status');
  // `unshipped` selects orders assigned to a company whose shipment was never
  // confirmed as sent (no carrier link / API state): assignment is not sending.
  if(data.unshipped===true)filters.unshipped=true;
  if(!['all','delivery','internal'].includes(filters.bucket))throw Error('invalid_bucket');
  for(const key of ['companyId','createdBy'])if(filters[key])documentId(filters[key]);
  if(filters.pageId)documentId(filters.pageId);
  if(filters.orderType&&!ORDER_TYPES.includes(filters.orderType))throw Error('invalid_order_type');
  if(filters.city&&!JORDAN_CITIES.has(filters.city))throw Error('invalid_city');
  if(filters.area){filters.area=String(filters.area).trim().slice(0,120);if(!filters.area)filters.area=null;}
  if(filters.dispatch&&!Object.keys(DISPATCH_GROUPS).includes(filters.dispatch))throw Error('invalid_dispatch');
  // Carrier-deletion monitoring is an independent control facet, orthogonal to
  // the acceptance buckets: it narrows to the orders a carrier match flagged as
  // deleted (`confirmed`), those still awaiting verification (`needs_review`), or
  // either (`any`). It never changes an order's bucket.
  if(data.deletion!=null&&data.deletion!==''&&data.deletion!=='all'){
    if(!['confirmed','needs_review','any'].includes(data.deletion))throw Error('invalid_deletion_filter');
    filters.deletion=data.deletion;
  }
  const textFilter=(key,max)=>{
    const raw=data[key];
    if(raw==null||raw==='')return null;
    const value=String(raw).trim();
    if(!value||value.length>max)throw Error('invalid_'+key+'_filter');
    return value;
  };
  filters.barcode=textFilter('barcode',140);
  filters.product=textFilter('product',120);
  filters.note=textFilter('note',120);
  const rawPhone=textFilter('phone',30);
  if(rawPhone){filters.phone=searchDigits(rawPhone);if(filters.phone.length<3)throw Error('invalid_phone_filter');}
  for(const key of ['from','to','sentFrom','sentTo']) {
    if(data[key]!=null) {
      if(typeof data[key]!=='string'||!/^\d{4}-\d{2}-\d{2}T/.test(data[key])||!Number.isFinite(Date.parse(data[key])))throw Error('invalid_date');
      filters[key]=new Date(data[key]);
    }
  }
  if(filters.from&&filters.to&&filters.from>=filters.to)throw Error('invalid_date_range');
  if(filters.sentFrom&&filters.sentTo&&filters.sentFrom>=filters.sentTo)throw Error('invalid_date_range');
  // Amount range in JOD (converted to integer fils). Only applied when the
  // caller is authorized to view amounts (enforced by the callable, not here).
  for(const key of ['amountMin','amountMax']) {
    if(data[key]!=null&&data[key]!=='') {
      const n=Number(arabicDigits(data[key]));
      if(!Number.isFinite(n)||n<0||n>1000000)throw Error('invalid_amount');
      filters[key]=Math.round(n*1000);
    }
  }
  if(filters.amountMin!=null&&filters.amountMax!=null&&filters.amountMin>filters.amountMax)throw Error('invalid_amount_range');
  return filters;
}
function applyFilters(query,filters) {
  if(filters.status)query=query.where('status','==',filters.status);
  // The bucket is an ACCEPTANCE partition (confirmed carrier acceptance vs not),
  // which cannot be expressed as a single indexed equality over legacy records,
  // so it is applied in-memory by matchingFilters over an already-scoped page.
  if(filters.companyId)query=query.where('companyId','==',filters.companyId);
  if(filters.createdBy)query=query.where('createdBy','==',filters.createdBy);
  // A delivery-company state is indexed on its own facet so it never narrows
  // (or is narrowed by) the internal status.
  if(filters.shippingStatus)query=query.where('shippingStatus','==',filters.shippingStatus);
  // The display facet is a derived state: push down the ONE indexed predicate
  // that is implied by it (status, dispatchState or shippingStatus) and let
  // matchingFilters apply the exact derived condition. This keeps the scan
  // narrow while the returned set stays byte-for-byte the set the counter counted.
  if(filters.display){
    if(STATUSES.includes(filters.display))query=query.where('status','==',filters.display);
    else if(filters.display===DISPLAY_REVIEW)query=query.where('dispatchState','==','needs_review');
    else {
      const state=carrierStateOf(filters.display);
      if(state)query=query.where('shippingStatus','==',state);
    }
  }
  // pageId/orderType are pushed down (indexed with createdAt). city/area/amount
  // and the dispatch group are applied in-memory by matchingFilters to avoid an
  // index explosion; they only narrow an already-scoped, bounded page.
  if(filters.pageId)query=query.where('pageId','==',filters.pageId);
  if(filters.orderType)query=query.where('orderType','==',filters.orderType);
  if(filters.from)query=query.where('createdAt','>=',filters.from);
  if(filters.to)query=query.where('createdAt','<',filters.to);
  return query;
}
function matchingFilters(order,filters) {
  if(filters.status&&order.status!==filters.status)return false;
  // The ALL-store display facet: the SAME derived classifier the counters, the
  // cards and the status column use, so a list always matches its counter.
  if(filters.display&&displayStateOf(order)!==filters.display)return false;
  // Delivery-company state matched separately; an unassigned order has none.
  if(filters.shippingStatus&&(order.shippingStatus||null)!==filters.shippingStatus)return false;
  // Assignment is not sending: `unshipped` keeps only assigned orders whose
  // shipment was never confirmed (no carrier link, tracking or API state).
  if(filters.unshipped){
    if(!order.companyId)return false;
    if(order.shippingStatus||order.clickOrderRef||order.providerOrderId||
       order.trackingNumber||(order.dispatchState&&order.dispatchState!=='idle'))return false;
  }
  // Buckets partition by CONFIRMED CARRIER ACCEPTANCE, not by assignment:
  //   delivery = the carrier accepted the shipment; internal = not yet accepted.
  if(filters.bucket==='delivery'&&!deliveryAccepted(order))return false;
  if(filters.bucket==='internal'&&deliveryAccepted(order))return false;
  if(filters.companyId&&order.companyId!==filters.companyId)return false;
  if(filters.createdBy&&order.createdBy!==filters.createdBy)return false;
  if(filters.pageId&&order.pageId!==filters.pageId)return false;
  if(filters.orderType&&(order.orderType||'normal')!==filters.orderType)return false;
  if(filters.city&&order.city!==filters.city)return false;
  if(filters.area&&!(String(order.area||'').includes(filters.area)))return false;
  if(filters.dispatch&&!DISPATCH_GROUPS[filters.dispatch].includes(order.dispatchState||'idle'))return false;
  // Carrier-deletion control facet, applied in memory like the acceptance
  // buckets so no index is needed and the state can never leak into a normal
  // list. A missing/legacy record has no state and simply does not match.
  if(filters.deletion){
    const state=order.carrierDeletion&&order.carrierDeletion.state;
    if(filters.deletion==='any'){if(!CARRIER_DELETION_STATES.includes(state))return false;}
    else if(state!==filters.deletion)return false;
  }
  if(filters.amountMin!=null&&(Number(order.amountMinor)||0)<filters.amountMin)return false;
  if(filters.amountMax!=null&&(Number(order.amountMinor)||0)>filters.amountMax)return false;
  // Independent free-text conditions (phone digits / barcode / product / note).
  if(filters.phone){
    // Each phone is matched independently. Concatenating primary+extra would
    // let a query made of the primary's tail and the extra's head match a
    // number that exists in neither field.
    const primary=String(order.phone||'').replace(/\D/g,'');
    const extra=String(order.extraPhone||'').replace(/\D/g,'');
    if(!primary.includes(filters.phone)&&!extra.includes(filters.phone))return false;
  }
  if(filters.barcode){
    const refs=(String(order.barcodeValue||'')+' '+String(order.orderNumber||'')).toUpperCase();
    if(!refs.includes(String(filters.barcode).toUpperCase()))return false;
  }
  if(filters.product&&!normalizeCustomer(order.description).includes(normalizeCustomer(filters.product)))return false;
  if(filters.note&&!normalizeCustomer(order.note).includes(normalizeCustomer(filters.note)))return false;
  const time=order.createdAt?.toDate?.()||order.createdAt;
  if(filters.from&&(!time||time<filters.from))return false;
  if(filters.to&&(!time||time>=filters.to))return false;
  // Dispatch (send-to-carrier) time is only written on successful/linked
  // shipments; legacy orders without sentAt do not match a dispatch date range.
  if(filters.sentFrom||filters.sentTo){
    const sent=order.sentAt?.toDate?.()||order.sentAt;
    if(!sent)return false;
    if(filters.sentFrom&&sent<filters.sentFrom)return false;
    if(filters.sentTo&&sent>=filters.sentTo)return false;
  }
  return true;
}
module.exports={normalizeCustomer,searchDigits,parseFilters,applyFilters,matchingFilters,DISPATCH_GROUPS,deliveryAccepted,legacyDeliveryAccepted};

