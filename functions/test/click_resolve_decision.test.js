'use strict';
/*
 * Evidence gate for a human dispatch review on a Click order.
 *
 * The defect this pins: a general manager could mark an uncertain Click send as
 * `not_created` with a free-text note only, which set `dispatchState:'idle'` and
 * re-opened the order for a resend — a second Click shipment for the same
 * reference. The gate now requires a read-only getorder answer for the exact
 * merchant reference: a shipment -> only `shipment_exists` is allowed; the
 * confirmed bare not-found envelope -> `not_created` is allowed; anything else
 * (auth, 5xx, timeout, unmapped label) proves nothing.
 */
const {test}=require('node:test'),assert=require('node:assert/strict');
const {evaluateClickResolveDecision,CLICK_RESOLVE_SETTLE_MS,CLICK_RESOLVE_MESSAGES}=require('../src/click_resolve');

const OK={ok:true,parsed:{shippingStatus:'awaitingPickup',rawStatus:'قيد انتظار الموافقة',statusDate:'2026-12-15T00:00:00',statusDateMs:Date.parse('2026-12-15T00:00:00Z'),note:null,amounts:null}};
const NOT_FOUND={ok:false,kind:'not_found',reason:'click_not_found',httpStatus:400};
const TRANSIENT={ok:false,kind:'transient',reason:'http_500',httpStatus:500};
const AUTH={ok:false,kind:'auth',reason:'http_401',httpStatus:401};
const REJECTED={ok:false,kind:'rejected',reason:'http_400',httpStatus:400};
const CONFIG={ok:false,kind:'config',reason:'invalid_click_user_id',httpStatus:null};
const longAgo=Date.now()-10*60*1000;

test('a shipment read by the exact reference forbids not_created',()=>{
  const d=evaluateClickResolveDecision({outcome:'not_created',read:OK,attemptAtMs:longAgo});
  assert.equal(d.allow,false);
  assert.equal(d.code,'shipment_found');
  assert.match(d.message,/يجد شحنة/);
});

test('the confirmed bare not-found envelope is the only not_created evidence',()=>{
  const d=evaluateClickResolveDecision({outcome:'not_created',read:NOT_FOUND,attemptAtMs:longAgo});
  assert.equal(d.allow,true);
  assert.equal(d.code,'not_found_evidence');
  assert.match(d.evidence,/عدم وجود شحنة/);
  // Every non-not-found answer is inconclusive and never re-opens the order.
  for(const read of [TRANSIENT,AUTH,REJECTED,CONFIG,null,undefined,{}]){
    const r=evaluateClickResolveDecision({outcome:'not_created',read,attemptAtMs:longAgo});
    assert.equal(r.allow,false,JSON.stringify(read));
    assert.equal(r.code,'inconclusive_read');
  }
});

test('a not-found read inside the settle window is not yet conclusive',()=>{
  const now=Date.now();
  const inside=evaluateClickResolveDecision({outcome:'not_created',read:NOT_FOUND,attemptAtMs:now-1000,now});
  assert.equal(inside.allow,false);
  assert.equal(inside.code,'settling');
  const edge=evaluateClickResolveDecision({outcome:'not_created',read:NOT_FOUND,attemptAtMs:now-CLICK_RESOLVE_SETTLE_MS,now});
  assert.equal(edge.allow,true,'once the window passes the evidence stands');
  // An unknown attempt time does not block: the read itself is the evidence.
  assert.equal(evaluateClickResolveDecision({outcome:'not_created',read:NOT_FOUND,attemptAtMs:null,now}).allow,true);
});

test('shipment_exists requires a positive read and never invents a state',()=>{
  const d=evaluateClickResolveDecision({outcome:'shipment_exists',read:OK,attemptAtMs:longAgo});
  assert.equal(d.allow,true);
  assert.equal(d.code,'read_confirmed');
  assert.equal(d.parsed.shippingStatus,'awaitingPickup');
  const mismatch=evaluateClickResolveDecision({outcome:'shipment_exists',read:NOT_FOUND,attemptAtMs:longAgo});
  assert.equal(mismatch.allow,false);
  assert.equal(mismatch.code,'reference_mismatch');
  assert.match(mismatch.message,/لا يجد شحنة/);
  for(const read of [TRANSIENT,AUTH,REJECTED]){
    const r=evaluateClickResolveDecision({outcome:'shipment_exists',read,attemptAtMs:longAgo});
    assert.equal(r.allow,false);
    assert.equal(r.code,'inconclusive_read');
  }
});

test('an unknown outcome is rejected and the messages stay plain Arabic',()=>{
  for(const outcome of ['maybe','',null,'SHIPMENT_EXISTS']){
    const d=evaluateClickResolveDecision({outcome,read:OK,attemptAtMs:longAgo});
    assert.equal(d.allow,false);
    assert.equal(d.code,'invalid_outcome');
  }
  for(const message of Object.values(CLICK_RESOLVE_MESSAGES)){
    assert.ok(message.length>0);
    // No latin diagnostics leak into user-facing text. The carrier brand name
    // «Click» is the single approved latin token (it is the company's own name
    // and must be readable by the user); nothing else may appear.
    assert.equal(/[A-Za-z]/.test(message.replaceAll('Click','')),false,message);
  }
});
