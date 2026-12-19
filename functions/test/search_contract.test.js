'use strict';
const {test}=require('node:test');const assert=require('node:assert/strict');const fs=require('node:fs');const path=require('node:path');
const src=fs.readFileSync(path.join(__dirname,'../src/index.js'),'utf8');
const indexes=JSON.parse(fs.readFileSync(path.join(__dirname,'../../firestore.indexes.json'),'utf8')).indexes;
test('new orders and edits index names and phone for backend search',()=>{
  assert.match(src,/fields\.phoneDigits=fields\.phone\.replace/);
  assert.match(src,/fields\.customerKey=normalizeCustomer\(fields\.customer\)/);
});
test('search is authenticated and filtered through the visibility policy',()=>{
  const start=src.indexOf('exports.searchOrders=');const end=src.indexOf('exports.dashboardStats=',start);
  const search=src.slice(start,end);
  assert.match(search,/await requireAuth\(req\)/);
  assert.match(search,/canSeeOrder\(user/);
  assert.match(search,/scopeQueries\(user,filters\)/);
  assert.match(search,/matchingFilters/);
});
test('required indexes for scoped search are recorded',()=>{
  const indexed=(paths)=>indexes.some(i=>i.collectionGroup==='orders'&&paths.every(p=>i.fields.some(f=>f.fieldPath===p)));
  assert.ok(indexed(['createdBy','customerKey']));
  assert.ok(indexed(['createdBy','phoneDigits']));
});
test('ambiguous dispatch is blocked from automatic re-send',()=>{
  assert.match(src,/o\.dispatchState==='needs_review'/);
  assert.match(src,/dispatchState:'needs_review'/);
});
test('uncertain dispatch has audited manager-only recovery',()=>{
  const begin=src.indexOf('exports.resolveDispatchException=');const end=src.indexOf('exports.listMembers=',begin);
  const section=src.slice(begin,end);
  assert.ok(begin>0);
  assert.match(section,/user\.role!=='generalManager'/);
  assert.match(section,/canResolveDispatch\(o\)/);
  assert.match(section,/order\.dispatch_exception_resolved/);
  assert.match(section,/trackingNumber/);
  // A Click decision is evidence-gated: a free-text note alone can never
  // re-open the order for a resend. The gate requires a read-only getorder
  // verdict, and the decision never calls setorder.
  assert.match(section,/evaluateClickResolveDecision/);
  assert.match(section,/verifyClickOrderRead/);
  assert.doesNotMatch(section,/sendClickOrder\(/);
  assert.doesNotMatch(section,/createDeliveryShipment\(/);
});
test('delivery company management keeps its actions without duplicated status cards',()=>{
  const admin=fs.readFileSync(path.join(__dirname,'../../lib/live/live_admin.dart'),'utf8');
  const demo=fs.readFileSync(path.join(__dirname,'../../lib/screens/delivery_screens.dart'),'utf8');
  const gateway=fs.readFileSync(path.join(__dirname,'../../lib/live/gateway.dart'),'utf8');
  for(const ui of [admin,demo]){
    assert.doesNotMatch(ui,/الطلبات حسب الحالة/);
    assert.doesNotMatch(ui,/CompanyStatusCards/);
    assert.doesNotMatch(ui,/CompanyOrderListScreen/);
  }
  // The removed cards were the only caller of the per-company status counts.
  assert.doesNotMatch(gateway,/companyStats/);
  // Management functions stay reachable from the live screen.
  for(const label of ["'تعديل'","'أرشفة'","'استعادة الشركة'","'اختبار الاتصال'"])
    assert.ok(admin.includes(`label: const Text(${label})`),label);
});
test('archiving does not stop incoming updates for previously sent shipments',()=>{
  const webhook=src.slice(src.indexOf('exports.deliveryWebhook='),src.indexOf('exports.reconcileDeliveryStatuses='));
  const polling=src.slice(src.indexOf('exports.reconcileDeliveryStatuses='),src.indexOf('exports.registerDevice='));
  // Missing secrets permit rejection before decrypt, never block archived
  // reference shipments from updates through either supported path.
  assert.match(webhook,/companyCredentials\(companyId,\{allowInactive:true(?:,requireSecrets:false)?\}\)/);
  assert.match(polling,/companyCredentials\(o\.companyId,\{allowInactive:true\}\)/);
});
test('the store-wide display facet is one derived classifier shared by counters and lists',()=>{
  const display=fs.readFileSync(path.join(__dirname,'../src/display_status.js'),'utf8');
  const query=fs.readFileSync(path.join(__dirname,'../src/query.js'),'utf8');
  const view=fs.readFileSync(path.join(__dirname,'../src/order_view.js'),'utf8');
  // One classifier, one vocabulary: the internal statuses, the carrier states
  // namespaced by `ship_` (so a shared Arabic name can never collapse two
  // different facts) and the two explicit non-carrier markers.
  assert.match(display,/const CARRIER_PREFIX='ship_'/);
  assert.match(display,/const DISPLAY_REVIEW='review_dispatch'/);
  assert.match(display,/const DISPLAY_SENT_UNKNOWN='sent_unknown'/);
  assert.match(display,/o\.dispatchState==='needs_review'/);
  assert.match(display,/o\.deliveryAccepted===true/);
  assert.match(display,/carrierDisplayKey\(state\)/);
  // The lists and the counters both go through it, so a list always matches its
  // counter; an unknown key is rejected instead of silently widening a list.
  assert.match(query,/displayStateOf\(order\)!==filters\.display/);
  assert.match(query,/invalid_display_status/);
  assert.match(src,/counter\.display=display/);
  assert.match(src,/where\('dispatchState','==','needs_review'\)/);
  // The derived state is READ-ONLY: it is never written back to an order, so the
  // internal status stays exactly the value the employee set.
  assert.doesNotMatch(display,/FieldValue/);
  assert.doesNotMatch(src,/displayState:/);
  // The public order exposes the derived state beside — never instead of — the
  // real internal status.
  assert.match(view,/displayState,displayKind:displayKindOf\(displayState\),displayStale/);
  assert.match(view,/status:o\.status,internalStatus:require\('\.\/policy'\)\.internalStatusOf\(o\)/);
});
