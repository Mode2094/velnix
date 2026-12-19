'use strict';
// The SINGLE display classifier for the ALL-store view («جميع طلبات المتجر»).
//
// An order has exactly ONE operational state here, so the status column, the
// status filter, the counters and the cards can never disagree:
//
//   1. dispatchState === 'needs_review'  -> 'review_dispatch'
//      The send outcome itself is unknown; the order is never presented as a
//      shipment and never as a carrier state.
//   2. deliveryAccepted === true (the carrier CONFIRMED the shipment) ->
//      the carrier state reported by the company (shippingStatus), or
//      'sent_unknown' while no carrier state has been read yet.
//   3. otherwise -> the real INTERNAL status (created/review/preparing/...).
//
// This is a DERIVED view: it reads existing fields and never writes, mutates or
// re-labels `status`/`internalStatus`.
//
// The INTERNAL and CARRIER vocabularies overlap by name on purpose (both have
// «تم التسليم»/«مرتجع»/«ملغي»), so a carrier state is exposed under an explicit
// `ship_` prefix. Without it the two facts would collapse into ONE key and a
// carrier delivery would be counted as an internal accounting confirmation.
const {STATUSES}=require('./policy');
const {SHIPPING_STATUSES,shippingStatus}=require('./shipping_status');

const DISPLAY_REVIEW='review_dispatch';
const DISPLAY_SENT_UNKNOWN='sent_unknown';
// Prefix that namespaces every carrier (delivery-company) state.
const CARRIER_PREFIX='ship_';

// Keys that belong to the internal store vocabulary.
const DISPLAY_INTERNAL=Object.freeze([...STATUSES]);
// Keys that belong to the delivery-company (carrier) vocabulary.
const DISPLAY_CARRIER=Object.freeze(SHIPPING_STATUSES.map(carrierDisplayKey));
// Every accepted display key, in a stable order: unresolved send first, then the
// internal statuses, then the carrier states, then the explicit "sent but not
// confirmed yet" marker. No key is repeated, so it is a real partition.
const DISPLAY_STATES=Object.freeze([
  DISPLAY_REVIEW,
  ...STATUSES,
  ...DISPLAY_CARRIER,
  DISPLAY_SENT_UNKNOWN,
]);

function carrierDisplayKey(state){return `${CARRIER_PREFIX}${state}`;}
function carrierStateOf(key){
  if(typeof key!=='string'||!key.startsWith(CARRIER_PREFIX))return null;
  const state=key.slice(CARRIER_PREFIX.length);
  return SHIPPING_STATUSES.includes(state)?state:null;
}

function displayStateOf(order) {
  const o=order||{};
  if(o.dispatchState==='needs_review')return DISPLAY_REVIEW;
  if(o.deliveryAccepted===true){
    const state=shippingStatus(o.shippingStatus);
    return state?carrierDisplayKey(state):DISPLAY_SENT_UNKNOWN;
  }
  const internal=STATUSES.includes(o.status)?o.status:'created';
  return internal;
}

// Which vocabulary a display key belongs to: 'carrier' states come from the
// delivery company and must never be rendered as an internal status.
function displayKindOf(key) {
  if(key===DISPLAY_REVIEW)return 'dispatch';
  if(key===DISPLAY_SENT_UNKNOWN)return 'carrier';
  if(carrierStateOf(key))return 'carrier';
  if(DISPLAY_INTERNAL.includes(key))return 'internal';
  return 'unknown';
}

function isDisplayState(value) {
  return typeof value==='string'&&DISPLAY_STATES.includes(value);
}

// True when the carrier state shown is the LAST CONFIRMED one and the newest
// read failed: the state is real but not current, so the UI must say so instead
// of presenting it as a live carrier status. It never changes the classification.
function displayStateIsStale(order) {
  const o=order||{};
  if(o.deliveryAccepted!==true)return false;
  if(o.clickSyncUnverified===true)return true;
  return ['retrying','failed','manual_review'].includes(o.clickSyncState);
}

module.exports={
  DISPLAY_REVIEW,DISPLAY_SENT_UNKNOWN,DISPLAY_STATES,DISPLAY_CARRIER,DISPLAY_INTERNAL,
  CARRIER_PREFIX,carrierDisplayKey,carrierStateOf,
  displayStateOf,displayKindOf,isDisplayState,displayStateIsStale,
};
