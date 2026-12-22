const {test}=require('node:test'); const assert=require('node:assert/strict');
const {canSeeOrder,canEditOrder,allowedTransition,validateOrderFields,safeStatusMap,can}=require('../src/policy');
const users={ gm:{id:'admin',role:'generalManager',active:true}, manager:{id:'mgr',role:'manager',active:true,permissions:['viewAllOrders','updateOrderStatus']}, warehouse:{id:'wh',role:'warehouse',active:true}, sales:{id:'sales',role:'sales',active:true}, entry:{id:'entry',role:'dataEntry',active:true}, other:{id:'other',role:'dataEntry',active:true} };
const order={createdBy:'entry',salesSupervisorId:'sales',status:'created'};
test('five distinct roles and visible scopes',()=>{
  assert.equal(canSeeOrder(users.gm,order),true);
  assert.equal(canSeeOrder(users.manager,order),true);
  assert.equal(canSeeOrder(users.warehouse,order),true);
  assert.equal(canSeeOrder(users.sales,order),true);
  assert.equal(canSeeOrder(users.entry,order),true);
  assert.equal(canSeeOrder(users.other,order),false);
});
test('no remote status can be set manually',()=>{
  assert.equal(allowedTransition(users.gm,order,'delivered'),false);
  assert.equal(allowedTransition(users.gm,order,'inTransit'),false);
  assert.equal(allowedTransition(users.gm,order,'review'),true);
  assert.equal(allowedTransition(users.warehouse,order,'review'),true);
  assert.equal(allowedTransition(users.entry,order,'review'),false);
});
test('closed orders cannot be edited',()=>{
  assert.equal(canEditOrder(users.entry, {...order,status:'delivered'}),false);
  assert.equal(canEditOrder(users.gm, {...order,status:'cancelled'}),false);
});
test('invalid payloads rejected and integer fils used',()=>{
  const input={customer:'test',phone:'0791234567',city:'عمان',area:'X',address:'street',description:'box',amount:'12.345',quantity:1};
  assert.equal(validateOrderFields(input).amountMinor,12345);
  assert.throws(()=>validateOrderFields({...input,city:'Amman'}),/invalid_city/);
  assert.throws(()=>validateOrderFields({...input,amount:-1}));
  assert.throws(()=>validateOrderFields({...input,quantity:0}));
});
test('unknown shipping states cannot be mapped',()=>{
  assert.deepEqual(safeStatusMap({'delivered':'delivered'}),{delivered:'delivered'});
  assert.throws(()=>safeStatusMap({'delivered':'super-admin'}));
});
test('the detailed address is required for a NEW order but stays optional when editing a legacy one',()=>{
  const {validateOrderFields}=require('../src/policy');
  const entry={customer:'محمد',phone:'0791234567',city:'عمان',area:'البقعة',description:'طرد',amount:'12.345'};
  // Legacy edit (requireAddress not set): an empty street is accepted and preserved.
  assert.equal(validateOrderFields({...entry}).address,'');
  assert.equal(validateOrderFields({...entry,address:''}).address,'');
  assert.equal(validateOrderFields({...entry,address:'   '}).address,'');
  // NEW order (requireAddress:true): the street is mandatory and trimmed.
  assert.equal(validateOrderFields({...entry,address:'  شارع الملك حسين  '},{requireAddress:true}).address,'شارع الملك حسين');
  assert.throws(()=>validateOrderFields({...entry},{requireAddress:true}),/invalid_address/);
  assert.throws(()=>validateOrderFields({...entry,address:''},{requireAddress:true}),/invalid_address/);
  assert.throws(()=>validateOrderFields({...entry,address:'   '},{requireAddress:true}),/invalid_address/);
  // The 240-character ceiling is unchanged in both modes.
  assert.throws(()=>validateOrderFields({...entry,address:'x'.repeat(241)},{requireAddress:true}),/invalid_address/);
  assert.throws(()=>validateOrderFields({...entry,address:'x'.repeat(241)}),/invalid_address/);
});
test('disabled member loses all permissions',()=>assert.equal(can({...users.gm,active:false},'manageEmployees'),false));
test('Arabic numeral input is normalized for amounts and quantity, while phones require 10 English digits',()=>{
  const {validateOrderFields}=require('../src/policy');
  const entry={customer:'محمد',phone:'0791234567',city:'عمان',area:'وسط البلد',address:'شارع',
    description:'طرد',quantity:'٢',amount:'١٢٫٥٠٠',paymentMethod:'عند الاستلام'};
  const order=validateOrderFields(entry);
  assert.equal(order.phone,'0791234567');
  assert.equal(order.quantity,2);
  assert.equal(order.amountMinor,12500);
  // Arabic-digit phones are rejected: exactly 10 English digits are required.
  assert.throws(()=>validateOrderFields({...entry,phone:'٠٧٩١٢٣٤٥٦٧'}),/invalid_phone/);
  assert.throws(()=>validateOrderFields({...entry,phone:'079123456'}),/invalid_phone/);
  assert.throws(()=>validateOrderFields({...entry,phone:'07912345678'}),/invalid_phone/);
  assert.throws(()=>validateOrderFields({...entry,phone:'0791234567',extraPhone:'٠٧٩١٢٣٤٥٦٧'}),/invalid_phone/);
});

test('internal completion is ready-only and never bypasses carrier or terminal states',()=>{
  for(const role of ['generalManager','warehouse','manager','sales','dataEntry']) {
    const actor={id:'owner',role,active:true,permissions:role==='manager'?['updateOrderStatus']:[]};
    const permitted=['generalManager','warehouse','manager'].includes(role);
    const ready={createdBy:'owner',status:'ready',companyId:null};
    assert.equal(allowedTransition(actor,ready,'delivered'),permitted);
    for(const dispatchState of ['sending','sent','needs_review'])assert.equal(allowedTransition(actor,{...ready,dispatchState},'delivered'),false);
    for(const marker of [{companyId:'carrier'},{hasDelivery:true},{trackingNumber:'tracking'},{remoteStatus:'delivered'}])assert.equal(allowedTransition(actor,{...ready,...marker},'delivered'),false);
    for(const status of ['created','review','preparing','dispatched','inTransit','delivered','returned','cancelled'])assert.equal(allowedTransition(actor,{...ready,status},'delivered'),false);
    for(const status of ['delivered','returned','cancelled'])for(const target of ['created','review','preparing','ready','dispatched','inTransit','delivered','returned','cancelled'])assert.equal(allowedTransition(actor,{...ready,status},target),false);
  }
});

test('role hierarchy is a complete strict server-side matrix for password administration',()=>{
  const {ROLE_RANK,canAdministerMember}=require('../src/policy');
  const roles=Object.keys(ROLE_RANK);
  const actor=(role,permissions=['manageEmployees'],extra={})=>({id:'actor',role,active:true,permissions,...extra});
  // general manager may administer every role.
  for(const target of roles)assert.equal(canAdministerMember(actor('generalManager',[]),target),true,`gm -> ${target}`);
  // delegated managers may never administer the general manager or a manager.
  for(const role of roles.filter(r=>r!=='generalManager'))for(const target of ['generalManager','manager'])assert.equal(canAdministerMember(actor(role),target),false,`${role} -> ${target}`);
  // dataEntry cannot administer anyone, including another dataEntry, even with manageEmployees.
  for(const target of roles)assert.equal(canAdministerMember(actor('dataEntry'),target),false,`dataEntry -> ${target}`);
  // manager -> sales/warehouse/dataEntry is allowed only with the documented extras.
  assert.equal(canAdministerMember(actor('manager',['manageEmployees','viewAllOrders','updateOrderStatus']),'sales'),true);
  assert.equal(canAdministerMember(actor('manager',['manageEmployees','updateOrderStatus']),'sales'),false);
  assert.equal(canAdministerMember(actor('manager',['manageEmployees','viewAllOrders']),'warehouse'),false);
  assert.equal(canAdministerMember(actor('manager',['manageEmployees']),'dataEntry'),true);
  // sales cannot administer a peer sales or warehouse without cross-team rights.
  assert.equal(canAdministerMember(actor('sales'),'sales'),false);
  assert.equal(canAdministerMember(actor('sales'),'warehouse'),false);
  assert.equal(canAdministerMember(actor('sales',['manageEmployees'],{salesSupervisorId:'sup'}),'dataEntry'),true);
  // warehouse may administer itself as a lead? no: equal rank is refused.
  assert.equal(canAdministerMember(actor('warehouse',['manageEmployees','updateOrderStatus','viewAllOrders']),'warehouse'),false);
  // warehouse leads may administer only lower-ranked entry staff, not sales.
  assert.equal(canAdministerMember(actor('warehouse',['manageEmployees']),'sales'),false);
  assert.equal(canAdministerMember(actor('warehouse',['manageEmployees']),'dataEntry'),true);
  // inactive or permission-less actors never pass.
  assert.equal(canAdministerMember({id:'x',role:'manager',active:false,permissions:['manageEmployees']},'dataEntry'),false);
  assert.equal(canAdministerMember(actor('manager',[]),'dataEntry'),false);
});

test('unrestricted internal status change allows any direction and blocks carrier contracts',()=>{
  const {internalStatusChangeReason,canChangeInternalStatus,INTERNAL_CORRECTION_STATUSES}=require('../src/policy');
  const ops=users.warehouse;
  const internal={createdBy:'wh',status:'preparing'};
  // Every internal target is allowed from any internal status.
  for(const from of ['created','review','preparing','ready','delivered','cancelled']){
    for(const target of INTERNAL_CORRECTION_STATUSES){
      assert.equal(internalStatusChangeReason(ops,{...internal,status:from},target),null,`${from} -> ${target} must be allowed`);
    }
  }
  // Carrier/dispatch states are never a valid internal target.
  for(const target of ['dispatched','inTransit','returned','partiallyDelivered','bogus','']){
    assert.equal(internalStatusChangeReason(ops,internal,target),'invalid_status');
  }
  // Internal status is SEPARATE from the carrier lifecycle: a confirmed
  // shipment (hasDelivery/tracking/Click refs/remote status) does NOT block an
  // internal edit, because the internal field is independent of the carrier.
  for(const patch of [{hasDelivery:true},{trackingNumber:'t'},{clickOrderRef:'r'},{providerOrderId:'p'},{remoteStatus:'delivered'},{dispatchState:'sent'}]){
    assert.equal(internalStatusChangeReason(ops,{...internal,...patch},'created'),null,`${JSON.stringify(patch)} must still allow an internal edit`);
  }
  // Only an in-flight or undetermined SEND blocks editing, and an unknown
  // current internal status is refused.
  for(const dispatchState of ['sending','needs_review']){
    assert.equal(internalStatusChangeReason(ops,{...internal,dispatchState},'created'),'dispatch_active');
  }
  assert.equal(internalStatusChangeReason(ops,{...internal,status:'weird_legacy'},'created'),'unknown_internal_status');
  // An assigned-but-unsent order stays editable.
  assert.equal(internalStatusChangeReason(ops,{...internal,companyId:'c1',hasDelivery:false},'created'),null);
  // Permission and visibility still apply.
  assert.equal(internalStatusChangeReason(users.entry,{createdBy:'wh'},'review'),'permission-denied');
  assert.equal(internalStatusChangeReason({id:'m',role:'manager',active:true,permissions:[]},internal,'review'),'permission-denied');
  assert.equal(canChangeInternalStatus(ops,internal,'created'),true);
});
