import 'dart:async';
import 'dart:convert';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../core/app_check_gate.dart';
import '../core/resilience.dart';

/// All privileged reads and writes go through authenticated callable functions.
/// Firestore client rules reject orders/companies/audit access by design.
class VelnixGateway {
  VelnixGateway._();
  VelnixGateway.forTesting(this.testCall);
  Future<Map<String, dynamic>> Function(String, Map<String, dynamic>)? testCall;
  static VelnixGateway instance = VelnixGateway._();

  /// Read-only callables that may be retried on a transient failure.
  ///
  /// Mutations are deliberately absent: a retry can never re-execute a write, a
  /// status change or a shipment send. Anything not listed here is attempted
  /// exactly once.
  static const Set<String> retryableReads = {
    'joinSession',
    'me',
    'dashboardStats',
    'listOrders',
    'searchOrders',
    'getOrder',
    'getOrdersByIds',
    'resolveBarcodes',
    'listCompanies',
    'listMembers',
    'listOrderCreators',
    'listAllowedPages',
    'getSettings',
    'listNotices',
    'listAudit',
    'listSyncEvents',
    'companyStats',
    'listBulkOperations',
    'getBulkOperation',
    'pageStats',
    'listPrintBatches',
    'getPrintBatch',
  };

  FirebaseFunctions get functions =>
      FirebaseFunctions.instanceFor(region: 'europe-west1');
  FirebaseAuth get auth => FirebaseAuth.instance;
  final Map<String, _GatewayCacheEntry> _cache = {};
  final Map<String, Future<dynamic>> _inflight = {};
  Duration cacheTtl = const Duration(seconds: 15);
  String get _scope =>
      testCall != null ? 'test' : (auth.currentUser?.uid ?? 'anon');
  Future<T> _cached<T>(String key, Future<T> Function() load, {Duration? ttl}) {
    if (testCall != null) return load();
    final full = '$_scope:$key';
    final hit = _cache[full];
    final now = DateTime.now();
    if (hit != null && now.difference(hit.createdAt) < (ttl ?? cacheTtl)) {
      return Future.value(hit.value as T);
    }
    final pending = _inflight[full];
    if (pending != null) return pending.then((value) => value as T);
    final future = load();
    _inflight[full] = future;
    return future
        .then((value) {
          _cache[full] = _GatewayCacheEntry(now, value);
          return value;
        })
        .whenComplete(() => _inflight.remove(full));
  }

  /// Drops cached directory/dashboard values after a mutation or permission
  /// change. Authentication and policy data are never cached.
  void invalidate(String key) {
    _cache.removeWhere((k, _) => k.contains(':$key'));
  }

  void clearCache() {
    _cache.clear();
    _inflight.clear();
  }

  Future<Map<String, dynamic>> call(
    String name, [
    Map<String, dynamic> data = const {},
  ]) async {
    if (testCall != null) return testCall!(name, data);
    const pageCacheable = {'listCompanies', 'listMembers', 'listOrderCreators'};
    final firstPage = (data['query'] ?? '') == '' && data['afterId'] == null;
    if (pageCacheable.contains(name) && firstPage) {
      return _cached(
        'page:$name:${data['pageSize'] ?? ''}',
        () => _callRaw(name, data),
        ttl: const Duration(seconds: 30),
      );
    }
    return _callRaw(name, data);
  }

  Future<Map<String, dynamic>> _callRaw(
    String name,
    Map<String, dynamic> data,
  ) async {
    // Reads get a few bounded attempts on a transient App Check / transport
    // hiccup; a write (or any name not on the read allow-list) is attempted
    // exactly once so a retry can never re-execute a mutation or a send.
    final retry = TransientRetry(
      maxAttempts: retryableReads.contains(name) ? 4 : 1,
    );
    return retry.run(
      () async {
        try {
          await AppCheckGate.wait();
        } catch (_) {
          // A failed activation is retryable: AppCheckGate no longer caches it,
          // so the next attempt starts a fresh activation.
          throw VelnixException(
            'تعذر تهيئة حماية App Check؛ أعد المحاولة',
            code: 'app-check',
          );
        }
        try {
          final result = await functions.httpsCallable(name).call(data);
          return Map<String, dynamic>.from(result.data as Map);
        } on FirebaseFunctionsException catch (e) {
          throw VelnixException(
            callableErrorMessage(e.code, e.message),
            code: e.code,
          );
        } on FirebaseAuthException catch (e) {
          throw VelnixException(authErrorMessage(e.code), code: e.code);
        }
      },
      isTransient: (Object error) =>
          error is VelnixException &&
          isTransientFailure(
            code: error.code,
            hasAuthUser: auth.currentUser != null,
          ),
      beforeRetry: (Object error) async {
        // A rejected App Check token or an expired ID token arrives as
        // `unauthenticated` while the user is still signed in: force one fresh
        // ID token so the next attempt carries a valid credential. The App Check
        // SDK refreshes its own token transparently.
        if (error is VelnixException && error.code == 'unauthenticated') {
          try {
            await auth.currentUser?.getIdToken(true);
          } catch (_) {
            // The retry below still runs; keep the original failure if it fails.
          }
        }
      },
    );
  }

  Future<Map<String, dynamic>> me() => call('me');
  Future<Map<String, dynamic>> orders({
    String? afterId,
    int pageSize = 30,
    String? status,
    String? shippingStatus,
    String bucket = 'all',
    String? companyId,
    Map<String, dynamic> filters = const {},
    String? deletion,
    String sort = 'desc',
    bool fresh = false,
  }) {
    final data = <String, dynamic>{
      ...filters,
      'sort': sort,
      'pageSize': pageSize,
      'bucket': bucket,
      'status': ?status,
      'shippingStatus': ?shippingStatus,
      'deletion': ?deletion,
      'afterId': ?afterId,
      'companyId': ?companyId,
    };
    if (afterId == null && !fresh) {
      return _cached(
        'orders:${jsonEncode(data)}',
        () => call('listOrders', data),
        ttl: const Duration(seconds: 10),
      );
    }
    return call('listOrders', data);
  }

  Future<Map<String, dynamic>> searchOrders(
    String query, {
    String? status,
    String? shippingStatus,
    String bucket = 'all',
    String? companyId,
    Map<String, dynamic> filters = const {},
    String? deletion,
    int pageSize = 30,
    String? cursor,
  }) {
    final data = <String, dynamic>{
      ...filters,
      'query': query,
      'bucket': bucket,
      'pageSize': pageSize,
      'status': ?status,
      'shippingStatus': ?shippingStatus,
      'deletion': ?deletion,
      'companyId': ?companyId,
      'cursor': ?cursor,
    };
    return call('searchOrders', data);
  }

  /// Resolves up to 20 scanned/pasted codes to orders in one server call.
  Future<List<Map<String, dynamic>>> resolveBarcodes(List<String> codes) async {
    final result = await call('resolveBarcodes', {'codes': codes});
    return (result['results'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  /// Fetches the authorized DTO for a set of order ids (used by bulk print and
  /// selection actions so orders from unloaded pages are included). Amounts are
  /// hidden server-side when the caller lacks the permission.
  Future<List<Map<String, dynamic>>> ordersByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final result = await call('getOrdersByIds', {'ids': ids});
    return (result['items'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  /// Reads a durable bulk dispatch record (recover results after a timeout).
  Future<Map<String, dynamic>> bulkOperation(String operationId) =>
      call('getBulkOperation', {'operationId': operationId});

  /// The caller's own bulk dispatch operations, newest first, so the app can
  /// recover operation ids and statuses after a restart.
  Future<List<Map<String, dynamic>>> bulkOperations() async {
    final result = await call('listBulkOperations', {'pageSize': 20});
    return (result['items'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<Map<String, dynamic>> bulkChangeStatus(
    List<String> ids,
    String status, {
    Map<String, dynamic>? confirmation,
  }) async {
    final result = await call('bulkChangeStatus', {
      'ids': ids,
      'status': status,
      'confirmation': ?confirmation,
    });
    _invalidateOrderData();
    return result;
  }

  /// Manual internal «تم التسليم» confirmation (accounting). Records who/when and
  /// the optional statement reference, note and financial difference (in
  /// thousandths, like `amountMinor`). It never touches the carrier shipment:
  /// shipping status, dispatchState and deliveryAccepted stay independent.
  Future<void> confirmOrderDelivery(
    String id, {
    String? statementRef,
    String? note,
    int? differenceMinor,
  }) async {
    await call('confirmOrderDelivery', {
      'id': id,
      'confirmation': {
        'statementRef': ?statementRef,
        'note': ?note,
        'differenceMinor': ?differenceMinor,
      },
    });
    _invalidateOrderData();
  }

  Future<Map<String, dynamic>> bulkAssignCompany(
    List<String> ids,
    String? companyId,
  ) async {
    final result = await call('bulkAssignCompany', {
      'ids': ids,
      'companyId': ?companyId,
    });
    _invalidateOrderData();
    return result;
  }

  Future<Map<String, dynamic>> bulkDispatch(
    List<String> ids, {
    String? operationId,
  }) async {
    final result = await call('bulkDispatch', {
      'ids': ids,
      'operationId': ?operationId,
    });
    _invalidateOrderData();
    return result;
  }

  // ---- Standalone print manager (durable, resumable print batches) ---------

  /// Creates (or, for a repeated action, returns the existing) durable print
  /// batch and returns its server record. The server verifies that every order
  /// is visible to the caller and drops the ones that are not (`skipped`).
  Future<Map<String, dynamic>> createPrintBatch({
    required List<String> orderIds,
    required String paper,
    required String template,
    required bool landscape,
    required int chunkSize,
    required String source,
    String? dedupeKey,
  }) => call('createPrintBatch', {
    'orderIds': orderIds,
    'paper': paper,
    'template': template,
    'landscape': landscape,
    'chunkSize': chunkSize,
    'source': source,
    'dedupeKey': ?dedupeKey,
  });

  Future<Map<String, dynamic>> getPrintBatch(String id) =>
      call('getPrintBatch', {'id': id});

  Future<Map<String, dynamic>> listPrintBatches({
    int limit = 20,
    String? cursor,
    bool includeFinished = true,
  }) => call('listPrintBatches', {
    'limit': limit,
    'cursor': ?cursor,
    'includeFinished': includeFinished,
  });

  /// One control channel for the batch: confirm progress, record an issued
  /// range, pause/resume, set the resume point, flag a reprint or finish.
  Future<Map<String, dynamic>> updatePrintBatch(
    String id, {
    required String op,
    int? confirmedCount,
    int? fromIndex,
    int? toIndex,
    int? startIndex,
    List<int>? indices,
  }) => call('updatePrintBatch', {
    'id': id,
    'op': op,
    'confirmedCount': ?confirmedCount,
    'fromIndex': ?fromIndex,
    'toIndex': ?toIndex,
    'startIndex': ?startIndex,
    'indices': ?indices,
  });

  Future<void> deletePrintBatch(String id) async {
    await call('deletePrintBatch', {'id': id});
  }

  Future<Map<String, dynamic>> dashboard([
    Map<String, dynamic> filters = const {},
    bool fresh = false,
  ]) {
    final keys =
        filters.entries
            .where((e) => e.value != null && e.value.toString().isNotEmpty)
            .toList()
          ..sort((a, b) => a.key.compareTo(b.key));
    if (fresh) return call('dashboardStats', filters);
    return _cached(
      'dashboard:${jsonEncode({for (final e in keys) e.key: e.value})}',
      () => call('dashboardStats', filters),
      ttl: const Duration(seconds: 60),
    );
  }

  Future<Map<String, dynamic>> order(
    String id, {
    String? eventsAfterId,
    int eventsPageSize = 8,
    bool fresh = false,
  }) {
    final data = <String, dynamic>{
      'id': id,
      'eventsPageSize': eventsPageSize,
      'eventsAfterId': ?eventsAfterId,
    };
    if (eventsAfterId == null && !fresh) {
      return _cached(
        'order:${jsonEncode(data)}',
        () => call('getOrder', data),
        ttl: const Duration(seconds: 15),
      );
    }
    return call('getOrder', data);
  }

  Future<Map<String, dynamic>> createOrder(Map<String, dynamic> order) async {
    final result = await call('createOrder', order);
    _invalidateOrderData();
    return result;
  }

  Future<void> updateOrder(String id, Map<String, dynamic> fields) async {
    await call('updateOrder', {'id': id, ...fields});
    _invalidateOrderData();
  }

  Future<void> updateStatus(String id, String status) async {
    await call('changeOrderStatus', {'id': id, 'status': status});
    _invalidateOrderData();
  }

  /// General-manager administrative correction for internal (non-carrier)
  /// orders. A reason is mandatory and is recorded in the order event + audit.
  Future<void> correctStatus(
    String id,
    String status, {
    required String reason,
    int? revision,
  }) async {
    await call('correctOrderStatus', {
      'id': id,
      'status': status,
      'reason': reason,
      'revision': ?revision,
    });
    _invalidateOrderData();
  }

  Future<void> assignCompany(String id, String? companyId) async {
    await call('assignCompany', {'id': id, 'companyId': companyId});
    _invalidateOrderData();
  }

  Future<void> dispatch(String id) async {
    try {
      // Bound the wait so the UI never spins forever. A timeout here is
      // ambiguous: the request may still reach the vendor, so the caller must
      // treat it like an uncertain outcome (do not auto-resend).
      await call('sendOrderToDelivery', {
        'id': id,
      }).timeout(const Duration(seconds: 75));
    } on TimeoutException {
      _invalidateOrderData();
      throw VelnixException(
        'استغرقت العملية وقتاً أطول من المتوقع. قد تكون الشحنة قيد الإنشاء؛ '
        'لا تُعد الإرسال. افتح الطلب لمتابعة النتيجة.',
        code: 'deadline-exceeded',
      );
    }
    _invalidateOrderData();
  }

  void _invalidateOrderData() {
    invalidate('dashboard');
    invalidate('companyStats');
    invalidate('orders');
    invalidate('search');
    invalidate('order');
  }

  Future<void> resolveDispatchException(
    String id, {
    required String outcome,
    required String reason,
    String? trackingNumber,
  }) async {
    await call('resolveDispatchException', {
      'id': id,
      'outcome': outcome,
      'reason': reason,
      'trackingNumber': ?trackingNumber,
    });
    _invalidateOrderData();
  }

  Future<void> reconcileClickShipment(
    String id, {
    required String clickOrderId,
    required String clickOrderRef,
    String? clickClientSerial,
    required String shippingStatus,
    required String reason,
  }) async {
    await call('reconcileClickShipment', {
      'id': id,
      'clickOrderId': clickOrderId,
      'clickOrderRef': clickOrderRef,
      'clickClientSerial': ?clickClientSerial,
      'shippingStatus': shippingStatus,
      'reason': reason,
    });
    _invalidateOrderData();
  }

  /// Carrier-deletion monitoring (web control view). Records a durable, audited
  /// flag on the order; it NEVER deletes the order, changes its status/amounts or
  /// `deliveryAccepted`, or resends anything. [action] is `confirm` (documented
  /// human confirmation of a carrier deletion), `review`/`flag` (a suspicion that
  /// needs verification) or `clear` (drop a previous flag).
  Future<void> reportCarrierDeletion(
    String id, {
    required String action,
    String? reason,
    String? note,
    String source = 'manual',
  }) async {
    await call('reportCarrierDeletion', {
      'id': id,
      'action': action,
      'source': source,
      'reason': ?reason,
      'note': ?note,
    });
    _invalidateOrderData();
  }

  Future<Map<String, dynamic>> syncClickOrder(String id) async {
    final result = await call('syncClickOrder', {'id': id});
    _invalidateOrderData();
    return result;
  }

  /// Recovers an interrupted dispatch (server verifies with a read-only getorder
  /// or converts it to a clear review). Never resends the shipment.
  Future<Map<String, dynamic>> recoverStuckDispatch(String id) async {
    final result = await call('recoverStuckDispatch', {'id': id});
    _invalidateOrderData();
    return result;
  }

  Future<Map<String, dynamic>> companyStats(String id) =>
      _cached('companyStats:$id', () => call('companyStats', {'id': id}));
  Future<List<Map<String, dynamic>>> companies() async =>
      directoryItems('listCompanies');
  Future<void> saveCompany(Map<String, dynamic> company) async {
    await call('saveCompany', company);
    invalidate('listCompanies');
    invalidate('companyStats');
  }

  Future<void> archiveCompany(String id) async {
    await call('archiveCompany', {'id': id});
    invalidate('listCompanies');
    invalidate('companyStats');
  }

  Future<void> restoreCompany(String id) async {
    await call('restoreCompany', {'id': id});
    invalidate('listCompanies');
    invalidate('companyStats');
  }

  Future<Map<String, dynamic>> testCompany(String id) async {
    final result = await call('testCompanyConnection', {'id': id});
    invalidate('listCompanies');
    return result;
  }

  // ---- Electronic pages (Facebook pages the client receives orders on) ----
  Future<List<Map<String, dynamic>>> pages() async =>
      directoryItems('listPages');

  /// Active pages the signed-in employee may create orders for. Not cached so a
  /// revoked page takes effect on the next open.
  Future<Map<String, dynamic>> allowedPages() => call('listAllowedPages', {});

  /// Organization settings (name, receipt footer, support phone, default
  /// delivery company). Cached briefly; the default company must be read fresh
  /// enough that a change reaches the order form.
  Future<Map<String, dynamic>> settings({bool fresh = false}) {
    if (fresh) return call('getSettings', {});
    return _cached(
      'settings',
      () => call('getSettings', {}),
      ttl: const Duration(seconds: 30),
    );
  }

  Future<Map<String, dynamic>> savePage(Map<String, dynamic> page) async {
    final result = await call('savePage', page);
    invalidate('listPages');
    invalidate('listAllowedPages');
    return result;
  }

  Future<void> archivePage(String id) async {
    await call('archivePage', {'id': id});
    invalidate('listPages');
    invalidate('listAllowedPages');
  }

  Future<void> restorePage(String id) async {
    await call('restorePage', {'id': id});
    invalidate('listPages');
    invalidate('listAllowedPages');
  }

  Future<Map<String, int>> pageStats(List<String> ids) async {
    final result = await call('pageStats', {'ids': ids});
    final raw = Map<String, dynamic>.from(
      (result['counts'] as Map?) ?? const {},
    );
    return raw.map((k, v) => MapEntry(k, (v as num?)?.toInt() ?? 0));
  }

  Future<List<Map<String, dynamic>>> members() async =>
      directoryItems('listMembers');
  Future<void> saveMember(Map<String, dynamic> member) async {
    await call('saveMember', member);
    invalidate('listMembers');
    invalidate('listOrderCreators');
    invalidate('dashboard');
  }

  Future<Map<String, dynamic>> createEmployee(
    Map<String, dynamic> member,
  ) async {
    final result = await call('createEmployee', member);
    invalidate('listMembers');
    invalidate('listOrderCreators');
    invalidate('dashboard');
    return result;
  }

  Future<void> resetEmployeePassword(String id, String password) async {
    await call('resetEmployeePassword', {'id': id, 'password': password});
  }

  Future<List<Map<String, dynamic>>> notices() async =>
      listResult(await call('listNotices'));

  /// One page of notices. `afterId` is the cursor from the previous page; the
  /// server validates that it belongs to the caller.
  Future<({List<Map<String, dynamic>> items, bool more, String? afterId})>
  noticePage({String? afterId, int pageSize = 50}) async {
    final page = await call('listNotices', {
      'pageSize': pageSize,
      'afterId': ?afterId,
    });
    return (
      items: listResult(page),
      more: page['more'] == true,
      afterId: page['afterId'] as String?,
    );
  }

  Future<void> markNoticeRead(String id) async {
    await call('markNoticeRead', {'id': id});
  }

  Future<({List<Map<String, dynamic>> items, bool limited})>
  syncEventsPage() async {
    final page = await call('listSyncEvents');
    return (items: listResult(page), limited: page['limited'] == true);
  }

  Future<List<Map<String, dynamic>>> audit() async =>
      listResult(await call('listAudit'));

  /// One page of the audit log. `afterId` is the cursor from the previous page.
  Future<({List<Map<String, dynamic>> items, bool more, String? afterId})>
  auditPage({String? afterId, int pageSize = 50}) async {
    final page = await call('listAudit', {
      'pageSize': pageSize,
      'afterId': ?afterId,
    });
    return (
      items: listResult(page),
      more: page['more'] == true,
      afterId: page['afterId'] as String?,
    );
  }

  Future<List<Map<String, dynamic>>> directoryItems(String endpoint) async {
    const cacheable = {'listCompanies', 'listMembers', 'listOrderCreators'};
    if (!cacheable.contains(endpoint)) return _loadDirectory(endpoint);
    return _cached(
      'dir:$endpoint',
      () => _loadDirectory(endpoint),
      ttl: const Duration(seconds: 120),
    );
  }

  Future<List<Map<String, dynamic>>> _loadDirectory(String endpoint) async {
    final items = <Map<String, dynamic>>[];
    final seen = <String>{};
    String? cursor;
    do {
      final page = await call(endpoint, {'pageSize': 100, 'afterId': ?cursor});
      items.addAll(listResult(page));
      if (page['more'] != true) return items;
      final next = page['afterId'] as String?;
      if (next == null || !seen.add(next)) {
        throw VelnixException('تعذر متابعة القائمة؛ حدّثها');
      }
      cursor = next;
    } while (true);
  }

  List<Map<String, dynamic>> listResult(Map<String, dynamic> result) =>
      (result['items'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
}

class VelnixException implements Exception {
  VelnixException(this.message, {this.code});
  final String message;
  final String? code;
  @override
  String toString() => message;
}

/// Transport failures can surface as SDK `internal [0]`, not `unavailable`.
/// Keep raw transport diagnostics out of UI while retaining business denials.
class _GatewayCacheEntry {
  const _GatewayCacheEntry(this.createdAt, this.value);
  final DateTime createdAt;
  final Object? value;
}

/// True when a server message is a safe, human-readable business message (the
/// backend's own Arabic guidance) rather than a raw SDK/transport diagnostic.
/// Only such messages may be surfaced to the user.
bool _safeServerMessage(String? message) {
  final m = message?.trim() ?? '';
  if (m.isEmpty) return false;
  // Require Arabic script and reject anything that looks like a raw SDK string
  // (latin identifiers, stack frames, bracketed codes). The product's own
  // Arabic guidance legitimately names the carrier "Click", so that single
  // approved brand token is removed before the latin-diagnostic check.
  if (!RegExp(r'[\u0600-\u06FF]').hasMatch(m)) return false;
  if (RegExp(r'[A-Za-z]{3,}').hasMatch(m.replaceAll('Click', ''))) return false;
  return true;
}

String callableErrorMessage(
  String code,
  String? serverMessage,
) => switch (code) {
  // For an uncertain delivery outcome the backend sends specific Arabic
  // guidance (shipment may exist; do not resend). Surface it so the UI never
  // hides that a shipment may have been created — but never leak raw SDK text.
  'unavailable' =>
    _safeServerMessage(serverMessage)
        ? serverMessage!.trim()
        : 'تعذر الاتصال. تحقق من الشبكة ثم أعد المحاولة',
  'internal' =>
    _safeServerMessage(serverMessage)
        ? serverMessage!.trim()
        : 'تعذر إتمام العملية. تحقق من الاتصال ثم أعد المحاولة، أو راجع المسؤول إذا استمرت المشكلة',
  'aborted' => 'تغيرت بيانات الطلب؛ أعد تحميله قبل الحفظ',
  // 'unauthenticated' is Firebase's wrapper for BOTH a genuinely expired
  // session AND a rejected App Check / device-attestation token (the app is
  // signed in but the platform refused the request). Never surface the raw
  // SDK text "Unauthenticated": give clear, actionable Arabic instead.
  'unauthenticated' =>
    _safeServerMessage(serverMessage)
        ? serverMessage!.trim()
        : 'تعذر التحقق من أمان الجهاز أو انتهت الجلسة. تأكد من الاتصال بالإنترنت ثم أعد المحاولة.',
  _ => serverMessage ?? 'حدث خطأ أثناء الاتصال بالخادم',
};

String authErrorMessage(String code) => switch (code) {
  'invalid-credential' ||
  'wrong-password' ||
  'user-not-found' => 'البريد الإلكتروني أو كلمة المرور غير صحيحة',
  'invalid-email' => 'أدخل بريداً إلكترونياً صالحاً',
  'user-disabled' => 'الحساب موقوف؛ راجع مسؤول المؤسسة',
  'network-request-failed' => 'تعذر الاتصال؛ تحقق من الشبكة ثم أعد المحاولة',
  'too-many-requests' => 'محاولات كثيرة؛ انتظر قليلاً ثم أعد المحاولة',
  _ => 'تعذر التحقق من الحساب؛ أعد المحاولة أو راجع مسؤول المؤسسة',
};

class SessionPolicy {
  SessionPolicy(this.data);
  final Map<String, dynamic> data;
  String get id => data['id']?.toString() ?? '';
  String get name => data['name']?.toString() ?? '';
  String get role => data['role']?.toString() ?? '';
  bool get active => data['active'] == true;
  bool can(String perm) =>
      active &&
      (role == 'generalManager' ||
          (data['permissions'] as List? ?? []).contains(perm));

  /// Server mirror of `canAdministerMember`: a delegated manager may grant or
  /// administer only strictly-lower operational roles under the same team and
  /// operational conditions. Peers/higher roles need the general manager.
  static const roleRank = {
    'generalManager': 50,
    'manager': 40,
    'sales': 30,
    'warehouse': 20,
    'dataEntry': 10,
  };
  bool canGrantRole(String target) {
    if (role == 'generalManager') return true;
    if (!can('manageEmployees')) return false;
    if (!['warehouse', 'sales', 'dataEntry'].contains(target)) return false;
    if ((roleRank[target] ?? 0) >= (roleRank[role] ?? 0)) return false;
    if ((target == 'warehouse' || target == 'sales') &&
        role != 'warehouse' &&
        !can('viewAllOrders')) {
      return false;
    }
    if (target == 'warehouse' &&
        role != 'warehouse' &&
        !can('updateOrderStatus')) {
      return false;
    }
    return true;
  }

  bool get canChangeStatus =>
      active &&
      (role == 'generalManager' ||
          role == 'warehouse' ||
          can('updateOrderStatus'));
  bool get viewAmounts => can('viewAmounts');
  String get roleLabel =>
      {
        'generalManager': 'مدير عام',
        'manager': 'مدير',
        'warehouse': 'موظف مستودع',
        'sales': 'مبيعات',
        'dataEntry': 'مدخل بيانات',
      }[role] ??
      'مستخدم';
}
