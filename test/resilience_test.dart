import 'package:flutter_test/flutter_test.dart';
import 'package:velnix/core/resilience.dart';

void main() {
  group('isTransientFailure', () {
    test('transport and App Check codes are transient', () {
      for (final code in [
        'unavailable',
        'deadline-exceeded',
        'internal',
        'cancelled',
        'resource-exhausted',
        'unknown',
        'app-check',
      ]) {
        expect(
          isTransientFailure(code: code, hasAuthUser: true),
          isTrue,
          reason: '$code must be retried',
        );
      }
    });

    test('business denials are never transient', () {
      for (final code in [
        'permission-denied',
        'failed-precondition',
        'invalid-argument',
        'already-exists',
        'not-found',
        'aborted',
        'unimplemented',
        'out-of-range',
        'data-loss',
      ]) {
        expect(
          isTransientFailure(code: code, hasAuthUser: true),
          isFalse,
          reason: '$code is a decision, not a hiccup',
        );
      }
    });

    test('unauthenticated is transient only while a user still exists', () {
      expect(
        isTransientFailure(code: 'unauthenticated', hasAuthUser: true),
        isTrue,
      );
      expect(
        isTransientFailure(code: 'unauthenticated', hasAuthUser: false),
        isFalse,
        reason: 'a dead session must not be retried',
      );
    });

    test('a missing code is not transient', () {
      expect(isTransientFailure(code: null, hasAuthUser: true), isFalse);
    });
  });

  group('exponentialBackoff', () {
    test('doubles each attempt and caps at max', () {
      const base = Duration(milliseconds: 400);
      const max = Duration(seconds: 4);
      expect(
        exponentialBackoff(0, base: base, max: max),
        const Duration(milliseconds: 400),
      );
      expect(
        exponentialBackoff(1, base: base, max: max),
        const Duration(milliseconds: 800),
      );
      expect(
        exponentialBackoff(2, base: base, max: max),
        const Duration(milliseconds: 1600),
      );
      expect(
        exponentialBackoff(5, base: base, max: max),
        const Duration(seconds: 4),
      );
      expect(
        exponentialBackoff(99, base: base, max: max),
        const Duration(seconds: 4),
        reason: 'overflow-safe: never a negative or huge delay',
      );
    });
  });

  group('reconnectDelaySeconds', () {
    test('grows 2,4,8,16 then caps at 30', () {
      expect(reconnectDelaySeconds(0), 2);
      expect(reconnectDelaySeconds(1), 4);
      expect(reconnectDelaySeconds(2), 8);
      expect(reconnectDelaySeconds(3), 16);
      expect(reconnectDelaySeconds(4), 30);
      expect(reconnectDelaySeconds(50), 30);
    });
  });

  group('TransientRetry', () {
    test('returns the first success without retrying', () async {
      var calls = 0;
      final retry = TransientRetry(maxAttempts: 4, sleep: (_) async {});
      final value = await retry.run(() async {
        calls++;
        return 'ok';
      }, isTransient: (_) => true);
      expect(value, 'ok');
      expect(calls, 1);
    });

    test('retries a transient failure and succeeds', () async {
      var calls = 0;
      final slept = <Duration>[];
      final retry = TransientRetry(
        maxAttempts: 4,
        sleep: (d) async => slept.add(d),
      );
      final value = await retry.run(() async {
        calls++;
        if (calls < 3) throw StateError('hiccup');
        return 'recovered';
      }, isTransient: (_) => true);
      expect(value, 'recovered');
      expect(calls, 3);
      expect(slept, const [
        Duration(milliseconds: 400),
        Duration(milliseconds: 800),
      ]);
    });

    test('stops at maxAttempts and rethrows the last failure', () async {
      var calls = 0;
      final retry = TransientRetry(maxAttempts: 3, sleep: (_) async {});
      await expectLater(
        retry.run(() async {
          calls++;
          throw StateError('still down');
        }, isTransient: (_) => true),
        throwsA(isA<StateError>()),
      );
      expect(calls, 3, reason: 'bounded: exactly maxAttempts');
    });

    test('a non-transient failure is surfaced immediately', () async {
      var calls = 0;
      final retry = TransientRetry(maxAttempts: 4, sleep: (_) async {});
      await expectLater(
        retry.run(() async {
          calls++;
          throw StateError('denied');
        }, isTransient: (_) => false),
        throwsA(isA<StateError>()),
      );
      expect(calls, 1, reason: 'a denial is never retried');
    });

    test(
      'maxAttempts of one never re-runs the action (write safety)',
      () async {
        var calls = 0;
        final retry = TransientRetry(maxAttempts: 1, sleep: (_) async {});
        await expectLater(
          retry.run(() async {
            calls++;
            throw StateError('transport blip');
          }, isTransient: (_) => true),
          throwsA(isA<StateError>()),
        );
        expect(calls, 1, reason: 'a mutation is attempted exactly once');
      },
    );
  });
}
