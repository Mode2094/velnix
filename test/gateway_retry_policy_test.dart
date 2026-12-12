import 'package:flutter_test/flutter_test.dart';
import 'package:velnix/core/resilience.dart';
import 'package:velnix/live/gateway.dart';

void main() {
  group('gateway retry allow-list', () {
    test('read-only callables are retryable', () {
      for (final name in const [
        'joinSession',
        'me',
        'dashboardStats',
        'listOrders',
        'searchOrders',
        'getOrder',
      ]) {
        expect(
          VelnixGateway.retryableReads,
          contains(name),
          reason: '$name is a safe read and must survive a transient blip',
        );
      }
    });

    test('mutations and sends are never retryable', () {
      for (final name in const [
        'createOrder',
        'updateOrder',
        'changeOrderStatus',
        'correctOrderStatus',
        'confirmOrderDelivery',
        'sendOrderToDelivery',
        'reconcileClickShipment',
        'syncClickOrder',
        'resolveDispatchException',
        'recoverStuckDispatch',
        'reportCarrierDeletion',
        'bulkChangeStatus',
        'bulkDispatch',
        'saveMember',
        'deleteMember',
        'createEmployee',
        'resetEmployeePassword',
        'saveCompany',
        'archiveCompany',
        'restoreCompany',
        'savePage',
        'archivePage',
        'saveSettings',
        'createPrintBatch',
        'updatePrintBatch',
        'deletePrintBatch',
        'markNoticeRead',
        'decideJoinRequest',
        'registerDevice',
        'unregisterDevice',
      ]) {
        expect(
          VelnixGateway.retryableReads,
          isNot(contains(name)),
          reason: '$name is a write: a retry could duplicate a real operation',
        );
      }
    });
  });

  test('a write name is attempted exactly once by policy', () async {
    // Mirrors the `_callRaw` decision: anything outside the read allow-list gets
    // a single attempt, so a transient failure can never re-run a mutation.
    final attempts = VelnixGateway.retryableReads.contains('createOrder')
        ? 4
        : 1;
    var calls = 0;
    final retry = TransientRetry(maxAttempts: attempts, sleep: (_) async {});
    await expectLater(
      retry.run(
        () async {
          calls++;
          throw VelnixException('unavailable', code: 'unavailable');
        },
        isTransient: (e) =>
            e is VelnixException &&
            isTransientFailure(code: e.code, hasAuthUser: true),
      ),
      throwsA(isA<VelnixException>()),
    );
    expect(calls, 1);
  });

  test('a read name is retried by policy', () async {
    final attempts = VelnixGateway.retryableReads.contains('listOrders')
        ? 4
        : 1;
    final code = VelnixException('unavailable', code: 'unavailable');
    expect(attempts, 4);
    expect(isTransientFailure(code: code.code, hasAuthUser: true), isTrue);
  });
}
