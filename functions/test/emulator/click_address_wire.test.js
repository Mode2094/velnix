'use strict';
/*
 * Full-path proof that the order Velnix actually transmits to Click carries the
 * COMPLETE address.
 *
 * Unlike the other Click emulator tests, this one does NOT stub sendClickOrder.
 * It replaces only the carrier NETWORK (global fetch), so the REAL
 * dispatchOrder -> createDeliveryShipment -> sendClickOrder -> setOrderBody path
 * serialises the request. The captured wire body is asserted, which is exactly
 * what lands in Click's «العنوان» column.
 */
const {test,before,after}=require('node:test'),assert=require('node:assert/strict');
if(!process.env.FIRESTORE_EMULATOR_HOST)throw Error('Firestore emulator required');
process.env.GCLOUD_PROJECT='demo-velnix';
process.env.ALLOWED_DELIVERY_HOSTS='admin.clickdelivery.org';
process.env.CLICK_SEND_ALLOWED_COMPANY_IDS='click_addr';

// KMS is injected (no KMS in the emulator); the payload builder is the real one.
const delivery=require('../../src/delivery');
delivery.decryptSecret=async()=>'local-fixture-password';

const captured={setorder:null,getorder:null};
const realFetch=global.fetch;
global.fetch=async(url,options={})=>{
  const u=typeof url==='string'?url:String(url);
  const body=options.body?JSON.parse(options.body):null;
  if(u.endsWith('/setorder')){
    captured.setorder={url:u,method:options.method,headers:options.headers,body};
    // The only documented confirmed-creation evidence: a positive Order_ID.
    return new Response(JSON.stringify({Order_ID:777001}),{status:200,headers:{'Content-Type':'application/json'}});
  }
  if(u.endsWith('/getorder')){
    captured.getorder={url:u,method:options.method,body};
    return new Response(JSON.stringify({result:{Stat_App_Nm:'قيد انتظار الموافقة',Status_Date:'2026-10-19T00:00:00',Ord_Status_Note:'شحنة قيد انتظار الموافقة',Ord_Amt_Duo:0,Ord_Ship_Discount:0,Ord_Will_Pay_Amt:1}}),{status:200,headers:{'Content-Type':'application/json'}});
  }
  throw Error('unexpected carrier transport '+u);
};

const functions=require('../../src/index');
const {getFirestore}=require('firebase-admin/firestore'),{getApp,deleteApp}=require('firebase-admin/app');
const db=getFirestore();
const auth={uid:'addr_gm',token:{email_verified:true,firebase:{sign_in_provider:'google.com'}}};
const dispatch=id=>functions.sendOrderToDelivery.run({auth,data:{id}});

before(async()=>{
  await db.doc('members/addr_gm').set({name:'Addr GM',role:'generalManager',active:true,permissions:[]});
  await db.doc('companies/click_addr').set({name:'Click Addr',provider:'click_delivery_v1',apiUrl:'https://admin.clickdelivery.org/Client',clickUserId:1603,clickSendEnabled:true,enabled:true,archived:false,statusMap:{}});
  await db.doc('companySecrets/click_addr').set({apiTokenCiphertext:'mock-ciphertext'});
});
after(async()=>{global.fetch=realFetch;await db.terminate();await deleteApp(getApp());});

test('the real dispatch path puts the complete address in the Click setorder body',async()=>{
  captured.setorder=null;captured.getorder=null;
  const id='addr_wire_1';
  await db.doc('orders/'+id).set({
    customer:'عميل العنوان',phone:'0791234567',
    // The governorate is repeated inside the free-text area, exactly like the
    // real production data; the street carries the rest of the location.
    city:'المفرق',area:'المفرق الخالدية',address:'شارع الملك حسين',
    description:'طرد',quantity:1,amountMinor:12345,
    orderNumber:'VNX-000486',
    createdBy:'addr_gm',status:'ready',dispatchState:'idle',companyId:'click_addr',orderType:'normal',revision:0,
  });

  await dispatch(id);

  assert.ok(captured.setorder,'the setorder request must have been transmitted to Click');
  assert.equal(captured.setorder.method,'POST');
  assert.equal(captured.setorder.url,'https://admin.clickdelivery.org/Client/setorder');
  assert.equal(captured.setorder.headers.Authorization,'client');
  const body=captured.setorder.body;
  // THE assertion the store asked for: the address really left Velnix, complete
  // and deduplicated, in Reciver_Address — Click's «العنوان».
  assert.equal(body.Reciver_Address,'المفرق - الخالدية - شارع الملك حسين');
  assert.ok(body.Reciver_Address.includes('المفرق'));
  assert.ok(body.Reciver_Address.includes('الخالدية'));
  assert.ok(body.Reciver_Address.includes('شارع الملك حسين'));
  assert.equal(body.Client_Serial,'VNX-000486');
  // The shipment was recorded as sent with the same merchant reference.
  const d=(await db.doc('orders/'+id).get()).data();
  assert.equal(d.dispatchState,'sent');
  assert.equal(d.clickOrderRef,'VNX-000486');
});
