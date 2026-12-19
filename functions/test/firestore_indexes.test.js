'use strict';
// Production-only guard for `dashboardStats` aggregation queries.
//
// The Firestore emulator does NOT enforce composite indexes: an aggregate that
// happens to need one keeps working locally and then fails in production with
// `FAILED_PRECONDITION` (a live [500] on the dashboard). `sum(amountMinor)`
// aggregations need the summed field inside the composite index, so this test
// pins the required index matrix against firestore.indexes.json so CI fails
// before the deploy does.
const test = require('node:test'),
  assert = require('node:assert/strict');
const path = require('node:path');

const indexes = JSON.parse(
  require('node:fs').readFileSync(
    path.join(__dirname, '..', '..', 'firestore.indexes.json'),
    'utf8',
  ),
).indexes;

// One entry per collection+field-set, ignoring field order and the array-config
// searches. Equality-only queries match any field order, so compare sorted sets.
const present = new Set(
  indexes.map((i) =>
    i.collectionGroup + '|' + i.fields
      .filter((f) => f.order)
      .map((f) => f.fieldPath)
      .sort()
      .join(','),
  ),
);

// Every scope combination the dashboard can push down together with the two
// new display facets. Mirrors the existing status+deliveryAccepted matrix:
// optional creator, optional company, optional company+creator, each with an
// optional createdAt window.
const SCOPES = [[], ['createdBy'], ['companyId'], ['companyId', 'createdBy']];
const WINDOWS = [[], ['createdAt']];

// The display facet aggregations that use `sum(amountMinor)`:
//   reviewByStatus   -> status + dispatchState
//   acceptedByState  -> deliveryAccepted + shippingStatus
const FACETS = [
  ['status', 'dispatchState'],
  ['deliveryAccepted', 'shippingStatus'],
];

test('every dashboard amount facet has the composite index Firestore needs', () => {
  const missing = [];
  for (const facet of FACETS) {
    for (const scope of SCOPES) {
      for (const window of WINDOWS) {
        const fields = [...scope, ...facet, ...window, 'amountMinor'];
        const key = 'orders|' + [...fields].sort().join(',');
        if (!present.has(key)) missing.push(fields);
      }
    }
  }
  assert.deepEqual(
    missing,
    [],
    'missing composite indexes (equality + amountMinor) for dashboard facets',
  );
});
