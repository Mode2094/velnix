'use strict';
const {can,canEditOrder,allowedTransition,STATUSES,dispatchBlocked,canResolveDispatch,correctionTargets,CARRIER_DELETION_STATES,canManageCarrierDeletion}=require('./policy');
const {shippingStatus,isApiConfirmed,isExceptionStatus}=require('./shipping_status');
const {displayStateOf,displayKindOf,displayStateIsStale}=require('./display_status');
const safeDate=v=>v?.toDate?.()?.toISOString?.() ?? null;
// A non-blocking operational warning derived from two independent facts. It
// never changes either one: the internal status stays the store's accounting
// state and the carrier shipment stays whatever Click reports.
function carrierAttention(o,internal){
  if(internal==='cancelled'&&o.deliveryAccepted===true){
    const stage=o.shippingStatus;
    const closed=['cancelled','returned','partiallyReturned','returnedWarehouse','clientReceivedReturn'].includes(stage);
    if(!closed)return {kind:'cancelled_with_active_shipment',message:'الطلب ملغي داخليًا لكن شحنة شركة التوصيل ما زالت نشطة. راجع البوابة وألغِ الشحنة يدويًا إن لزم؛ لن يُلغى شيء تلقائيًا.'};
  }
  return null;
}
function publicOrder(d) {
  const o=d.data();
  const internal=require('./policy').internalStatusOf(o);
  // The ONE derived operational state for the all-store views (status column,
  // filters, counters, cards). Derived from existing fields on every read; it
  // never overwrites `status`/`internalStatus` and never invents a carrier state.
  const displayState=displayStateOf(o);
  return {id:d.id,orderNumber:o.orderNumber||null,barcodeValue:o.barcodeValue||`VNX-${d.id}`,customer:o.customer,phone:o.phone,extraPhone:o.extraPhone||'',city:o.city,area:o.area,
    address:o.address,description:o.description,quantity:o.quantity,amount:o.amountMinor/1000,
    pageId:o.pageId||null,pageName:o.pageName||null,pageFacebookUrl:o.pageFacebookUrl||null,
    pagePhone:o.pagePhone||'',pageWhatsapp:o.pageWhatsapp||'',orderType:o.orderType||'normal',
    paymentMethod:o.paymentMethod,note:o.note||'',status:o.status,internalStatus:require('./policy').internalStatusOf(o),createdBy:o.createdBy,createdByName:o.createdByName,
    displayState,displayKind:displayKindOf(displayState),displayStale:displayStateIsStale(o),
    companyId:o.companyId||null,trackingNumber:o.trackingNumber||null,remoteStatus:o.remoteStatus||null,providerOrderId:o.providerOrderId||null,
    clickOrderRef:o.clickOrderRef||null,clickClientSerial:o.clickClientSerial||null,clickStatusRaw:o.clickStatusRaw||null,clickStatusDate:o.clickStatusDate||null,
    clickStatusNote:o.clickStatusNote||null,clickAmounts:o.clickAmounts||null,shippingStatus:shippingStatus(o.shippingStatus),shippingStatusSource:o.shippingStatusSource||null,shippingStatusUpdatedAt:safeDate(o.shippingStatusUpdatedAt),
    clickStatusVerified:o.clickStatusVerified===true||isApiConfirmed(o.shippingStatus),shippingStatusIsException:isExceptionStatus(o.shippingStatus),completionSource:o.completionSource||null,
    // Manual accounting confirmation of «تم التسليم» (who/when + optional
    // statement reference, note and financial difference). Never derived from a
    // carrier status; null when the order was not manually confirmed.
    internalCompletion:o.internalCompletion&&typeof o.internalCompletion==='object'
      ? {source:o.internalCompletion.source||'internal_review',confirmedBy:o.internalCompletion.confirmedBy||null,
        confirmedByName:o.internalCompletion.confirmedByName||'',confirmedAt:safeDate(o.internalCompletion.confirmedAt),
        statementRef:o.internalCompletion.statementRef||null,note:o.internalCompletion.note||null,
        differenceMinor:Number.isSafeInteger(o.internalCompletion.differenceMinor)?o.internalCompletion.differenceMinor:null}
      : null,
    syncError:o.syncError||null,lastSyncAt:safeDate(o.lastSyncAt),lastSyncAttemptAt:safeDate(o.lastSyncAttemptAt),dispatchState:o.dispatchState||'idle',revision:o.revision||0,
    // Carrier acceptance is deliberately separate from `deliveryAccepted`:
    // the boolean keeps its historical "shipment exists" meaning, while this
    // field distinguishes «بانتظار اعتماد Click» from «تم اعتمادها».
    clickAcceptanceState:o.clickAcceptanceState||null,clickSyncState:o.clickSyncState||null,
    clickSyncHttpStatus:Number.isInteger(o.clickSyncHttpStatus)?o.clickSyncHttpStatus:null,
    // Structured cause of the last failed Click read (e.g. click_not_found),
    // the capped provider envelope text, and whether the stored carrier state
    // is the last confirmed one that could not be refreshed. Display only.
    clickSyncFailureReason:typeof o.clickSyncFailureReason==='string'?o.clickSyncFailureReason:null,
    clickSyncVendorMessage:typeof o.clickSyncVendorMessage==='string'?o.clickSyncVendorMessage:null,
    clickSyncUnverified:o.clickSyncUnverified===true,
    dispatchReviewReason:o.dispatchReviewReason||null,carrierAttention:carrierAttention(o,internal),
    // Carrier-deletion monitoring (control view). A snapshot of the carrier facts
    // kept at detection time; null when the order was never flagged. Display only
    // — it never changes the order's status, amounts or `deliveryAccepted`.
    carrierDeletion:o.carrierDeletion&&typeof o.carrierDeletion==='object'&&CARRIER_DELETION_STATES.includes(o.carrierDeletion.state)
      ? {state:o.carrierDeletion.state,source:o.carrierDeletion.source||'manual',reason:o.carrierDeletion.reason||'',note:o.carrierDeletion.note||'',
        companyId:o.carrierDeletion.companyId||null,lastKnownShippingStatus:o.carrierDeletion.lastKnownShippingStatus||null,
        lastKnownShippingStatusAt:safeDate(o.carrierDeletion.lastKnownShippingStatusAt),trackingNumber:o.carrierDeletion.trackingNumber||null,
        shipmentReference:o.carrierDeletion.shipmentReference||null,detectedAt:safeDate(o.carrierDeletion.detectedAt),
        confirmedAt:safeDate(o.carrierDeletion.confirmedAt),confirmedBy:o.carrierDeletion.confirmedBy||null,confirmedByName:o.carrierDeletion.confirmedByName||''}
      : null,
    createdAt:safeDate(o.createdAt),updatedAt:safeDate(o.updatedAt)};
}
function orderForUser(user,d) {
  const source=d.data();
  const data=publicOrder(d);
  if(!can(user,'viewAmounts') && source.createdBy!==user.id){delete data.amount;delete data.clickAmounts;
    // The recorded financial difference is an amount too: hide it for callers
    // who may not see amounts, keeping the statement reference/note visible.
    if(data.internalCompletion)delete data.internalCompletion.differenceMinor;}
  const internal=require('./policy').internalStatusOf(source);
  // Dispatch is offered from ANY internal status once a company is assigned and
  // no send is in flight/undetermined. It is not limited to 'ready'.
  const canDispatch=can(user,'sendToDelivery')&&!!source.companyId&&!dispatchBlocked(source)&&!['sending','needs_review'].includes(source.dispatchState);
  data.actions={
    edit:canEditOrder(user,source),
    statuses:STATUSES.filter(target=>allowedTransition(user,source,target)),
    assign:can(user,'sendToDelivery')&&!dispatchBlocked(source)&&internal!==null,
    dispatch:canDispatch,
    resolve:user.role==='generalManager'&&canResolveDispatch(source),
    corrections:user.role==='generalManager'?correctionTargets(source):[],
    carrierDeletion:canManageCarrierDeletion(user),
  };
  return data;
}
module.exports={publicOrder,orderForUser};
