import 'dart:async';

/// Bounded resilience helpers shared by the session bootstrap and the callable
/// gateway. Delays are injectable so the retry policy is unit-tested without
/// real waiting.

/// Transient transport / attestation codes that a short backoff can clear.
///
/// Business denials (`permission-denied`, `failed-precondition`,
/// `invalid-argument`, `already-exists`, `not-found`, `aborted`, …) are NEVER
/// listed here: they are decisions, not hiccups, and retrying them would only
/// waste time and could hide a real denial.
const Set<String> transientErrorCodes = {
  'unavailable',
  'deadline-exceeded',
  'internal',
  'cancelled',
  'resource-exhausted',
  'unknown',
  // Our own App Check activation failure: the SDK failed to install/activate
  // its provider, which a fresh attempt can fix without a page reload.
  'app-check',
};

/// True when a failure is a transient transport or App Check / device
/// attestation rejection that should be retried with backoff instead of being
/// surfaced as a hard error.
///
/// `unauthenticated` is deliberately transient ONLY while a Firebase user still
/// exists: the backend returns it both for a rejected App Check token (the app
/// is signed in) and for a genuinely dead session. With no user the session is
/// truly over and must not be retried.
bool isTransientFailure({required String? code, required bool hasAuthUser}) {
  if (code == null) return false;
  if (transientErrorCodes.contains(code)) return true;
  return code == 'unauthenticated' && hasAuthUser;
}

/// Exponential backoff (`base`, `2×base`, `4×base`, …) capped at [max].
/// Deterministic so it is testable. [attempt] is 0-based.
Duration exponentialBackoff(
  int attempt, {
  Duration base = const Duration(milliseconds: 400),
  Duration max = const Duration(seconds: 4),
}) {
  final shifted = base.inMilliseconds << attempt.clamp(0, 24);
  return Duration(
    milliseconds: shifted > max.inMilliseconds ? max.inMilliseconds : shifted,
  );
}

/// Reconnect delay in whole seconds for the session bootstrap: 2, 4, 8, 16, 30,
/// then 30 for every further attempt. [attempt] is 0-based.
int reconnectDelaySeconds(int attempt, {int base = 2, int cap = 30}) {
  if (attempt <= 0) return base;
  final shifted = base << attempt.clamp(0, 24);
  return shifted > cap ? cap : shifted;
}

/// Runs [action], retrying at most [maxAttempts] times with exponential backoff
/// while [isTransient] reports the failure can clear. Returns the first success;
/// rethrows immediately for a non-transient failure or once attempts are spent.
///
/// It never inspects or replays the action's side effects, so it is only ever
/// wired to read-only work at the call sites.
class TransientRetry {
  TransientRetry({
    this.maxAttempts = 4,
    this.base = const Duration(milliseconds: 400),
    this.max = const Duration(seconds: 4),
    Future<void> Function(Duration)? sleep,
  }) : _sleep = sleep ?? Future<void>.delayed;

  final int maxAttempts;
  final Duration base;
  final Duration max;
  final Future<void> Function(Duration) _sleep;

  Future<T> run<T>(
    Future<T> Function() action, {
    required bool Function(Object error) isTransient,
    FutureOr<void> Function(Object error)? beforeRetry,
  }) async {
    var attempt = 0;
    for (;;) {
      try {
        return await action();
      } catch (error) {
        final canRetry = attempt < maxAttempts - 1 && isTransient(error);
        if (!canRetry) rethrow;
        if (beforeRetry != null) await beforeRetry(error);
        await _sleep(exponentialBackoff(attempt, base: base, max: max));
        attempt++;
      }
    }
  }
}
