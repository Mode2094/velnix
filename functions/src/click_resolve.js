'use strict';
/*
 * Evidence gate for a human "dispatch review" decision (resolveDispatchException)
 * on a Click order.
 *
 * The review dialog can declare an uncertain send as `not_created` (which
 * re-opens the order for a manual resend) or `shipment_exists`. A free-text note
 * alone is NOT evidence: for Click the only deterministic proof is a read-only
 * getorder answer for the exact merchant reference (`Client_Serial`):
 *
 *   HTTP 200 + a known Arabic label                 -> the shipment EXISTS;
 *   HTTP 400/404 + the bare not-found envelope      -> the shipment does NOT exist.
 *
 * Everything else (401/403, 5xx, timeout, an unmapped label) proves nothing and
 * must never authorise a resend, because re-sending could create a second
 * shipment for the same order.
 *
 * A brand-new shipment can take a moment to become readable at Click, so a
 * not-found read inside the settle window after the send attempt is not yet
 * conclusive.
 */

const CLICK_RESOLVE_SETTLE_MS = 90000;

const MESSAGES = Object.freeze({
  shipment_found:
    'Click يجد شحنة بهذا المرجع (كود التاجر)؛ لا يمكن اعتبار الشحنة غير منشأة. اختر «الشحنة موجودة» أو اربط مرجع الشحنة الصحيح من البوابة.',
  reference_mismatch:
    'Click لا يجد شحنة بهذا المرجع الموجود في الطلب، لذلك لا يمكن تأكيد وجودها عبره. اربط مرجع الشحنة الصحيح من البوابة قبل القرار.',
  inconclusive_read:
    'لم يصل رد مؤكد من Click يثبت نتيجة الشحنة (تعذّر الاتصال أو رفض الطلب). لم يُسجَّل أي قرار؛ أعد المحاولة بعد قليل.',
  settling:
    'محاولة الإرسال حديثة جدًا؛ يحتاج Click وقتًا قصيرًا قبل أن ينفي وجود الشحنة. أعد المحاولة بعد دقيقة تقريبًا.',
  invalid_outcome: 'نتيجة مراجعة غير صالحة.',
  evidence_not_found: 'أكّد Click عدم وجود شحنة بهذا المرجع بقراءة مباشرة.',
  evidence_exists: 'أكّد Click وجود الشحنة بقراءة مباشرة.',
});

/*
 * Pure decision. `read` is the result of verifyClickOrderRead:
 *   { ok: true, parsed }                -> a shipment was read
 *   { ok: false, kind: 'not_found' }    -> Click holds no shipment for this code
 *   { ok: false, kind: 'auth'|'transient'|'rejected'|'status'|'config' }
 * `attemptAtMs` is the last recorded send-attempt time (ms), or null when
 * unknown. Returns { allow, code, message, evidence?, parsed? }.
 */
function evaluateClickResolveDecision({ outcome, read, attemptAtMs, now = Date.now() }) {
  if (outcome !== 'not_created' && outcome !== 'shipment_exists') {
    return { allow: false, code: 'invalid_outcome', message: MESSAGES.invalid_outcome };
  }
  const found = !!(read && read.ok === true);
  const kind = read && typeof read.kind === 'string' ? read.kind : null;

  if (outcome === 'not_created') {
    if (found) return { allow: false, code: 'shipment_found', message: MESSAGES.shipment_found };
    if (kind !== 'not_found') return { allow: false, code: 'inconclusive_read', message: MESSAGES.inconclusive_read };
    if (Number.isFinite(attemptAtMs) && now - attemptAtMs < CLICK_RESOLVE_SETTLE_MS) {
      return { allow: false, code: 'settling', message: MESSAGES.settling };
    }
    return { allow: true, code: 'not_found_evidence', evidence: MESSAGES.evidence_not_found, message: null };
  }

  // shipment_exists
  if (!found) {
    const mismatch = kind === 'not_found';
    return {
      allow: false,
      code: mismatch ? 'reference_mismatch' : 'inconclusive_read',
      message: mismatch ? MESSAGES.reference_mismatch : MESSAGES.inconclusive_read,
    };
  }
  return {
    allow: true,
    code: 'read_confirmed',
    evidence: MESSAGES.evidence_exists,
    message: null,
    parsed: read.parsed || null,
  };
}

module.exports = { CLICK_RESOLVE_SETTLE_MS, CLICK_RESOLVE_MESSAGES: MESSAGES, evaluateClickResolveDecision };
