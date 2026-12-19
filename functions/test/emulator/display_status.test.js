'use strict';
// Real emulator integration for the store-wide DISPLAY classification
// («جميع طلبات المتجر»). Every assertion goes through the actual callables
// against the Firestore/Auth emulators (no arithmetic simulation):
// createOrder, changeOrderStatus, assignCompany, reconcileClickShipment,
// listOrders, searchOrders and dashboardStats.
//
// It proves the display contract end to end:
//   * a Click-CONFIRMED shipment shows its REAL carrier state, never the stale
//     internal status;
//   * an UNSENT order keeps its real internal status;
//   * a confirmed-but-not-yet-read shipment and an unresolved send are explicit
//     states that never claim a shipment;
//   * a failed Click read keeps the LAST CONFIRMED state and marks it not updated;
//   * the internal status and `internalCompletion` are never touched;
//   * a carrier state whose Arabic name is shared with an internal status cannot
//     collapse into it (exact partition);
//   * every display tile's count is exactly the list it opens, the partition is
//     exact (nothing lost, nothing counted twice) and a list matches its counter.
const {test} = require('node:test'),
  assert = require('node:assert/strict');
if (!process.env.FIRESTORE_EMULATOR_HOST || !process.env.FIREBASE_AUTH_EMULATOR_HOST) {
  throw Error('Auth and Firestore emulators are required');
}
process.env.GCLOUD_PROJECT = 'demo-velnix';
process.env.ALLOWED_DELIVERY_HOSTS = 'admin.clickdelivery.org,local-contract.example';
const functions = require('../../src/index');
const {getFirestore, FieldValue} = require('firebase-admin/firestore');
const {getAuth} = require('firebase-admin/auth');
const {DISPLAY_STATES} = require('../../src/display_status');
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
  city: 'عمان', area: 'وسط', address: 'شارع', description: 'طرد',
  quantity: 1, amount: '12.345', paymentMethod: 'عند الاستلام', pageId: 'disp_page',
};
const grandTotal = (stats) =>
  Object.values(stats.counters.all).reduce((sum, v) => sum + v.count, 0);
const displayTotal = (stats) =>
  Object.values(stats.counters.display).reduce((sum, v) => sum + v.count, 0);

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
  await db.doc('pages/disp_page').set({
    name: 'صفحة العرض', nameLower: 'صفحة العرض', active: true, archived: false, status: 'active',
  });
  const click = await invoke('saveCompany', 'gm', {
    name: 'Click عرض', provider: 'click_delivery_v1',
    apiUrl: 'https://admin.clickdelivery.org/Client',
    enabled: true, statusMap: {}, clickUserId: '1603',
  });
  await db.doc('companies/' + click.id).update({clickSendEnabled: true});
  return click.id;
}

// Creates an order and walks it to «قيد التجهيز» (preparing).
async function makePreparing(customer, phone, key) {
  const r = await invoke('createOrder', 'gm', {...base, customer, phone, requestKey: key});
  await invoke('changeOrderStatus', 'gm', {id: r.id, status: 'review'});
  await invoke('changeOrderStatus', 'gm', {id: r.id, status: 'preparing'});
  return r.id;
}

// Confirms a real carrier state (the same path a manager uses to link a
// shipment). It writes `deliveryAccepted` and never regenerates `status`.
let policySeq = 90000000;
async function confirm(id, state) {
  policySeq += 1;
  await invoke('reconcileClickShipment', 'gm', {
    id, clickOrderId: String(policySeq), clickOrderRef: `VNX-DS-${policySeq}`,
    shippingStatus: state, reason: 'حالة شحنة مؤكدة من بوابة Click',
  });
}
const listDisplay = (key) => invoke('listOrders', 'gm', {display: key, pageSize: 50});
const displayStateOf = async (id) => {
  const page = await invoke('listOrders', 'gm', {bucket: 'all', pageSize: 50});
  return page.items.find((o) => o.id === id).displayState;
};

test('a confirmed Click shipment shows its real carrier state, never the stale internal status', async () => {
  const clickId = await reset();
  // Five orders, all internally «قيد التجهيز». Only one is unsent.
  const unsent = await makePreparing('غير مرسل', '0791000001', 'ds_t1_unsent_000001');
  const awaiting = await makePreparing('بانتظار الموافقة', '0791000002', 'ds_t1_await_000001');
  const inTransit = await makePreparing('في الشحن', '0791000003', 'ds_t1_transit_00001');
  const delivered = await makePreparing('تم التسليم بالشحنة', '0791000004', 'ds_t1_deliver_00001');
  const returned = await makePreparing('مرتجع', '0791000005', 'ds_t1_return_000001');
  for (const id of [awaiting, inTransit, delivered, returned]) {
    await invoke('assignCompany', 'gm', {id, companyId: clickId});
  }
  await confirm(awaiting, 'awaitingPickup');
  await confirm(inTransit, 'outForDelivery');
  await confirm(delivered, 'delivered');
  await confirm(returned, 'returned');

  // The store-wide state of each order: the real carrier state when the company
  // confirmed the shipment, the real internal status when it did not.
  assert.equal(await displayStateOf(unsent), 'preparing');
  assert.equal(await displayStateOf(awaiting), 'ship_awaitingPickup');
  assert.equal(await displayStateOf(inTransit), 'ship_outForDelivery');
  assert.equal(await displayStateOf(delivered), 'ship_delivered');
  assert.equal(await displayStateOf(returned), 'ship_returned');

  const stats = await invoke('dashboardStats', 'gm', {});
  // The INTERNAL status is untouched by the carrier update: all five are still
  // «قيد التجهيز» internally.
  assert.equal(stats.counters.all.preparing.count, 5, 'the carrier update never changes the internal status');
  // No internal accounting «تم التسليم» was forged by a carrier delivery.
  assert.equal(stats.counters.internal.delivered.count, 0);
  assert.equal(stats.counters.delivery.delivered.count, 0, 'delivered is not an internal status here');
  // The display partition: one unsent internal + one carrier state each.
  assert.equal(stats.counters.display.preparing.count, 1, 'only the unsent order stays in «قيد التجهيز»');
  assert.equal(stats.counters.display['ship_awaitingPickup'].count, 1);
  assert.equal(stats.counters.display['ship_outForDelivery'].count, 1);
  assert.equal(stats.counters.display['ship_delivered'].count, 1);
  assert.equal(stats.counters.display['ship_returned'].count, 1);
  assert.equal(stats.counters.display.delivered.count, 0, 'the internal «تم التسليم» tile stays empty');

  // Each list opens exactly the orders its tile counted.
  assert.deepEqual((await listDisplay('preparing')).items.map((o) => o.id), [unsent]);
  assert.deepEqual((await listDisplay('ship_awaitingPickup')).items.map((o) => o.id), [awaiting]);
  assert.deepEqual((await listDisplay('ship_outForDelivery')).items.map((o) => o.id), [inTransit]);
  assert.deepEqual((await listDisplay('ship_delivered')).items.map((o) => o.id), [delivered]);
  assert.deepEqual((await listDisplay('ship_returned')).items.map((o) => o.id), [returned]);
  // A confirmed order can never appear under the stale internal «قيد التجهيز».
  assert.equal((await listDisplay('preparing')).items.some((o) => o.id === awaiting), false);
});

test('the internal status and the amount-confirmation fields are never modified by the display view', async () => {
  const clickId = await reset();
  const id = await makePreparing('عميل داخلي', '0792000001', 'ds_t2_internal_0001');
  await invoke('assignCompany', 'gm', {id, companyId: clickId});
  const before = (await db.doc('orders/' + id).get()).data();
  await confirm(id, 'outForDelivery');
  // Read the display view several times; it must never write anything.
  await invoke('dashboardStats', 'gm', {});
  await listDisplay('ship_outForDelivery');
  const after = (await db.doc('orders/' + id).get()).data();
  assert.equal(after.status, before.status);
  assert.equal(after.status, 'preparing');
  // The derived view never invents an internal status override beyond the real
  // internal status the order already carries.
  assert.equal(after.internalStatus, 'preparing');
  assert.equal(after.internalCompletion, undefined, 'no manual accounting confirmation is invented');
  // The internal status stays independently readable and filterable.
  const byInternal = await invoke('listOrders', 'gm', {status: 'preparing', bucket: 'all'});
  assert.deepEqual(byInternal.items.map((o) => o.id), [id]);
});

test('a carrier state sharing its name with an internal status never collapses into it', async () => {
  const clickId = await reset();
  // X: an internal «تم التسليم» (manual accounting) on an order with no shipment.
  const x = await makePreparing('تسليم داخلي', '0793000001', 'ds_t3_internal_deliv');
  await invoke('changeOrderStatus', 'gm', {id: x, status: 'ready'});
  await invoke('changeOrderStatus', 'gm', {id: x, status: 'delivered'});
  // Y: a Click-CONFIRMED shipment whose carrier state is also «تم التسليم».
  const y = await makePreparing('تسليم الشحنة', '0793000002', 'ds_t3_carrier_deliv0');
  await invoke('assignCompany', 'gm', {id: y, companyId: clickId});
  await confirm(y, 'delivered');

  const stats = await invoke('dashboardStats', 'gm', {});
  assert.equal(stats.counters.display.delivered.count, 1, 'the internal Delivered tile counts the internal order');
  assert.equal(stats.counters.display['ship_delivered'].count, 1, 'the carrier Delivered tile counts the shipment');
  assert.deepEqual((await listDisplay('delivered')).items.map((o) => o.id), [x]);
  assert.deepEqual((await listDisplay('ship_delivered')).items.map((o) => o.id), [y]);
  assert.equal(await displayStateOf(x), 'delivered');
  assert.equal(await displayStateOf(y), 'ship_delivered');
});

test('an unresolved send and a not-yet-read shipment are explicit states that claim no carrier state', async () => {
  const clickId = await reset();
  // needs_review: the send outcome itself is unknown.
  const review = await makePreparing('إرسال غير محسوم', '0794000001', 'ds_t4_review_00001');
  await db.doc('orders/' + review).update({
    companyId: clickId, hasDelivery: true, dispatchState: 'needs_review', deliveryAccepted: false,
  });
  // Confirmed acceptance but the carrier state has not been read yet.
  const unknown = await makePreparing('شحنة بلا حالة', '0794000002', 'ds_t4_unknown_0001');
  await db.doc('orders/' + unknown).update({
    companyId: clickId, hasDelivery: true, dispatchState: 'sent', deliveryAccepted: true,
    providerOrderId: '99990001', clickOrderRef: 'VNX-SU-1',
    shippingStatus: FieldValue.delete(), clickSyncState: 'ok',
  });

  const stats = await invoke('dashboardStats', 'gm', {});
  assert.equal(stats.counters.display.review_dispatch.count, 1);
  assert.equal(stats.counters.display.sent_unknown.count, 1);
  // Neither is presented as a carrier state and neither is a stale internal one.
  assert.equal(stats.counters.display.preparing.count, 0);
  const carrierTotal = Object.entries(stats.counters.display)
    .filter(([k]) => k.startsWith('ship_'))
    .reduce((sum, [, v]) => sum + v.count, 0);
  assert.equal(carrierTotal, 0, 'an unresolved/not-yet-read send invents no carrier state');
  assert.deepEqual((await listDisplay('review_dispatch')).items.map((o) => o.id), [review]);
  assert.deepEqual((await listDisplay('sent_unknown')).items.map((o) => o.id), [unknown]);
  assert.equal(await displayStateOf(review), 'review_dispatch');
  assert.equal(await displayStateOf(unknown), 'sent_unknown');
});

test('a failed Click read keeps the last confirmed state and marks it as not updated', async () => {
  const clickId = await reset();
  const id = await makePreparing('مزامنة فاشلة', '0795000001', 'ds_t5_stale_000001');
  await invoke('assignCompany', 'gm', {id, companyId: clickId});
  await confirm(id, 'outForDelivery');
  assert.equal(await displayStateOf(id), 'ship_outForDelivery');

  // The newest read failed: the stored state is the last confirmed one.
  await db.doc('orders/' + id).update({clickSyncState: 'failed', clickSyncUnverified: true});
  const stale = (await invoke('listOrders', 'gm', {bucket: 'all', pageSize: 50}))
    .items.find((o) => o.id === id);
  assert.equal(stale.displayState, 'ship_outForDelivery', 'the last confirmed carrier state is kept');
  assert.equal(stale.displayStale, true, 'the state is marked as not updated');
  assert.equal(stale.displayKind, 'carrier');
  // It never reverts to the internal «قيد التجهيز».
  assert.notEqual(stale.displayState, 'preparing');
  const stats = await invoke('dashboardStats', 'gm', {});
  assert.equal(stats.counters.display['ship_outForDelivery'].count, 1);
  assert.equal(stats.counters.display.preparing.count, 0);
});

test('every display tile count equals the list it opens and the partition is exact', async () => {
  const clickId = await reset();
  // A mixed set: an unresolved send, a confirmed «في مخزن الشحن» and a
  // confirmed «مرتجع».
  const unresolved = await makePreparing('عميل غير محسوم', '0796000000', 'ds_t6_mix_0_000000');
  const warehouse = await makePreparing('عميل مخزن', '0796000001', 'ds_t6_mix_1_000000');
  const returnedOrder = await makePreparing('عميل مرتجع', '0796000002', 'ds_t6_mix_2_000000');
  await invoke('changeOrderStatus', 'gm', {id: warehouse, status: 'ready'});
  await invoke('assignCompany', 'gm', {id: warehouse, companyId: clickId});
  await confirm(warehouse, 'carrierWarehouse');
  await invoke('changeOrderStatus', 'gm', {id: returnedOrder, status: 'ready'});
  await invoke('assignCompany', 'gm', {id: returnedOrder, companyId: clickId});
  await confirm(returnedOrder, 'returned');
  await db.doc('orders/' + unresolved).update({
    dispatchState: 'needs_review', companyId: clickId, hasDelivery: true,
  });

  const stats = await invoke('dashboardStats', 'gm', {});
  const total = grandTotal(stats);
  assert.equal(total, 3);
  // Nothing lost, nothing counted twice.
  assert.equal(displayTotal(stats), total, 'the display partition equals the store total');
  assert.deepEqual(
    Object.keys(stats.counters.display).sort(),
    [...DISPLAY_STATES].sort(),
    'the display facet exposes exactly the documented vocabulary',
  );
  // Each tile's count is exactly the list it opens.
  for (const key of DISPLAY_STATES) {
    const counted = stats.counters.display[key].count;
    const page = await listDisplay(key);
    assert.equal(page.items.length, counted, `tile «${key}» count must equal its list`);
  }
  // The sum of the tiles equals the store total (exact partition).
  const summed = DISPLAY_STATES.reduce((sum, key) => sum + stats.counters.display[key].count, 0);
  assert.equal(summed, total);

  // Search + display filter stay consistent with the counter.
  const search = await invoke('searchOrders', 'gm', {query: 'عميل', display: 'ship_carrierWarehouse', pageSize: 30});
  assert.equal(search.items.length, stats.counters.display.ship_carrierWarehouse.count);
  assert.ok(search.items.every((o) => o.displayState === 'ship_carrierWarehouse'));
});

test('an invalid display key is rejected instead of silently widening the list', async () => {
  await reset();
  const result = await invoke('listOrders', 'gm', {display: 'not_a_real_state'}).catch(
    (e) => e,
  );
  assert.ok(result instanceof Error, 'an unknown display key must be rejected');
  assert.match(String(result.message || result), /حالة عرض/);
});
