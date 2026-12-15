'use strict';
const {test}=require('node:test'),assert=require('node:assert/strict');
const {ARABIC_INVALID_USER,ENGLISH_UNAUTHORIZED,CLICK_NOT_FOUND_MESSAGE,classifyClickResponse,isInvalidCredentials,authFailureReason,CLICK_STATUS_LABELS,CLIENT_SHIPPING_VOCABULARY,PORTAL_STATUS_VOCABULARY,parseClickOrderResponse,classifyGetOrderFailure,nextClickSyncDecision,CLICK_SYNC_MAX_NOT_FOUND}=require('../src/click_response');
const samples=require('./fixtures/click_response_samples');

test('the confirmed invalid-credentials envelope is recognised as an auth rejection',()=>{
  const {status,body}=samples.invalidCredentials401;
  assert.equal(classifyClickResponse(status,body).kind,'authentication_required');
  assert.equal(isInvalidCredentials(status,body),true);
});

test('the final diagnosis keeps the authorization gate and the credential check apart',()=>{
  const gate=samples.missingAuthorization401;
  // Both are 401 application envelopes, but only one means the credentials
  // themselves were wrong; the gate rejection happens before any credential
  // evaluation and must never be reported as an invalid credential pair.
  assert.equal(classifyClickResponse(gate.status,gate.body).kind,'authentication_required');
  assert.equal(authFailureReason(gate.status,gate.body),'authorization_header_invalid');
  assert.equal(isInvalidCredentials(gate.status,gate.body),false);
  const creds=samples.invalidCredentials401;
  assert.equal(authFailureReason(creds.status,creds.body),'credentials_invalid');
  assert.equal(authFailureReason(401,{error:{Message:'something else'}}),null);
  assert.equal(authFailureReason(400,{error:{Message:ENGLISH_UNAUTHORIZED}}),null);
  assert.equal(authFailureReason(200,{}),null);
  // The two envelopes are distinct byte-for-byte; a regression that collapses
  // them into one message would break this pin.
  assert.notEqual(ENGLISH_UNAUTHORIZED,ARABIC_INVALID_USER);
});

test('a framework rejection uses a different envelope and is not read as app data',()=>{
  const {status,body}=samples.methodNotAllowed405;
  const result=classifyClickResponse(status,body);
  assert.equal(result.kind,'framework_error');
  // A bare Message must never be mistaken for a payload field.
  assert.equal('error' in body,false);
});

test('the empty-body setorder rejection is an application error, never a success',()=>{
  const {status,body}=samples.setOrderEmptyBody400;
  const result=classifyClickResponse(status,body);
  assert.equal(result.kind,'application_error');
  assert.notEqual(result.kind,'unverified');
});

test('an undocumented 2xx is unverified rather than treated as data',()=>{
  for(const body of [{},samples.emptyTwoHundred.body,{Order_ID:1},{status:'x'},{result:[]}]){
    const result=classifyClickResponse(200,body);
    assert.equal(result.kind,'unverified',`${JSON.stringify(body)} must not be treated as data`);
  }
});

test('non-2xx without a known envelope is an http error, not an application message',()=>{
  for(const status of [400,401,403,404,405,429,500,503]){
    const result=classifyClickResponse(status,{something:'else'});
    assert.equal(result.kind,'http_error',`status ${status}`);
  }
});

test('malformed inputs never throw and never classify as success',()=>{
  for(const value of [null,undefined,'text',0,[],['error'],[{error:[{Message:'x'}]}],{error:'x'},{error:null},{error:{Message:7}},{Message:7}]){
    const result=classifyClickResponse(200,value);
    assert.notEqual(result.kind,'authentication_required');
    assert.notEqual(result.kind,'application_error');
  }
});

test('an error envelope is never reported as authentication when the status is not 401',()=>{
  const {body}=samples.invalidCredentials401;
  const result=classifyClickResponse(400,body);
  assert.equal(result.kind,'application_error');
  assert.equal(isInvalidCredentials(400,body),false);
});

test('the provider example credentials are rejected, so they are not a usable secret',()=>{
  // The published example pair never authenticated in the live probe. This pins
  // that it stays a sample rather than being promoted to a working credential.
  const result=classifyClickResponse(401,{error:{Message:ARABIC_INVALID_USER}});
  assert.equal(result.kind,'authentication_required');
});

test('client shipping vocabulary is display text only and carries no carrier codes',()=>{
  assert.equal(CLIENT_SHIPPING_VOCABULARY.length,7);
  const keys=CLIENT_SHIPPING_VOCABULARY.map(s=>s.key);
  assert.deepEqual(keys,['awaitingPickup','carrierWarehouse','outForDelivery','delivered','partiallyDelivered','deferred','cancelled']);
  for(const entry of CLIENT_SHIPPING_VOCABULARY){
    assert.equal(typeof entry.label,'string');assert.ok(entry.label.length);
    // No numeric or text carrier code may be attached until the provider
    // supplies one; the vocabulary is deliberately code-free.
    assert.equal('code' in entry,false);
    assert.equal('clickCode' in entry,false);
    assert.equal('remoteCode' in entry,false);
  }
});

test('the vocabulary is frozen so no runtime mapping can be attached to it',()=>{
  assert.equal(Object.isFrozen(CLIENT_SHIPPING_VOCABULARY),true);
  for(const entry of CLIENT_SHIPPING_VOCABULARY)assert.equal(Object.isFrozen(entry),false);
});

test('the portal status vocabulary pins the twelve labels confirmed from the provider portal',()=>{
  assert.equal(PORTAL_STATUS_VOCABULARY.length,12);
  const keys=PORTAL_STATUS_VOCABULARY.map(s=>s.key);
  const labels=PORTAL_STATUS_VOCABULARY.map(s=>s.label);
  const tokens=PORTAL_STATUS_VOCABULARY.map(s=>s.portalToken);
  assert.equal(new Set(keys).size,12);
  assert.equal(new Set(labels).size,12);
  assert.equal(new Set(tokens).size,12);
  for(const entry of PORTAL_STATUS_VOCABULARY){
    // Portal identifiers are UI evidence only: no carrier/API code may exist.
    assert.equal('code' in entry,false);
    assert.equal('clickCode' in entry,false);
    assert.equal('remoteCode' in entry,false);
    assert.equal('value' in entry,false);
    assert.match(entry.portalToken,/^Lnk[A-Za-z]+$/);
    assert.ok(typeof entry.label==='string'&&entry.label.length>0);
    if(entry.english!==null)assert.ok(typeof entry.english==='string'&&entry.english.length>0);
    // A portal label is never derived from an HTTP response or numeric status.
    assert.equal(typeof entry.portalToken,'string');
  }
  // The seven client-named states must all be represented in the portal
  // vocabulary; the portal adds the five returned-order states. The only label
  // drift is the leading "في " on the warehouse state.
  const normalized=labels.map(label=>label.replace(/^في\s+/,''));
  for(const clientState of CLIENT_SHIPPING_VOCABULARY){
    const needle=clientState.label.replace(/^في\s+/,'');
    assert.ok(normalized.includes(needle),clientState.label);
  }
  assert.equal(Object.isFrozen(PORTAL_STATUS_VOCABULARY),true);
  for(const entry of PORTAL_STATUS_VOCABULARY)assert.equal(Object.isFrozen(entry),true);
});
const verifiedResponse={
  result:{
    Stat_App_Nm:'قيد انتظار الموافقة',
    Status_Date:'2026-10-19T00:00:00',
    Ord_Status_Note:'شحنة قيد انتظار الموافقة',
    Ord_Amt_Duo:0,
    Ord_Ship_Discount:0,
    Ord_Will_Pay_Amt:1,
  },
};
test('the real verified getorder response maps its exact Arabic label and keeps only confirmed fields',()=>{
  const parsed=parseClickOrderResponse(verifiedResponse);
  assert.equal(parsed.ok,true);
  assert.equal(parsed.rawStatus,'قيد انتظار الموافقة');
  assert.equal(parsed.shippingStatus,'awaitingPickup');
  assert.equal(parsed.statusDate,'2026-10-19T00:00:00');
  assert.equal(parsed.statusDateMs,Date.parse('2026-10-19T00:00:00Z'));
  assert.equal(parsed.note,'شحنة قيد انتظار الموافقة');
  assert.deepEqual(parsed.amounts,{orderAmountDuo:0,shippingDiscount:0,willPay:1});
  assert.equal('Ord_Amt' in parsed,false,'no financial meaning is invented');
});
test('all documented labels map to the internal business states',()=>{
  for(const [label,key] of [
    ['قيد انتظار الموافقة','awaitingPickup'],
    ['مخزن الشحن','carrierWarehouse'],
    ['في مخزن الشحن','carrierWarehouse'],
    ['في الشحن','outForDelivery'],
    ['تم التسليم','delivered'],
    ['تسليم جزئي','partiallyDelivered'],
    ['مؤجل','deferred'],
    ['ملغي','cancelled'],
    ['مرتجع','returned'],
    ['مرتجع جزئي','partiallyReturned'],
    ['في مخزن المرتجعات','returnedWarehouse'],
    ['في الشحن للراسل','inShippingToSender'],
    ['تم استلام المرتجع','clientReceivedReturn'],
  ]){
    const parsed=parseClickOrderResponse({result:{Stat_App_Nm:label,Status_Date:'2026-10-19T00:00:00'}});
    assert.equal(parsed.ok,true,label);assert.equal(parsed.shippingStatus,key,label);
    // The raw label is always preserved for diagnostics.
    assert.equal(parsed.rawStatus,label,label);
  }
  assert.equal(Object.isFrozen(CLICK_STATUS_LABELS),true);
  // Every documented label belongs to a documented internal state.
  const {SHIPPING_STATUSES}=require('../src/shipping_status');
  for(const key of Object.values(CLICK_STATUS_LABELS))assert.ok(SHIPPING_STATUSES.includes(key),key);
});
test('an unknown label, missing result/status, error envelope and malformed payload are never guessed as success',()=>{
  assert.equal(parseClickOrderResponse({result:{Stat_App_Nm:'حالة جديدة',Status_Date:'2026-10-19T00:00:00'}}).reason,'unknown_status');
  assert.equal(parseClickOrderResponse({result:{Status_Date:'2026-10-19T00:00:00'}}).reason,'missing_status');
  assert.equal(parseClickOrderResponse({}).reason,'missing_result');
  assert.equal(parseClickOrderResponse({error:{Message:'boom'}}).reason,'application_error');
  assert.equal(parseClickOrderResponse({error:'لا يوجد بيانات لهذا الكود'}).reason,'application_error');
  for(const value of [null,[],'text',{result:[]}])assert.equal(parseClickOrderResponse(value).ok,false);
});
test('an invalid or missing Status_Date does not get invented; amounts accept only finite numbers',()=>{
  const parsed=parseClickOrderResponse({result:{Stat_App_Nm:'قيد انتظار الموافقة',Status_Date:'not-a-date',Ord_Amt_Duo:'0',Ord_Ship_Discount:null,Ord_Will_Pay_Amt:1}});
  assert.equal(parsed.ok,true);assert.equal(parsed.statusDate,null);assert.equal(parsed.statusDateMs,null);
  assert.deepEqual(parsed.amounts,{orderAmountDuo:null,shippingDiscount:null,willPay:1});
});

/*
 * getorder failure classification and the bounded retry policy. Confirmed live
 * against https://admin.clickdelivery.org/Client on 2026-12-15:
 *   - a merchant code Click cannot resolve -> HTTP 400 {"error":"لا يوجد بيانات لهذا الكود"}
 *   - wrong/absent credentials             -> HTTP 401 {"error":{"Message":"بيانات مستخدم غير صحيحة"}}
 *   - a transient outage                    -> HTTP 500 / 408 / 429 / timeout
 * The 400 not-found must never be reported as a connection drop, and it must be
 * told apart from a generic rejection and from an authentication failure.
 */
test('a 400 carrying the confirmed not-found envelope is a deterministic not-found, never a drop',()=>{
  const notFound={error:CLICK_NOT_FOUND_MESSAGE};
  const r=classifyGetOrderFailure(400,notFound);
  assert.equal(r.kind,'not_found');
  assert.equal(r.retryable,false);
  assert.equal(r.reason,'click_not_found');
  assert.equal(r.message,CLICK_NOT_FOUND_MESSAGE);
  assert.equal(classifyGetOrderFailure(404,notFound).kind,'not_found','the same envelope on a 404 is still a not-found');
  assert.notEqual(classifyGetOrderFailure(400,notFound).kind,'transient');
});

test('a 400 with any other body stays a generic rejection, not a not-found and not a drop',()=>{
  assert.equal(classifyGetOrderFailure(400,{error:{Message:"The cast to value type 'System.Int64' failed"}}).kind,'rejected');
  assert.equal(classifyGetOrderFailure(400,{error:{Message:"The cast to value type 'System.Int64' failed"}}).reason,'http_400');
  assert.equal(classifyGetOrderFailure(400,{error:'رسالة أخرى غير معروفة'}).kind,'rejected','an unknown bare string is not assumed to be not-found');
  assert.equal(classifyGetOrderFailure(400,{}).kind,'rejected');
  assert.equal(classifyGetOrderFailure(400,'<html>').message,null,'no message is invented for an unrecognised body');
});

test('401/403 are auth failures; 408/425/429/5xx are transient',()=>{
  assert.equal(classifyGetOrderFailure(401,{error:{Message:ARABIC_INVALID_USER}}).kind,'auth');
  assert.equal(classifyGetOrderFailure(401,{}).kind,'auth');
  assert.equal(classifyGetOrderFailure(403,{}).kind,'auth');
  for(const status of [408,425,429,500,502,503])assert.equal(classifyGetOrderFailure(status,{}).kind,'transient',String(status));
});

test('only transient failures are retried; not-found and auth stop the sweep immediately',()=>{
  const auth=nextClickSyncDecision({failures:0,kind:'auth'});
  assert.deepEqual({stop:auth.stop,state:auth.state,reason:auth.reason},{stop:true,state:'manual_review',reason:'auth_failed'});
  const nf=nextClickSyncDecision({failures:0,kind:'not_found',previouslyConfirmed:true});
  assert.deepEqual({stop:nf.stop,state:nf.state,reason:nf.reason},{stop:true,state:'manual_review',reason:'click_not_found'});
  const first=nextClickSyncDecision({failures:0,kind:'not_found',previouslyConfirmed:false});
  assert.equal(first.stop,false);assert.equal(first.state,'retrying','a never-confirmed reference gets one confirmation read');
  const second=nextClickSyncDecision({failures:1,kind:'not_found',previouslyConfirmed:false});
  assert.equal(second.stop,true);assert.equal(second.state,'manual_review');
  assert.equal(CLICK_SYNC_MAX_NOT_FOUND,2);
  assert.equal(nextClickSyncDecision({failures:0,kind:'transient'}).stop,false,'a transient outage does not stop on the first attempt');
  assert.equal(nextClickSyncDecision({failures:7,kind:'transient'}).stop,true);
});
