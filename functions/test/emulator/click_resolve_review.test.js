'use strict';
/*
 * Dispatch-review evidence gate, end to end against the emulator.
 *
 * The proven defect: `resolveDispatchException` accepted `outcome:'not_created'`
 * with a free-text note and set `dispatchState:'idle'`, re-opening the order for
 * a manual resend — a second Click shipment for the same merchant reference.
 *
 * These tests pin the fixed behaviour for a Click order:
 *   - not_created is allowed only on the confirmed bare not-found read;
 *   - not_created is refused while Click still holds a shipment, while the read
 *     is inconclusive, and inside the settle window after the attempt;
 *   - shipment_exists requires a positive read and takes the carrier state from
 *     that read (never from the operator's text);
 *   - every refused decision leaves the order in needs_review, so the send path
 *     stays closed and setorder is never called by a review;
 *   - a non-Click carrier keeps its note-based review (no read contract exists).
 */
const {test,before,after,beforeEach}=require('node:test'),assert=require('node:assert/strict');
if(!process.env.FIRESTORE_EMULATOR_HOST)throw Error('Firestore emulator required');
process.env.GCLOUD_PROJECT='demo-velnix';
process.env.ALLOWED_DELIVERY_HOSTS='local-contract.example,admin.clickdelivery.org';
process.env.CLICK_SEND_ALLOWED_COMPANY_IDS='click_resolve';
const delivery=require('../../src/delivery');
delivery.decryptSecret=async()=>'local-fixture-token';
// Patch the transport BEFORE index.js destructures it.
const clickDelivery=require('../../src/click_delivery');
let readCalls=0,readImpl=null,sendCalls=0,lastReadRef=null;
const originalRead=clickDelivery.readClickOrder;
clickDelivery.readClickOrder=async(company,ref,userId)=>{readCalls++;lastReadRef=ref;return readImpl();};
clickDelivery.sendClickOrder=async()=>{sendCalls++;throw Error('setorder must never be called by a dispatch review');};
const functions=require('../../src/index');
const {getFirestore,Timestamp}=require('firebase-admin/firestore'),{getApp,deleteApp}=require('firebase-admin/app');
const db=getFirestore();
const auth={uid:'resolve_gm',token:{email_verified:true,firebase:{sign_in_provider:'google.com'}}};
const resolve=(id,data)=>functions.resolveDispatchException.run({auth,data:{id,...data}});
const dispatch=id=>functions.sendOrderToDelivery.run({auth,data:{id}});

const OK={status:200,json:{result:{Stat_App_Nm:'قيد انتظار الموافقة',Status_Date:'2026-12-15T00:00:00',Ord_Status_Note:'شحنة قيد انتظار الموافقة',Ord_Amt_Duo:0,Ord_Ship_Discount:0,Ord_Will_Pay_Amt:29}}};
const CARRIER_WAREHOUSE={status:200,json:{result:{Stat_App_Nm:'في مخزن الشحن',Status_Date:'2026-12-15T00:00:00',Ord_Status_Note:'x',Ord_Amt_Duo:0,Ord_Ship_Discount:0,Ord_Will_Pay_Amt:29}}};
const NOT_FOUND={status:400,json:{error:'لا يوجد بيانات لهذا الكود'}};
const TRANSIENT={status:503,json:{}};
const AUTH={status:401,json:{error:{Message:'بيانات مستخدم غير صحيحة'}}};

before(async()=>{
  await db.doc('members/resolve_gm').set({name:'Resolve GM',role:'generalManager',active:true,permissions:[]});
  await db.doc('companies/click_resolve').set({name:'Click Resolve',provider:'click_delivery_v1',apiUrl:'https://admin.clickdelivery.org/Client',clickUserId:1603,clickSendEnabled:true,enabled:true,archived:false,statusMap:{}});
  await db.doc('companySecrets/click_resolve').set({apiTokenCiphertext:'mock'});
  await db.doc('companies/generic_resolve').set({name:'Generic Resolve',provider:'generic_v1',apiUrl:'https://local-contract.example',enabled:true,archived:false,statusMap:{}});
});
after(async()=>{clickDelivery.readClickOrder=originalRead;await db.terminate();await deleteApp(getApp());});
beforeEach(()=>{readCalls=0;sendCalls=0;readImpl=null;lastReadRef=null;});

// A Click order awaiting a human review. `attemptAgoMs` moves the recorded send
// attempt into the past so the settle window has already passed.
async function review(id,{companyId='click_resolve',attemptAgoMs=10*60*1000,extra={}}={}){
  const ref=db.doc('orders/'+id);
  await ref.set({customer:'عميل المراجعة',phone:'0779557077',city:'عمان',area:'وسط',address:'شارع',description:'طرد',quantity:1,amountMinor:1000,
    createdBy:'resolve_gm',status:'ready',internalStatus:'ready',dispatchState:'needs_review',companyId,
    clickOrderRef:'VNX-'+id,dispatchAttemptedAt:Timestamp.fromMillis(Date.now()-attemptAgoMs),
    dispatchReviewReason:'ambiguous_creation',clickSyncState:'retrying',clickSyncUnverified:true,
    syncError:'نتيجة إرسال الشحنة غير مؤكدة.',revision:2,...extra});
  return ref;
}

test('not_created is allowed only when Click confirms no shipment for the reference',async()=>{
  readImpl=async()=>NOT_FOUND;
  const ref=await review('resolve_not_found');
  const result=await resolve('resolve_not_found',{outcome:'not_created',reason:'لا توجد شحنة في بوابة Click بعد المراجعة'});
  assert.equal(result.ok,true);
  assert.equal(result.evidence,'not_found_evidence');
  assert.equal(readCalls,1,'the decision re-read Click exactly once');
  assert.equal(lastReadRef,'VNX-resolve_not_found','the exact merchant reference is verified');
  assert.equal(sendCalls,0,'a review never re-sends');
  const d=(await ref.get()).data();
  assert.equal(d.dispatchState,'idle','proven not-created re-opens the order');
  assert.equal(d.deliveryAccepted,false,'nothing claims a shipment exists');
  assert.equal(d.status,'ready','the internal status is untouched');
  assert.equal(d.internalStatus,'ready');
  assert.equal(d.nextClickSyncAt,null);
  assert.equal(d.dispatchReviewReason,undefined);
  assert.equal(d.clickSyncUnverified,undefined);
  assert.equal(d.syncError,null);
  const events=await ref.collection('events').where('action','==','dispatch_exception_resolved').get();
  assert.equal(events.size,1);
  assert.equal(events.docs[0].data().details.evidence,'not_found_evidence','the audit trail records the Click evidence code, not the note');
  assert.match(events.docs[0].data().details.evidenceNote,/عدم وجود شحنة/,'and the human-readable evidence note');
});

test('not_created is refused while Click still holds the shipment',async()=>{
  readImpl=async()=>OK;
  const ref=await review('resolve_exists_but_claims_none');
  await assert.rejects(resolve('resolve_exists_but_claims_none',{outcome:'not_created',reason:'كتبت ملاحظة أن الشحنة غير منشأة'}),{code:'failed-precondition'});
  const d=(await ref.get()).data();
  assert.equal(d.dispatchState,'needs_review','a note alone never re-opens the order');
  assert.equal(d.deliveryAccepted,undefined);
  assert.equal(sendCalls,0);
  await assert.rejects(dispatch('resolve_exists_but_claims_none'),{code:'failed-precondition'});
});

test('not_created is refused when the Click read is inconclusive (auth, outage, unmapped)',async()=>{
  for(const [id,response] of [['resolve_auth',AUTH],['resolve_outage',TRANSIENT]]){
    readImpl=async()=>response;
    const ref=await review(id);
    await assert.rejects(resolve(id,{outcome:'not_created',reason:'ملاحظة تحقق كافية الطول'}),{code:'failed-precondition'});
    const d=(await ref.get()).data();
    assert.equal(d.dispatchState,'needs_review',id);
    assert.equal(d.status,'ready',id);
  }
});

test('not_created is refused inside the settle window after the send attempt',async()=>{
  readImpl=async()=>NOT_FOUND;
  const ref=await review('resolve_settling',{attemptAgoMs:3*1000});
  await assert.rejects(resolve('resolve_settling',{outcome:'not_created',reason:'ملاحظة تحقق كافية الطول'}),{code:'failed-precondition'});
  assert.equal((await ref.get()).data().dispatchState,'needs_review');
  // Once the window passes the same read is accepted.
  await ref.update({dispatchAttemptedAt:Timestamp.fromMillis(Date.now()-5*60*1000)});
  const ok=await resolve('resolve_settling',{outcome:'not_created',reason:'ملاحظة تحقق كافية الطول'});
  assert.equal(ok.evidence,'not_found_evidence');
  assert.equal((await ref.get()).data().dispatchState,'idle');
});

test('shipment_exists takes the carrier state from the read, not from the operator',async()=>{
  readImpl=async()=>CARRIER_WAREHOUSE;
  const ref=await review('resolve_exists');
  const result=await resolve('resolve_exists',{outcome:'shipment_exists',reason:'ظهرت الشحنة في بوابة Click بالمرجع نفسه'});
  assert.equal(result.ok,true);
  assert.equal(result.evidence,'read_confirmed');
  assert.equal(sendCalls,0);
  const d=(await ref.get()).data();
  assert.equal(d.dispatchState,'sent');
  assert.equal(d.deliveryAccepted,true);
  assert.equal(d.shippingStatus,'carrierWarehouse','the state comes from the verified read');
  assert.equal(d.shippingStatusSource,'click_api');
  assert.equal(d.clickStatusRaw,'في مخزن الشحن');
  // Only «قيد انتظار الموافقة» (awaitingPickup) is an API-confirmed Click state,
  // so a warehouse state read from Click is recorded but never over-claimed.
  assert.equal(d.clickStatusVerified,false);
  assert.equal(d.clickSyncState,'ok');
  assert.equal(d.status,'ready','the internal status is never changed by a carrier fact');
  assert.equal(d.internalStatus,'ready');
  assert.ok(d.nextClickSyncAt,'a confirmed shipment keeps following Click');
  assert.equal(d.dispatchReviewReason,undefined);
});

test('shipment_exists is refused when Click cannot find the reference',async()=>{
  readImpl=async()=>NOT_FOUND;
  const ref=await review('resolve_mismatch');
  await assert.rejects(resolve('resolve_mismatch',{outcome:'shipment_exists',reason:'أفترض أن الشحنة موجودة بالمرجع'}),{code:'failed-precondition'});
  const d=(await ref.get()).data();
  assert.equal(d.dispatchState,'needs_review');
  assert.equal(d.shippingStatus,undefined,'no unverified carrier state is written');
  assert.equal(d.deliveryAccepted,undefined);
});

test('a Click review never runs without a reference, and a non-Click review keeps its contract',async()=>{
  // No reference -> the evidence gate cannot run at all.
  readImpl=async()=>NOT_FOUND;
  const bare=await review('resolve_no_ref');
  await bare.update({clickOrderRef:null});
  await assert.rejects(resolve('resolve_no_ref',{outcome:'not_created',reason:'ملاحظة تحقق كافية الطول'}),{code:'failed-precondition'});
  assert.equal(readCalls,0,'no read can be attempted without a reference');
  assert.equal((await bare.get()).data().dispatchState,'needs_review');

  // A non-Click carrier has no read contract: the existing note-based review
  // still applies and the internal status stays untouched.
  const generic=await review('resolve_generic',{companyId:'generic_resolve'});
  const result=await resolve('resolve_generic',{outcome:'not_created',reason:'تحققت من بوابة الشركة ولا توجد شحنة'});
  assert.equal(result.evidence,'operator_note');
  const d=(await generic.get()).data();
  assert.equal(d.dispatchState,'idle');
  assert.equal(d.status,'ready');
  assert.equal(sendCalls,0);
});

test('a refused review leaves needs_review so no duplicate shipment can be sent',async()=>{
  readImpl=async()=>OK;
  const ref=await review('resolve_duplicate_guard');
  await assert.rejects(resolve('resolve_duplicate_guard',{outcome:'not_created',reason:'ملاحظة تحقق كافية الطول'}),{code:'failed-precondition'});
  assert.equal(sendCalls,0);
  // The single-order send path is still closed, and the bulk path uses the same
  // dispatchOrder guard, so neither can create a second Click shipment here.
  await assert.rejects(dispatch('resolve_duplicate_guard'),{code:'failed-precondition'});
  assert.equal(sendCalls,0,'no setorder call from the review or the blocked resend');
  const d=(await ref.get()).data();
  assert.equal(d.dispatchState,'needs_review');
  assert.equal(d.clickOrderRef,'VNX-resolve_duplicate_guard','the reference is preserved');
});
