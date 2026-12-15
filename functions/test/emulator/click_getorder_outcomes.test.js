'use strict';
/*
 * Isolated outcomes of the read-only Click `getorder` sync. Confirmed live
 * contract (2026-12-15, admin.clickdelivery.org/Client):
 *
 *   success                 -> HTTP 200 {"result":{...}}            -> state applied
 *   not-found (deleted/     -> HTTP 400 {"error":"لا يوجد بيانات لهذا الكود"}
 *     wrong reference)                                               -> manual review, state kept
 *   generic rejection       -> HTTP 400 {"error":{"Message":...}}    -> manual review, state kept
 *   auth                     -> HTTP 401/403                          -> manual review, no retry
 *   transient outage         -> HTTP 500 / timeout                    -> bounded retry
 *   unknown carrier status   -> HTTP 200 with an unmapped label       -> manual review
 *
 * Every path proves: setorder is NEVER called (no resend), the internal status
 * (status/internalStatus) is NEVER changed, the last confirmed carrier state is
 * kept, and a completed read supersedes the failure markers.
 */
const {test,before,after}=require('node:test'),assert=require('node:assert/strict');
if(!process.env.FIRESTORE_EMULATOR_HOST)throw Error('Firestore emulator required');
process.env.GCLOUD_PROJECT='demo-velnix';process.env.ALLOWED_DELIVERY_HOSTS='local-contract.example';
const delivery=require('../../src/delivery');
delivery.decryptSecret=async()=>'local-fixture-token';
// Patch the transport BEFORE requiring index.js so the destructured import uses it.
const clickDelivery=require('../../src/click_delivery');
let readCalls=0,readImpl=null,sendCalls=0,lastReadArgs=null;
const readClickOrderOriginal=clickDelivery.readClickOrder;
clickDelivery.readClickOrder=async(company,ref,userId,transport,opts)=>{readCalls++;lastReadArgs={ref,userId};return readImpl();};
clickDelivery.sendClickOrder=async()=>{sendCalls++;throw Error('setorder must never be called by a status sync');};
const functions=require('../../src/index');
const {getFirestore,Timestamp}=require('firebase-admin/firestore'),{getApp,deleteApp}=require('firebase-admin/app');
const db=getFirestore();
const auth={uid:'read_gm',token:{email_verified:true,firebase:{sign_in_provider:'google.com'}}};
const sync=id=>functions.syncClickOrder.run({auth,data:{id}});

const NOT_FOUND_MESSAGE='لا يوجد بيانات لهذا الكود';
const OK={status:200,json:{result:{Stat_App_Nm:'في مخزن الشحن',Status_Date:'2026-12-15T00:00:00',Ord_Status_Note:'x',Ord_Amt_Duo:0,Ord_Ship_Discount:0,Ord_Will_Pay_Amt:5}}};
const NOT_FOUND={status:400,json:{error:NOT_FOUND_MESSAGE}};
const REJECTED={status:400,json:{error:{Message:"The cast to value type 'System.Int64' failed"}}};
const AUTH={status:401,json:{error:{Message:'بيانات مستخدم غير صحيحة'}}};
const AUTH_FORBIDDEN={status:403,json:{}};
const SERVER={status:500,json:{}};
const UNKNOWN_STATUS={status:200,json:{result:{Stat_App_Nm:'حالة جديدة غير معروفة',Status_Date:'2026-12-15T00:00:00'}}};
const TIMEOUT=()=>{throw Object.assign(new Error('aborted'),{name:'AbortError'});};

before(async()=>{
  await db.doc('members/read_gm').set({name:'Read GM',role:'generalManager',active:true,permissions:[]});
  await db.doc('companies/click_read').set({name:'Click Read',provider:'click_delivery_v1',apiUrl:'https://admin.clickdelivery.org/Client',clickUserId:1603,clickSendEnabled:true,enabled:true,archived:false,statusMap:{}});
});
after(async()=>{clickDelivery.readClickOrder=readClickOrderOriginal;await db.terminate();await deleteApp(getApp());});

// A Click-linked order. `confirmed` marks it as already carrying a real Click
// read (so a not-found is a deterministic removal); otherwise it was never
// API-confirmed and a not-found may be a fresh creation still settling.
async function link(id,{confirmed=true,extra={}}={}){
  const ref=db.doc('orders/'+id);
  const base={customer:'عميل القراءة',phone:'0779557077',city:'عمان',area:'وسط',address:'شارع',description:'طرد',quantity:1,amountMinor:1000,
    createdBy:'read_gm',status:'dispatched',dispatchState:'sent',companyId:'click_read',clickOrderRef:'VNX-'+id,
    revision:0,nextClickSyncAt:Timestamp.fromMillis(Date.now()-1000),...extra};
  if(confirmed){base.shippingStatus='awaitingPickup';base.shippingStatusSource='click_api';base.clickStatusRaw='قيد انتظار الموافقة';}
  await ref.set(base);
  return ref;
}
const fresh=async id=>(await db.doc('orders/'+id).get()).data();

test('a successful read applies the carrier state without touching the internal status',async()=>{
  readCalls=0;sendCalls=0;readImpl=async()=>OK;
  const ref=await link('read_ok',{confirmed:false});
  const result=await sync('read_ok');
  assert.equal(result.ok,true);
  assert.equal(readCalls,1);
  assert.equal(lastReadArgs.ref,'VNX-read_ok','the exact merchant reference is sent to Click');
  const d=await fresh('read_ok');
  assert.equal(d.shippingStatus,'carrierWarehouse');
  assert.equal(d.shippingStatusSource,'click_api');
  assert.equal(d.clickSyncState,'ok');
  assert.equal(d.status,'dispatched','the internal status is never changed by a carrier read');
  assert.equal(d.clickSyncUnverified??null,null,'a completed read clears any unverifed marker');
  assert.equal(sendCalls,0,'a status sync never re-sends');
});

test('a 400 not-found on a previously-confirmed reference is manual_review with the precise cause',async()=>{
  readCalls=0;sendCalls=0;readImpl=async()=>NOT_FOUND;
  await link('read_notfound');
  await assert.rejects(sync('read_notfound'),{code:'unavailable'});
  assert.equal(readCalls,1,'one deterministic read is enough');
  const d=await fresh('read_notfound');
  assert.equal(d.clickSyncState,'manual_review');
  assert.equal(d.clickSyncFailureReason,'click_not_found');
  assert.equal(d.clickSyncHttpStatus,400);
  assert.equal(d.clickSyncVendorMessage,NOT_FOUND_MESSAGE);
  assert.equal(d.clickSyncUnverified,true,'the stored state is flagged as the last confirmed one');
  assert.equal(d.shippingStatus,'awaitingPickup','the last confirmed carrier state is kept, not overwritten');
  assert.equal(d.shippingStatusSource,'click_api');
  assert.equal(d.status,'dispatched','the internal status is untouched');
  assert.equal(d.nextClickSyncAt,null,'the automatic sweep is stopped');
  assert.match(d.syncError,/يجد شحنة بهذا المرجع/);
  assert.equal(sendCalls,0);
});

test('a 400 not-found on a never-confirmed reference gets exactly one confirmation read',async()=>{
  readCalls=0;readImpl=async()=>NOT_FOUND;
  await link('read_notfound_fresh',{confirmed:false});
  await assert.rejects(sync('read_notfound_fresh'),{code:'unavailable'});
  let d=await fresh('read_notfound_fresh');
  assert.equal(d.clickSyncState,'retrying','a fresh reference is retried once before stopping');
  assert.equal(d.clickSyncFailures,1);
  assert.ok(d.nextClickSyncAt,'a confirmation read is scheduled');
  await assert.rejects(sync('read_notfound_fresh'),{code:'unavailable'});
  d=await fresh('read_notfound_fresh');
  assert.equal(d.clickSyncState,'manual_review');
  assert.equal(d.clickSyncFailures,2);
  assert.equal(d.clickSyncFailureReason,'click_not_found');
  assert.equal(sendCalls,0);
});

test('a 400 generic rejection is classified as a rejection, not a not-found and not a drop',async()=>{
  readImpl=async()=>REJECTED;
  await link('read_rejected');
  await assert.rejects(sync('read_rejected'),{code:'unavailable'});
  let d=await fresh('read_rejected');
  assert.equal(d.clickSyncFailureReason,'click_rejected');
  assert.equal(d.shippingStatus,'awaitingPickup');
  await assert.rejects(sync('read_rejected'),{code:'unavailable'});
  d=await fresh('read_rejected');
  assert.equal(d.clickSyncState,'manual_review');
  assert.equal(d.status,'dispatched');
});

test('a 401 and a 403 are auth failures that stop the sweep immediately',async()=>{
  for(const [id,resp] of [['read_401',AUTH],['read_403',AUTH_FORBIDDEN]]){
    readImpl=async()=>resp;
    await link(id);
    await assert.rejects(sync(id),{code:'unavailable'});
    const d=await fresh(id);
    assert.equal(d.clickSyncState,'manual_review',id);
    assert.equal(d.clickSyncFailureReason,'click_auth',id);
    assert.equal(d.clickSyncFailures,1,id);
    assert.equal(d.shippingStatus,'awaitingPickup',id);
    assert.equal(d.status,'dispatched',id);
  }
});

test('a timeout and a 5xx are transient: they retry with backoff and never change the state',async()=>{
  readImpl=TIMEOUT;
  await link('read_timeout');
  await assert.rejects(sync('read_timeout'),{code:'unavailable'});
  let d=await fresh('read_timeout');
  assert.equal(d.clickSyncFailureReason,'click_unavailable');
  assert.equal(d.clickSyncState,'retrying');
  assert.ok(d.nextClickSyncAt,'a transient failure is retried');
  assert.equal(d.shippingStatus,'awaitingPickup');
  readImpl=async()=>SERVER;
  await assert.rejects(sync('read_timeout'),{code:'unavailable'});
  d=await fresh('read_timeout');
  assert.equal(d.clickSyncState,'retrying','a transient failure keeps backing off, not stopping on the first try');
  assert.equal(d.status,'dispatched');
  assert.equal(sendCalls,0);
});

test('a shipment that exists but returns an unreadable status is manual_review',async()=>{
  readImpl=async()=>UNKNOWN_STATUS;
  await link('read_unknown');
  await assert.rejects(sync('read_unknown'),{code:'unavailable'});
  let d=await fresh('read_unknown');
  assert.equal(d.clickSyncFailureReason,'click_unknown_status');
  assert.equal(d.clickSyncState,'retrying','an unknown status is retried a bounded number of times');
  await assert.rejects(sync('read_unknown'),{code:'unavailable'});
  await assert.rejects(sync('read_unknown'),{code:'unavailable'});
  d=await fresh('read_unknown');
  assert.equal(d.clickSyncState,'manual_review');
  assert.equal(d.shippingStatus,'awaitingPickup','no unverified status is ever applied');
  assert.equal(sendCalls,0);
});

test('a sync recovers once Click can answer again, without a resend or an internal change',async()=>{
  readImpl=async()=>NOT_FOUND;
  await link('read_recover');
  await assert.rejects(sync('read_recover'),{code:'unavailable'});
  assert.equal((await fresh('read_recover')).clickSyncState,'manual_review');
  // Click answers again (e.g. the shipment was recreated by hand at the portal).
  readImpl=async()=>OK;
  const result=await sync('read_recover');
  assert.equal(result.ok,true);
  const d=await fresh('read_recover');
  assert.equal(d.clickSyncState,'ok');
  assert.equal(d.clickSyncFailures,0);
  assert.equal(d.clickSyncFailureReason??null,null,'the failure markers are cleared on a good read');
  assert.equal(d.clickSyncUnverified??null,null);
  assert.equal(d.clickSyncVendorMessage??null,null);
  assert.equal(d.shippingStatus,'carrierWarehouse');
  assert.equal(d.status,'dispatched','recovery never changes the internal status');
  assert.equal(sendCalls,0,'recovery never re-sends');
});

test('the scheduled sweep skips a stopped order instead of repeating an un-fixable read',async()=>{
  readImpl=async()=>NOT_FOUND;
  await link('read_sweep');
  await assert.rejects(sync('read_sweep'),{code:'unavailable'});
  const before=await fresh('read_sweep');
  assert.equal(before.clickSyncState,'manual_review');
  readCalls=0;
  await functions.syncClickStatuses.run({});
  assert.equal(readCalls,0,'a manual_review order is never read again automatically');
  const after=await fresh('read_sweep');
  assert.equal(after.clickSyncFailures,before.clickSyncFailures);
  assert.equal(after.shippingStatus,'awaitingPickup');
});
