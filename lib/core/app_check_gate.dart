import 'dart:async';

/// Gates Firebase App Check activation so protected calls never race it, while
/// an activation failure stays recoverable.
///
/// App Check is configured lazily (the login screen must not pay for reCAPTCHA
/// up front). Two failure modes matter:
///  * the activation itself throws (a transient reCAPTCHA/network hiccup);
///  * activation succeeded but a later token fetch is rejected — handled by the
///    gateway's bounded retry with a forced token refresh.
///
/// A FAILED activation is NEVER cached. Caching it was the cause of the sticky
/// «تعذر تحميل الحساب» screen: once activation failed, every later call — and
/// every tap on «إعادة المحاولة» — re-awaited the same rejected future until the
/// page was reloaded. Now only a SUCCESSFUL activation is remembered; a failure
/// is dropped so the next [wait] starts a fresh attempt. Concurrent callers
/// still share one in-flight attempt, so the SDK is never activated twice in
/// parallel.
class AppCheckGate {
  AppCheckGate._();

  static Future<void> Function()? _start;
  static Future<void>? _ready;
  static bool _activated = false;

  /// Registers activation without starting it.
  static void configure(Future<void> Function() start) {
    _start = start;
    _ready = null;
    _activated = false;
  }

  static Future<void> wait() {
    if (_activated) return Future<void>.value();
    final inFlight = _ready;
    if (inFlight != null) return inFlight;
    final start = _start;
    if (start == null) return Future<void>.value();

    final attempt = _ready = start().then<void>((_) => _activated = true);
    // Drop the attempt once it settles so a FAILURE is never cached (a success
    // is remembered by [_activated]); the shared attempt must also never surface
    // as an unhandled async error, because the web warm-up is fire-and-forget.
    attempt
        .whenComplete(() {
          if (identical(_ready, attempt)) _ready = null;
        })
        .then<void>((_) {}, onError: (Object _, StackTrace _) {})
        .ignore();
    return attempt;
  }
}
