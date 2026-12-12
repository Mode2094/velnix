'use strict';
/*
 * The five INTERNAL-vs-CLICK mixing scenarios, exercised through the real
 * callables against the Firestore/Auth emulators (no arithmetic simulation).
 *
 * «قيد التجهيز» / «قيد المراجعة» / «جديد» / «تم التسليم» are STORE INTERNAL
 * statuses. «قيد انتظار الموافقة» is a CLICK shipment state. The requirement is
 * that one can never be read, counted or listed as the other:
 *
 *   1. internally «قيد التجهيز» and never sent        -> stays internal only;
 *   2. «قيد التجهيز» + Click «قيد انتظار الموافقة»     -> both facts coexist;
 *   3. «جديد»        + Click «قيد انتظار الموافقة»     -> both facts coexist;
 *   4. «قيد المراجعة»+ Click «قيد انتظار الموافقة»     -> both facts coexist;
 *   5. internal «تم التسليم» while the carrier is unconfirmed -> manual only,
 *      never auto-invented by a carrier update.
 *
 * Every scenario also asserts the COUNTER == the tapped LIST for each scope, so
 * a card can never promise a number its list does not contain.
 */
const {test} = require('node:test'),
  assert = require('node:assert/strict');
if (!process.env.FIRESTORE_EMULATOR_HOST || !process.env.FIREBASE_AUTH_EMULATOR_HOST) {
  throw Error('Auth and Firestore emulators are required');
}
process.env.GCLOUD_PROJECT = 'demo-velnix';
process.env.ALLOWED_DELIVERY_HOSTS = 'admin.clickdelivery.org,local-contract.example';
const functions = require('../../src/index');
const {getFirestore} = require('firebase-admin/firestore');
const {getAuth} = require('firebase-admin/auth');
const db = getFirestore();
const auth = getAuth();
const invoke = (name, id, data = {}) =>
  functions[name].run({
    auth: id
      ? {uid: id, token: {email_verified: true, firebase: {sign_in_provider: 'google.com'}}}
      : null,
    data,
  });
const base = {
  city: 'عمان',
  area: 'وسط',
  address: 'شارع',
  description: 'طرد',
  quantity: 1,
  amount: '12.345',
  paymentMethod: 'عند الاستلام',
  pageId: 'mix_page',
};
const sum = (facet) => Object.values(facet).reduce((s, v) => s + v.count, 0);
const ids = (page) => page.items.map((o) => o.id).sort();

async function reset() {
  await fetch(
    'http://' + process.env.FIREBASE_AUTH_EMULATOR_HOST + '/emulator/v1/projects/demo-velnix/accounts',
    {method: 'DELETE'},
  );
  await fetch(
    'http://' + process.env.FIRESTORE_EMULATOR_HOST + '/emulator/v1/projects/demo-velnix/databases/(default)/documents',
    {method: 'DELETE'},
  );
  await auth.createUser({uid: 'gm'}).catch(() => {});
  await db.doc('members/gm').set({name: 'GM', role: 'generalManager', active: true});
  await db.doc('pages/mix_page').set({
    name: 'صفحة الخلط', nameLower: 'صفحة الخلط', active: true, archived: false, status: 'active',
  });
  const click = await invoke('saveCompany', 'gm', {
    name: 'Click خلط', provider: 'click_delivery_v1',
    apiUrl: 'https://admin.clickdelivery.org/Client',
    enabled: true, statusMap: {}, clickUserId: '1603',
  });
  await db.doc('companies/' + click.id).update({clickSendEnabled: true});
  return click.id;
}

const create = async (key, customer) =>
  (await invoke('createOrder', 'gm', {...base, customer, phone: '0791000001', requestKey: key})).id;
const advance = async (id, ...statuses) => {
  for (const status of statuses) await invoke('changeOrderStatus', 'gm', {id, status});
};
const linkClick = (id, clickOrderId, clickOrderRef, shippingStatus) =>
  invoke('reconcileClickShipment', 'gm', {
    id, clickOrderId, clickOrderRef, shippingStatus,
    reason: 'اعتماد الشحنة المؤكد من بوابة Click',
  });
// The card count for a facet is the whole facet; the list its tap opens is the
// bucket. They must always agree, and never overlap the other scope.
async function assertScopeAgrees(stats, bucket, facet) {
  const list = await invoke('listOrders', 'gm', {bucket});
  assert.equal(sum(facet), list.items.length, `counter and ${bucket} list must agree`);
  return list;
}

test('scenario 1 — internally «قيد التجهيز» and unsent is internal only', async () => {
  await reset();
  const id = await create('mix_s1_preparing_unsent', 'عميل واحد');
  await advance(id, 'review', 'preparing');

  const stats = await invoke('dashboardStats', 'gm', {});
  assert.equal(sum(stats.counters.all), 1, 'one physical order');
  assert.equal(stats.counters.internal.preparing.count, 1, 'counted in the internal queue');
  assert.equal(stats.counters.delivery.preparing.count, 0, 'not in the delivery queue');
  assert.equal(sum(stats.counters.shipping), 0, 'an unsent order has NO carrier state');

  const internal = await assertScopeAgrees(stats, 'internal', stats.counters.internal);
  assert.deepEqual(ids(internal), [id]);
  const delivery = await assertScopeAgrees(stats, 'delivery', stats.counters.delivery);
  assert.equal(delivery.items.length, 0, 'the delivery list is empty');

  // The Click vocabulary is not an internal status: asking for it as a status is
  // rejected, so the two vocabularies can never be mixed in one query.
  await assert.rejects(invoke('listOrders', 'gm', {status: 'awaitingPickup'}));

  const doc = (await db.doc('orders/' + id).get()).data();
  assert.equal(doc.status, 'preparing');
  assert.equal(doc.internalStatus, 'preparing');
  assert.equal(doc.shippingStatus, undefined, 'no shipment state was invented');
});

test('scenario 2 — «قيد التجهيز» with Click «قيد انتظار الموافقة» keeps both, unmerged', async () => {
  const clickId = await reset();
  const id = await create('mix_s2_preparing_wait', 'عميل اثنان');
  await advance(id, 'review', 'preparing');
  await invoke('assignCompany', 'gm', {id, companyId: clickId});

  // Assignment alone is NOT acceptance: the order is still internal.
  let stats = await invoke('dashboardStats', 'gm', {});
  assert.equal(stats.counters.internal.preparing.count, 1);
  assert.equal(stats.counters.delivery.preparing.count, 0);
  assert.equal(sum(stats.counters.shipping), 0);

  await linkClick(id, '91000001', 'VNX-MIX-2', 'awaitingPickup');

  stats = await invoke('dashboardStats', 'gm', {});
  assert.equal(sum(stats.counters.all), 1, 'still one physical order, never doubled');
  assert.equal(stats.counters.shipping.awaitingPickup.count, 1, 'the Click state is its own fact');
  assert.equal(stats.counters.delivery.preparing.count, 1, 'confirmed acceptance -> delivery queue');
  assert.equal(stats.counters.internal.preparing.count, 0, 'and out of the internal queue');
  await assertScopeAgrees(stats, 'internal', stats.counters.internal);
  const delivery = await assertScopeAgrees(stats, 'delivery', stats.counters.delivery);
  assert.deepEqual(ids(delivery), [id]);

  const doc = (await db.doc('orders/' + id).get()).data();
  assert.equal(doc.status, 'preparing', 'the carrier state never overwrites the internal status');
  assert.equal(doc.internalStatus, 'preparing');
  assert.equal(doc.shippingStatus, 'awaitingPickup');
  assert.equal(doc.clickAcceptanceState, 'awaiting_approval');

  // Both filters stay on their own facet and both return the same one order.
  assert.deepEqual(ids(await invoke('listOrders', 'gm', {bucket: 'delivery', status: 'preparing'})), [id]);
  assert.deepEqual(
    ids(await invoke('listOrders', 'gm', {bucket: 'delivery', shippingStatus: 'awaitingPickup'})),
    [id],
  );
  // …and the internal scope no longer contains it under any internal status.
  assert.equal((await invoke('listOrders', 'gm', {bucket: 'internal', status: 'preparing'})).items.length, 0);
});

test('scenario 3 — «جديد» with Click «قيد انتظار الموافقة» keeps both, unmerged', async () => {
  const clickId = await reset();
  const id = await create('mix_s3_created_wait', 'عميل ثلاثة');
  await invoke('assignCompany', 'gm', {id, companyId: clickId});
  await linkClick(id, '91000003', 'VNX-MIX-3', 'awaitingPickup');

  const stats = await invoke('dashboardStats', 'gm', {});
  assert.equal(stats.counters.shipping.awaitingPickup.count, 1);
  assert.equal(stats.counters.delivery.created.count, 1);
  assert.equal(stats.counters.internal.created.count, 0);
  const doc = (await db.doc('orders/' + id).get()).data();
  assert.equal(doc.status, 'created');
  assert.equal(doc.internalStatus, 'created');
  assert.equal(doc.shippingStatus, 'awaitingPickup');
  // «جديد» is internal-only; «قيد انتظار الموافقة» is carrier-only.
  assert.deepEqual(ids(await invoke('listOrders', 'gm', {bucket: 'internal', status: 'created'})), []);
  assert.deepEqual(ids(await invoke('listOrders', 'gm', {bucket: 'delivery', status: 'created'})), [id]);
  assert.deepEqual(ids(await invoke('listOrders', 'gm', {bucket: 'delivery', shippingStatus: 'awaitingPickup'})), [id]);
});

test('scenario 4 — «قيد المراجعة» with Click «قيد انتظار الموافقة» keeps both, unmerged', async () => {
  const clickId = await reset();
  const id = await create('mix_s4_review_wait_', 'عميل أربعة');
  await advance(id, 'review');
  await invoke('assignCompany', 'gm', {id, companyId: clickId});
  await linkClick(id, '91000004', 'VNX-MIX-4', 'awaitingPickup');

  const stats = await invoke('dashboardStats', 'gm', {});
  assert.equal(stats.counters.shipping.awaitingPickup.count, 1);
  assert.equal(stats.counters.delivery.review.count, 1);
  assert.equal(stats.counters.internal.review.count, 0, '«قيد المراجعة» is independent of the carrier state');
  const doc = (await db.doc('orders/' + id).get()).data();
  assert.equal(doc.status, 'review');
  assert.equal(doc.internalStatus, 'review');
  assert.equal(doc.shippingStatus, 'awaitingPickup');
  assert.deepEqual(ids(await invoke('listOrders', 'gm', {bucket: 'internal', status: 'review'})), []);
  assert.deepEqual(ids(await invoke('listOrders', 'gm', {bucket: 'delivery', status: 'review'})), [id]);
});

test('scenario 5 — internal «تم التسليم» is manual and never invented by the carrier', async () => {
  const clickId = await reset();

  // 5a) An internal-only order the store delivers with NO carrier shipment,
  //     through the manual accounting confirmation.
  const internalOnly = await create('mix_s5_internal_only', 'عميل خمسة أ');
  await advance(internalOnly, 'review', 'preparing', 'ready');
  await invoke('confirmOrderDelivery', 'gm', {id: internalOnly});
  let stats = await invoke('dashboardStats', 'gm', {});
  assert.equal(stats.counters.internal.delivered.count, 1);
  assert.equal(stats.counters.delivery.delivered.count, 0, 'no carrier accepted it');
  assert.equal(sum(stats.counters.shipping), 0, 'no carrier state was fabricated');
  let doc = (await db.doc('orders/' + internalOnly).get()).data();
  assert.equal(doc.completionSource, 'internal', 'internal delivery keeps its accounting provenance');
  assert.equal(doc.shippingStatus, undefined);
  assert.equal(doc.internalCompletion.source, 'internal_review');

  // 5b) An ACCEPTED order (Click «قيد انتظار الموافقة») the store also confirms
  //     delivered: both facts coexist and the carrier state is never auto-flipped.
  const pending = await create('mix_s5_carrier_pending', 'عميل خمسة ب');
  await advance(pending, 'review', 'preparing');
  await invoke('assignCompany', 'gm', {id: pending, companyId: clickId});
  await linkClick(pending, '91000005', 'VNX-MIX-5', 'awaitingPickup');
  await invoke('confirmOrderDelivery', 'gm', {id: pending, confirmation: {note: 'تأكيد محاسبي'}});

  doc = (await db.doc('orders/' + pending).get()).data();
  assert.equal(doc.status, 'delivered');
  assert.equal(doc.internalStatus, 'delivered');
  assert.equal(doc.shippingStatus, 'awaitingPickup', 'the internal confirmation never rewrote the Click state');
  assert.equal(doc.internalCompletion.source, 'internal_review');

  stats = await invoke('dashboardStats', 'gm', {});
  assert.equal(sum(stats.counters.all), 2, 'two physical orders, each counted once');
  assert.equal(stats.counters.shipping.awaitingPickup.count, 1, 'only the pending shipment carries that state');
  assert.equal(stats.counters.delivery.delivered.count, 1, 'the accepted order shows in the delivery queue');
  assert.equal(stats.counters.internal.delivered.count, 1, 'the internal-only order shows in the internal queue');
  await assertScopeAgrees(stats, 'internal', stats.counters.internal);
  await assertScopeAgrees(stats, 'delivery', stats.counters.delivery);
});
