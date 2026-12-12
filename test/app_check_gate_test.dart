import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:velnix/core/app_check_gate.dart';

void main() {
  test('wait starts the registered activation exactly once', () async {
    var starts = 0;
    AppCheckGate.configure(() async {
      starts++;
    });
    await AppCheckGate.wait();
    await AppCheckGate.wait();
    expect(starts, 1, reason: 'activation must not be repeated per request');
  });

  test('wait is a no-op before any activation is configured', () async {
    AppCheckGate.configure(() async {});
    // Reconfiguring resets readiness for the next start.
    var starts = 0;
    AppCheckGate.configure(() async {
      starts++;
    });
    await AppCheckGate.wait();
    expect(starts, 1);
  });

  test('a failing activation surfaces to the caller', () async {
    AppCheckGate.configure(() async => throw StateError('no provider'));
    await expectLater(AppCheckGate.wait(), throwsA(isA<StateError>()));
  });

  test('a failed activation is not cached, so the next wait retries', () async {
    var starts = 0;
    AppCheckGate.configure(() async {
      starts++;
      if (starts == 1) throw StateError('transient reCAPTCHA failure');
    });
    await expectLater(AppCheckGate.wait(), throwsA(isA<StateError>()));
    // The sticky «تعذر تحميل الحساب» bug: a cached failure made every later
    // call — including «إعادة المحاولة» — re-await the same rejected future.
    await AppCheckGate.wait();
    expect(starts, 2, reason: 'the second wait must retry a fresh activation');
  });

  test('concurrent callers share one in-flight activation', () async {
    var starts = 0;
    final completer = Completer<void>();
    AppCheckGate.configure(() async {
      starts++;
      await completer.future;
    });
    final a = AppCheckGate.wait();
    final b = AppCheckGate.wait();
    completer.complete();
    await Future.wait([a, b]);
    expect(starts, 1, reason: 'never activate the SDK twice in parallel');
  });

  test('a successful activation is remembered', () async {
    var starts = 0;
    AppCheckGate.configure(() async {
      starts++;
    });
    await AppCheckGate.wait();
    await AppCheckGate.wait();
    await AppCheckGate.wait();
    expect(starts, 1);
  });
}
