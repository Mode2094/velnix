'use strict';
const test=require('node:test'),assert=require('node:assert/strict');
const {SHIPPING_STATUSES,shippingStatus}=require('../src/shipping_status');
const {orderForUser}=require('../src/order_view');
const {allowedTransition}=require('../src/policy');
test('twelve client business states stay separate from preparation and never manufacture carrier money',()=>{
  assert.equal(SHIPPING_STATUSES.length,12);
  const user={id:'gm',active:true,role:'generalManager',permissions:[]};
  for(const state of SHIPPING_STATUSES){
    const source={createdBy:'owner',status:'dispatched',dispatchState:'sent',companyId:'click',shippingStatus:state,shippingStatusSource:'manual',clickAmounts:{orderAmountDuo:0,shippingDiscount:0,willPay:1},amountMinor:12345,collectedAmount:999,deliveryFee:12,refundAmount:5};
    const dto=orderForUser(user,{id:'order',data:()=>source});
    assert.equal(dto.status,'dispatched');assert.equal(dto.shippingStatus,state);assert.equal(dto.shippingStatusSource,'manual');assert.equal(dto.amount,12.345);
    assert.deepEqual(dto.clickAmounts,{orderAmountDuo:0,shippingDiscount:0,willPay:1},'raw Click amounts are visible to authorized users only');
    for(const field of ['collectedAmount','deliveryFee','refundAmount','netSettlement'])assert.equal(Object.hasOwn(dto,field),false);
    assert.equal(allowedTransition(user,source,state),false);
    assert.deepEqual(dto.actions.statuses,[]);
    const hidden=orderForUser({id:'sales',role:'sales',active:true,permissions:[]},{id:'order',data:()=>source});assert.equal(Object.hasOwn(hidden,'amount'),false);assert.equal(Object.hasOwn(hidden,'clickAmounts'),false);
  }
});
test('external codes and unknown states cannot pass as canonical business states',()=>{
  for(const value of [1,'1','shipping','partial',null,{},'__proto__'])assert.equal(shippingStatus(value),null);
});
test('creation is not acceptance: awaitingPickup is awaiting_approval, later states are accepted',()=>{
  const {acceptanceStateForShipping}=require('../src/shipping_status');
  assert.equal(acceptanceStateForShipping('awaitingPickup'),'awaiting_approval');
  for(const state of SHIPPING_STATUSES.filter(s=>s!=='awaitingPickup'))assert.equal(acceptanceStateForShipping(state),'accepted',state);
  for(const value of [null,undefined,'','unknown','__proto__'])assert.equal(acceptanceStateForShipping(value),'unknown',String(value));
});
test('a cancelled order with an active carrier shipment raises a derived review warning without changing status',()=>{
  const user={id:'gm',active:true,role:'generalManager',permissions:[]};
  const source={createdBy:'owner',status:'cancelled',dispatchState:'sent',deliveryAccepted:true,companyId:'click',shippingStatus:'awaitingPickup',shippingStatusSource:'click_api',amountMinor:12345};
  const dto=orderForUser(user,{id:'order',data:()=>source});
  assert.equal(dto.status,'cancelled','the internal status is preserved');
  assert.equal(dto.dispatchState,'sent','the shipment-exists dispatch state is preserved');
  assert.equal(dto.carrierAttention.kind,'cancelled_with_active_shipment');
  assert.match(dto.carrierAttention.message,/راجع البوابة/);
  const closed=orderForUser(user,{id:'order',data:()=>({...source,shippingStatus:'cancelled'})});
  assert.equal(closed.carrierAttention,null,'a carrier-cancelled shipment needs no warning');
  const notCancelled=orderForUser(user,{id:'order',data:()=>({...source,status:'ready'})});
  assert.equal(notCancelled.carrierAttention,null);
});
test('acceptance and verification are exposed separately from deliveryAccepted',()=>{
  const user={id:'gm',active:true,role:'generalManager',permissions:[]};
  const dto=orderForUser(user,{id:'order',data:()=>({createdBy:'owner',status:'dispatched',dispatchState:'sent',deliveryAccepted:true,shippingStatus:'awaitingPickup',clickAcceptanceState:'awaiting_approval',clickSyncState:'ok',dispatchReviewReason:null,amountMinor:1})});
  assert.equal(dto.dispatchState,'sent');
  assert.equal(dto.clickAcceptanceState,'awaiting_approval');
  assert.equal(dto.clickSyncState,'ok');
});
