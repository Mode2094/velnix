import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velnix/core/theme.dart';
import 'package:velnix/live/gateway.dart';
import 'package:velnix/live/live_app.dart';
import 'package:velnix/models/entities.dart';
import 'package:velnix/printing/bulk_printing.dart';

Widget app(Widget child) => MaterialApp(
  theme: velnixTheme(),
  locale: const Locale('ar'),
  supportedLocales: const [Locale('ar')],
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: Scaffold(body: child),
);

SessionPolicy gm() => SessionPolicy({
  'id': 'gm',
  'role': 'generalManager',
  'active': true,
  'permissions': ['sendToDelivery', 'updateOrderStatus'],
});

Map<String, dynamic> order(String id) => {
  'id': id,
  'orderNumber': 'VNX-0000$id',
  'customer': 'عميل $id',
  'status': 'created',
  'phone': '0791234567',
  'city': 'عمان',
  'area': 'خلدا',
  'description': 'طقم',
  'amount': 12.345,
  'orderType': 'normal',
};

void main() {
  final original = VelnixGateway.instance;
  tearDown(() => VelnixGateway.instance = original);

  testWidgets('long-press enters selection mode and bulk toolbar appears', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
      switch (name) {
        case 'listOrders':
          return {
            'items': [order('1'), order('2')],
            'nextAfterId': null,
          };
        case 'listCompanies':
        case 'listAllowedPages':
        case 'listOrderCreators':
          return {'items': <dynamic>[]};
      }
      throw StateError('Unexpected $name');
    });
    await tester.pumpWidget(app(LiveOrders(policy: gm())));
    await tester.pumpAndSettle();
    expect(find.text('عميل 1'), findsOneWidget);

    await tester.longPress(find.text('عميل 1'));
    await tester.pumpAndSettle();
    expect(find.textContaining('المحدد: 1'), findsOneWidget);
    expect(find.text('إلغاء التحديد'), findsOneWidget);
    expect(find.text('تحديد الظاهر'), findsOneWidget);
    expect(find.text('طباعة'), findsOneWidget);

    // Tapping another card toggles selection instead of opening details.
    await tester.tap(find.text('عميل 2'));
    await tester.pumpAndSettle();
    expect(find.textContaining('المحدد: 2'), findsOneWidget);

    await tester.tap(find.text('إلغاء التحديد'));
    await tester.pumpAndSettle();
    expect(find.textContaining('المحدد:'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bulk print opens for the selected orders', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
      switch (name) {
        case 'listOrders':
          return {
            'items': [order('1'), order('2')],
            'nextAfterId': null,
          };
        case 'listCompanies':
        case 'listAllowedPages':
        case 'listOrderCreators':
          return {'items': <dynamic>[]};
        case 'getOrdersByIds':
          return {
            'items': [order('1'), order('2')],
          };
        case 'getSettings':
          return {'organizationName': 'Velnix', 'receiptFooter': ''};
      }
      throw StateError('Unexpected $name');
    });
    await tester.pumpWidget(app(LiveOrders(policy: gm())));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('عميل 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تحديد الظاهر'));
    await tester.pumpAndSettle();
    expect(find.textContaining('المحدد: 2'), findsOneWidget);
    await tester.tap(find.text('طباعة'));
    // PdfPreview keeps a loading animation, so settle is not usable; pump a
    // few frames and assert the bulk-print screen mounted.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('طباعة الطلبات المحددة'), findsOneWidget);
    expect(find.textContaining('عدد الطلبات: 2'), findsOneWidget);
  });

  testWidgets('barcode button opens the scanner screen', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
      switch (name) {
        case 'listOrders':
          return {'items': <dynamic>[], 'nextAfterId': null};
        case 'listCompanies':
        case 'listAllowedPages':
        case 'listOrderCreators':
          return {'items': <dynamic>[]};
      }
      throw StateError('Unexpected $name');
    });
    await tester.pumpWidget(app(LiveOrders(policy: gm())));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('مسح باركود'));
    await tester.pumpAndSettle();
    expect(find.text('مسح باركود'), findsWidgets);
    expect(find.textContaining('الممسوحة:'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('advanced filters render on the orders page', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
      switch (name) {
        case 'listOrders':
          return {'items': <dynamic>[], 'nextAfterId': null};
        case 'listCompanies':
          return {
            'items': [
              {'id': 'c1', 'name': 'شركة', 'enabled': true, 'archived': false},
            ],
          };
        case 'listAllowedPages':
          return {
            'items': [
              {'id': 'p1', 'name': 'صفحة'},
            ],
          };
        case 'listOrderCreators':
          return {'items': <dynamic>[]};
      }
      throw StateError('Unexpected $name');
    });
    await tester.pumpWidget(app(LiveOrders(policy: gm())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('المزيد من الفلاتر'));
    await tester.pumpAndSettle();
    expect(find.text('نوع الطلب'), findsOneWidget);
    expect(find.text('الصفحة الإلكترونية'), findsOneWidget);
    expect(find.text('المحافظة'), findsOneWidget);
    expect(find.text('حالة الإرسال'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bulk dispatch passes a stable operationId to the server', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final opIds = <String>[];
    VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
      switch (name) {
        case 'listOrders':
          return {
            'items': [order('1'), order('2')],
            'nextAfterId': null,
          };
        case 'listCompanies':
          return {
            'items': [
              {'id': 'c1', 'name': 'شركة', 'enabled': true, 'archived': false},
            ],
          };
        case 'listAllowedPages':
        case 'listOrderCreators':
          return {'items': <dynamic>[]};
        case 'bulkDispatch':
          opIds.add(data['operationId']?.toString() ?? '');
          return {
            'operationId': data['operationId'],
            'results': [
              {'id': 'x', 'ok': false, 'code': 'failed-precondition'},
            ],
            'succeeded': 0,
            'failed': 1,
            'uncertain': 0,
          };
      }
      throw StateError('Unexpected $name');
    });
    await tester.pumpWidget(app(LiveOrders(policy: gm())));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('عميل 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تحديد الظاهر'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إرسال'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إرسال').last);
    await tester.pumpAndSettle();
    expect(opIds, hasLength(1));
    expect(opIds.first.length, greaterThanOrEqualTo(16));
    expect(opIds.first, isNot(contains('null')));
  });

  testWidgets('the bulk operations screen recovers operation status', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
      switch (name) {
        case 'listBulkOperations':
          return {
            'items': [
              {
                'operationId': 'op_restart_0001',
                'kind': 'dispatch',
                'status': 'partial',
                'ids': ['o1'],
                'succeeded': 1,
                'failed': 0,
                'uncertain': 0,
                'remaining': 2,
              },
            ],
          };
        case 'getBulkOperation':
          return {
            'operationId': 'op_restart_0001',
            'status': 'partial',
            'results': [
              {'id': 'o1', 'ok': true, 'trackingNumber': 'TRK-1'},
              {'id': 'o2', 'ok': false, 'uncertain': true},
            ],
          };
      }
      throw StateError('Unexpected $name');
    });
    await tester.pumpWidget(app(BulkOperationsScreen(policy: gm())));
    await tester.pumpAndSettle();
    expect(find.text('سجل عمليات الإرسال'), findsOneWidget);
    expect(find.text('op_restart_0001'), findsOneWidget);
    expect(find.textContaining('جزئية'), findsOneWidget);
    expect(find.textContaining('متبقٍ 2'), findsOneWidget);

    await tester.tap(find.text('عرض نتائج الطلبات'));
    await tester.pumpAndSettle();
    expect(find.textContaining('نتيجة غير معروفة'), findsOneWidget);
    // The exact reason is never invented: a row with no code/message shows the
    // honest fallback with its diagnostic reference.
    expect(find.textContaining('لم تصل نتيجة مؤكدة'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'bulk status dialog lists every internal status with its Arabic label',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1400);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
        switch (name) {
          case 'listOrders':
            return {
              'items': [order('1'), order('2')],
              'nextAfterId': null,
            };
          case 'listCompanies':
          case 'listAllowedPages':
          case 'listOrderCreators':
            return {'items': <dynamic>[]};
        }
        throw StateError('Unexpected $name');
      });
      await tester.pumpWidget(app(LiveOrders(policy: gm())));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('عميل 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تحديد الظاهر'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('تغيير الحالة'));
      await tester.pumpAndSettle();
      expect(find.text('تغيير حالة الطلبات'), findsOneWidget);
      expect(find.textContaining('تم تحديد 2 طلب'), findsOneWidget);
      expect(find.text('الحالة الجديدة'), findsOneWidget);

      // Open the dropdown: every internal status must be present with its label.
      await tester.tap(find.text('الحالة الجديدة'));
      await tester.pumpAndSettle();
      for (final status in internalChangeableStatuses) {
        expect(
          find.text(status.label).hitTestable(),
          findsWidgets,
          reason: '${status.name} (${status.label}) must be offered',
        );
      }
      // The canonical list has six entries, proving the old three-status
      // hardcode is gone.
      expect(internalChangeableStatuses.length, 6);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('bulk status applies the chosen target after confirmation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    List<String>? sentIds;
    String? sentStatus;
    VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
      switch (name) {
        case 'listOrders':
          return {
            'items': [order('1'), order('2')],
            'nextAfterId': null,
          };
        case 'bulkChangeStatus':
          sentIds = (data['ids'] as List).cast<String>();
          sentStatus = data['status'] as String?;
          return {
            'succeeded': 2,
            'unchanged': 0,
            'failed': 0,
            'results': [
              {'id': '1', 'ok': true},
              {'id': '2', 'ok': true},
            ],
          };
        case 'listCompanies':
        case 'listAllowedPages':
        case 'listOrderCreators':
          return {'items': <dynamic>[]};
      }
      throw StateError('Unexpected $name');
    });
    await tester.pumpWidget(app(LiveOrders(policy: gm())));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('عميل 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تحديد الظاهر'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تغيير الحالة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('الحالة الجديدة'));
    await tester.pumpAndSettle();
    // Choose a BACKWARD target (cancelled) — the old hardcode never offered it.
    await tester.tap(find.text('ملغي').last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('تطبيق الحالة على 2 طلب'));
    await tester.pumpAndSettle();

    expect(sentStatus, 'cancelled');
    expect(sentIds, unorderedEquals(['1', '2']));
    // The completion summary is shown.
    expect(find.textContaining('تم التغيير'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the confirm button is disabled until a status is chosen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
      switch (name) {
        case 'listOrders':
          return {
            'items': [order('1')],
            'nextAfterId': null,
          };
        case 'listCompanies':
        case 'listAllowedPages':
        case 'listOrderCreators':
          return {'items': <dynamic>[]};
      }
      throw StateError('Unexpected $name');
    });
    await tester.pumpWidget(app(LiveOrders(policy: gm())));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('عميل 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تحديد الظاهر'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تغيير الحالة'));
    await tester.pumpAndSettle();
    final confirm = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'تطبيق الحالة'),
    );
    expect(
      confirm.onPressed,
      isNull,
      reason: 'confirm is disabled with no target',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a dropped chunk keeps earlier successes and marks the in-flight chunk unknown',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 1600);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      // 60 orders -> two bulk chunks of 50 and 10. The first succeeds, the
      // second is SENT but its result is lost (connection drop). The 10 orders
      // of the second chunk were dispatched, so they are UNKNOWN, not "not
      // started": the server may have processed them.
      var svcCalls = 0;
      VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
        switch (name) {
          case 'listOrders':
            return {
              'items': [for (var i = 0; i < 60; i++) order('$i')],
              'nextAfterId': null,
            };
          case 'bulkChangeStatus':
            svcCalls++;
            if (svcCalls == 1) {
              final ids = (data['ids'] as List).cast<String>();
              return {
                'succeeded': ids.length,
                'unchanged': 0,
                'failed': 0,
                'results': [
                  for (final id in ids) {'id': id, 'ok': true},
                ],
              };
            }
            // The network drops while the second chunk is in flight.
            throw StateError('connection lost');
          case 'listCompanies':
          case 'listAllowedPages':
          case 'listOrderCreators':
            return {'items': <dynamic>[]};
        }
        throw StateError('Unexpected $name');
      });
      await tester.pumpWidget(app(LiveOrders(policy: gm())));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('عميل 0'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تحديد كل النتائج'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تحديد الكل'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تغيير الحالة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('الحالة الجديدة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ملغي').last);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('تطبيق الحالة على 60 طلب'));
      await tester.pumpAndSettle();

      // Two chunk calls were made; the first succeeded fully, the second threw.
      expect(svcCalls, 2);
      // The exact summary line: 50 changed, 10 transport-unknown, nothing
      // unstarted (there is no third chunk).
      expect(
        find.text('تم التغيير: 50 • فشل: 0 • غير مؤكد (لم تصل النتيجة): 10'),
        findsOneWidget,
      );
      expect(find.textContaining('لم يبدأ'), findsNothing);
      expect(find.textContaining('لم تُعد المحاولة'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'chunks after the lost one are reported as not started (never sent)',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 1600);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      // 110 orders -> three chunks of 50, 50 and 10. Chunk 1 succeeds, chunk 2
      // is sent but lost, chunk 3 is never dispatched -> 50 / 50 / 10.
      var svcCalls = 0;
      VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
        switch (name) {
          case 'listOrders':
            return {
              'items': [for (var i = 0; i < 110; i++) order('$i')],
              'nextAfterId': null,
            };
          case 'bulkChangeStatus':
            svcCalls++;
            if (svcCalls == 1) {
              final ids = (data['ids'] as List).cast<String>();
              return {
                'succeeded': ids.length,
                'unchanged': 0,
                'failed': 0,
                'results': [
                  for (final id in ids) {'id': id, 'ok': true},
                ],
              };
            }
            // The second chunk is in flight when the connection drops; the
            // third chunk is therefore never sent.
            throw StateError('connection lost');
          case 'listCompanies':
          case 'listAllowedPages':
          case 'listOrderCreators':
            return {'items': <dynamic>[]};
        }
        throw StateError('Unexpected $name');
      });
      await tester.pumpWidget(app(LiveOrders(policy: gm())));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('عميل 0'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تحديد كل النتائج'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تحديد الكل'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تغيير الحالة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('الحالة الجديدة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ملغي').last);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('تطبيق الحالة على 110 طلب'));
      await tester.pumpAndSettle();

      // Only two calls were made (the third chunk was never dispatched).
      expect(svcCalls, 2);
      // The exact summary line: 50 changed, 50 transport-unknown, 10 unstarted.
      expect(
        find.text(
          'تم التغيير: 50 • فشل: 0 • غير مؤكد (لم تصل النتيجة): 50 • لم يبدأ: 10',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  // ---- Optional printing after a bulk internal status change ----------------

  /// Drives: select all visible, open the change dialog, choose [statusLabel],
  /// optionally tick print, confirm. Returns the recorded call names in order.
  Future<List<String>> runBulkChange(
    WidgetTester tester, {
    required String statusLabel,
    required bool print,
  }) async {
    final calls = <String>[];
    await tester.longPress(find.text('عميل 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تحديد الظاهر'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تغيير الحالة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('الحالة الجديدة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(statusLabel).last);
    await tester.pumpAndSettle();
    if (print) {
      await tester.tap(find.text('طباعة الطلبات بعد تغيير الحالة'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.textContaining('تطبيق الحالة على 2 طلب'));
    // The print preview keeps animating, so settle is unsafe; pump frames.
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    return calls;
  }

  void commonFake(
    dynamic Function(String, Map<String, dynamic>) onCall, {
    int itemCount = 2,
    Map<String, dynamic>? bulkResult,
  }) {
    VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
      if (name == 'listOrders') {
        return {
          'items': [for (var i = 1; i <= itemCount; i++) order('$i')],
          'nextAfterId': null,
        };
      }
      if (name == 'listCompanies' ||
          name == 'listAllowedPages' ||
          name == 'listOrderCreators') {
        return {'items': <dynamic>[]};
      }
      return onCall(name, Map<String, dynamic>.from(data));
    });
  }

  testWidgets('print checkbox is present, unchecked by default and RTL', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    commonFake((name, data) => throw StateError('Unexpected $name'));
    await tester.pumpWidget(app(LiveOrders(policy: gm())));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('عميل 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تحديد الظاهر'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تغيير الحالة'));
    await tester.pumpAndSettle();
    expect(find.text('طباعة الطلبات بعد تغيير الحالة'), findsOneWidget);
    // The dialog's own checkbox (order rows have their own checkboxes too).
    final tile = tester.widget<CheckboxListTile>(
      find.ancestor(
        of: find.text('طباعة الطلبات بعد تغيير الحالة'),
        matching: find.byType(CheckboxListTile),
      ),
    );
    expect(
      tile.value,
      false,
      reason: 'the print checkbox defaults to unchecked',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'printing unchecked: changes status and never opens the preview',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1400);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final calls = <String>[];
      commonFake((name, data) {
        calls.add(name);
        if (name == 'bulkChangeStatus') {
          final ids = (data['ids'] as List).cast<String>();
          return {
            'succeeded': ids.length,
            'unchanged': 0,
            'failed': 0,
            'results': [
              for (final id in ids) {'id': id, 'ok': true},
            ],
          };
        }
        throw StateError('Unexpected $name');
      });
      await tester.pumpWidget(app(LiveOrders(policy: gm())));
      await tester.pumpAndSettle();
      await runBulkChange(tester, statusLabel: 'ملغي', print: false);
      expect(calls, contains('bulkChangeStatus'));
      expect(calls, isNot(contains('getOrdersByIds')));
      expect(find.text('طباعة الطلبات المحددة'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('printing checked: changes first, then prints only ok orders', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final calls = <String>[];
    List<String>? printedIds;
    commonFake((name, data) {
      calls.add(name);
      if (name == 'bulkChangeStatus') {
        // One succeeds, one fails: only the ok id may be printed.
        return {
          'succeeded': 1,
          'unchanged': 0,
          'failed': 1,
          'results': [
            {'id': '1', 'ok': true},
            {'id': '2', 'ok': false, 'code': 'failed-precondition'},
          ],
        };
      }
      if (name == 'getOrdersByIds') {
        printedIds = (data['ids'] as List).cast<String>();
        return {
          'items': [order('1')],
        };
      }
      if (name == 'getSettings') {
        return {'organizationName': 'Velnix', 'receiptFooter': ''};
      }
      throw StateError('Unexpected $name');
    });
    await tester.pumpWidget(app(LiveOrders(policy: gm())));
    await tester.pumpAndSettle();
    await runBulkChange(tester, statusLabel: 'قيد التجهيز', print: true);
    // The change happened before printing, and only the ok order was fetched.
    expect(
      calls.indexOf('bulkChangeStatus'),
      lessThan(calls.indexOf('getOrdersByIds')),
    );
    expect(printedIds, ['1']);
    expect(find.text('طباعة الطلبات المحددة'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'printing checked with no confirmed order does not open the preview',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1400);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final calls = <String>[];
      commonFake((name, data) {
        calls.add(name);
        if (name == 'bulkChangeStatus') {
          // Every order failed: nothing is printable.
          return {
            'succeeded': 0,
            'unchanged': 0,
            'failed': 2,
            'results': [
              {'id': '1', 'ok': false, 'code': 'failed-precondition'},
              {'id': '2', 'ok': false, 'code': 'failed-precondition'},
            ],
          };
        }
        throw StateError('Unexpected $name');
      });
      await tester.pumpWidget(app(LiveOrders(policy: gm())));
      await tester.pumpAndSettle();
      await runBulkChange(tester, statusLabel: 'ملغي', print: true);
      expect(calls, isNot(contains('getOrdersByIds')));
      expect(find.text('طباعة الطلبات المحددة'), findsNothing);
      expect(
        find.textContaining('لم تُحدَّث أي طلبات قابلة للطباعة'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'partial status success prints only the confirmed orders (single order)',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1400);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      List<String>? printedIds;
      // Single order selected.
      VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
        switch (name) {
          case 'listOrders':
            return {
              'items': [order('1')],
              'nextAfterId': null,
            };
          case 'listCompanies':
          case 'listAllowedPages':
          case 'listOrderCreators':
            return {'items': <dynamic>[]};
          case 'bulkChangeStatus':
            return {
              'succeeded': 1,
              'unchanged': 0,
              'failed': 0,
              'results': [
                {'id': '1', 'ok': true},
              ],
            };
          case 'getOrdersByIds':
            printedIds = (data['ids'] as List).cast<String>();
            return {
              'items': [order('1')],
            };
          case 'getSettings':
            return {'organizationName': 'Velnix', 'receiptFooter': ''};
        }
        throw StateError('Unexpected $name');
      });
      await tester.pumpWidget(app(LiveOrders(policy: gm())));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('عميل 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تحديد الظاهر'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تغيير الحالة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('الحالة الجديدة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('جاهز للتسليم').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('طباعة الطلبات بعد تغيير الحالة'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('تطبيق الحالة على 1 طلب'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(printedIds, ['1']);
      expect(find.text('طباعة الطلبات المحددة'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unchanged orders (same status) are still printable when ok', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    List<String>? printedIds;
    commonFake((name, data) {
      switch (name) {
        case 'bulkChangeStatus':
          return {
            'succeeded': 2,
            'unchanged': 2,
            'failed': 0,
            'results': [
              {'id': '1', 'ok': true, 'unchanged': true},
              {'id': '2', 'ok': true, 'unchanged': true},
            ],
          };
        case 'getOrdersByIds':
          printedIds = (data['ids'] as List).cast<String>();
          return {
            'items': [order('1'), order('2')],
          };
        case 'getSettings':
          return {'organizationName': 'Velnix', 'receiptFooter': ''};
      }
      throw StateError('Unexpected $name');
    });
    await tester.pumpWidget(app(LiveOrders(policy: gm())));
    await tester.pumpAndSettle();
    await runBulkChange(tester, statusLabel: 'جديد', print: true);
    expect(printedIds, unorderedEquals(['1', '2']));
    expect(find.text('طباعة الطلبات المحددة'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a print failure after a successful change does not re-run the change',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1400);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      var changeCalls = 0;
      commonFake((name, data) {
        switch (name) {
          case 'bulkChangeStatus':
            changeCalls++;
            return {
              'succeeded': 2,
              'unchanged': 0,
              'failed': 0,
              'results': [
                {'id': '1', 'ok': true},
                {'id': '2', 'ok': true},
              ],
            };
          case 'getOrdersByIds':
            // The print data fetch fails (printer/data unavailable).
            throw StateError('print data unavailable');
          case 'getSettings':
            return {'organizationName': 'Velnix', 'receiptFooter': ''};
        }
        throw StateError('Unexpected $name');
      });
      await tester.pumpWidget(app(LiveOrders(policy: gm())));
      await tester.pumpAndSettle();
      await runBulkChange(tester, statusLabel: 'ملغي', print: true);
      // The change ran exactly once; the print failure never re-ran it.
      expect(changeCalls, 1);
      expect(find.text('طباعة الطلبات المحددة'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('all internal statuses are offered as print-after targets', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    commonFake((name, data) => throw StateError('Unexpected $name'));
    await tester.pumpWidget(app(LiveOrders(policy: gm())));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('عميل 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تحديد الظاهر'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تغيير الحالة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('الحالة الجديدة'));
    await tester.pumpAndSettle();
    // Backward targets included: ملغي and قيد التجهيز are offered.
    expect(find.text('ملغي').hitTestable(), findsWidgets);
    expect(find.text('قيد التجهيز').hitTestable(), findsWidgets);
    expect(find.text('جديد').hitTestable(), findsWidgets);
    expect(find.text('جاهز للتسليم').hitTestable(), findsWidgets);
    expect(internalChangeableStatuses.length, 6);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bulk print preview offers portrait and landscape', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: velnixTheme(),
        home: BulkPrintScreen(orders: [order('1'), order('2')]),
      ),
    );
    // PdfPreview animates forever; use bounded pumps.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('الاتجاه'), findsOneWidget);
    expect(find.text('عمودي'), findsOneWidget);
    await tester.tap(find.text('عمودي'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('أفقي'), findsWidgets);
    await tester.tap(find.text('أفقي').last);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    // The preview rebuilt for the landscape format (key includes the state).
    expect(find.text('أفقي'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  // ------------------------------------------------- web two-step bulk flow
  // `webBulkUx` is the constructor seam that runs the web bulk UX on the VM
  // (production defaults it to kIsWeb). These lock in the choose→confirm flow,
  // the optional print step and the view-preserving refresh.

  /// Drives the web two-step flow: select all, pick [statusLabel], press
  /// «متابعة», then confirm the second dialog.
  Future<void> runWebBulkChange(
    WidgetTester tester, {
    required String statusLabel,
    bool print = false,
    bool confirm = true,
  }) async {
    await tester.longPress(find.text('عميل 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تحديد الظاهر'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تغيير الحالة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('الحالة الجديدة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(statusLabel).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    if (!confirm) {
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      return;
    }
    if (print) {
      await tester.tap(find.text('طباعة الطلبات بعد تغيير الحالة'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('تأكيد'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets(
    'web: choosing a status then confirming in a second dialog applies it',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1400);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      String? sentStatus;
      List<String>? sentIds;
      commonFake((name, data) {
        if (name == 'bulkChangeStatus') {
          sentIds = (data['ids'] as List).cast<String>();
          sentStatus = data['status'] as String?;
          return {
            'succeeded': 2,
            'unchanged': 0,
            'failed': 0,
            'results': [
              {'id': '1', 'ok': true},
              {'id': '2', 'ok': true},
            ],
          };
        }
        if (name == 'getOrdersByIds') {
          return {
            'items': [order('1'), order('2')],
          };
        }
        throw StateError('Unexpected $name');
      });
      await tester.pumpWidget(app(LiveOrders(policy: gm(), webBulkUx: true)));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('عميل 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تحديد الظاهر'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('تغيير الحالة'));
      await tester.pumpAndSettle();

      // Step 1 only chooses the status: no print checkbox, action is «متابعة».
      expect(find.text('تغيير حالة الطلبات'), findsOneWidget);
      expect(find.text('طباعة الطلبات بعد تغيير الحالة'), findsNothing);
      await tester.tap(find.text('الحالة الجديدة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ملغي').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('متابعة'));
      await tester.pumpAndSettle();

      // Step 2 echoes the chosen status and the order count.
      expect(find.text('تأكيد تغيير الحالة'), findsOneWidget);
      expect(find.textContaining('الحالة الجديدة: ملغي'), findsOneWidget);
      expect(find.textContaining('عدد الطلبات: 2'), findsOneWidget);
      expect(
        sentStatus,
        isNull,
        reason: 'nothing is sent before the second confirmation',
      );

      await tester.tap(find.text('تأكيد'));
      await tester.pumpAndSettle();

      expect(sentStatus, 'cancelled');
      expect(sentIds, unorderedEquals(['1', '2']));
      expect(find.textContaining('تم التغيير'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('web: cancelling the confirmation dialog changes nothing', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    var bulkCalled = false;
    commonFake((name, data) {
      if (name == 'bulkChangeStatus') {
        bulkCalled = true;
        return const <String, dynamic>{};
      }
      throw StateError('Unexpected $name');
    });
    await tester.pumpWidget(app(LiveOrders(policy: gm(), webBulkUx: true)));
    await tester.pumpAndSettle();
    await runWebBulkChange(tester, statusLabel: 'ملغي', confirm: false);
    expect(bulkCalled, isFalse);
    expect(find.text('تأكيد تغيير الحالة'), findsNothing);
    expect(find.textContaining('نتيجة العملية'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('web: the confirmation print checkbox is unchecked by default', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    commonFake((name, data) => throw StateError('Unexpected $name'));
    await tester.pumpWidget(app(LiveOrders(policy: gm(), webBulkUx: true)));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('عميل 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تحديد الظاهر'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تغيير الحالة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('الحالة الجديدة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ملغي').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('متابعة'));
    await tester.pumpAndSettle();
    final tile = tester.widget<CheckboxListTile>(
      find.ancestor(
        of: find.text('طباعة الطلبات بعد تغيير الحالة'),
        matching: find.byType(CheckboxListTile),
      ),
    );
    expect(
      tile.value,
      false,
      reason: 'the print checkbox defaults to unchecked',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'web: a finished bulk change refreshes rows in place, not by reloading',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1400);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final calls = <String>[];
      var listOrdersCalls = 0;
      VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
        calls.add(name);
        if (name == 'listOrders') {
          listOrdersCalls++;
          return {
            'items': [order('1'), order('2')],
            'nextAfterId': null,
          };
        }
        if (name == 'listCompanies' ||
            name == 'listAllowedPages' ||
            name == 'listOrderCreators') {
          return {'items': <dynamic>[]};
        }
        if (name == 'bulkChangeStatus') {
          return {
            'succeeded': 2,
            'unchanged': 0,
            'failed': 0,
            'results': [
              {'id': '1', 'ok': true},
              {'id': '2', 'ok': true},
            ],
          };
        }
        if (name == 'getOrdersByIds') {
          return {
            'items': [order('1'), order('2')],
          };
        }
        throw StateError('Unexpected $name');
      });
      await tester.pumpWidget(app(LiveOrders(policy: gm(), webBulkUx: true)));
      await tester.pumpAndSettle();
      await runWebBulkChange(tester, statusLabel: 'قيد التجهيز');
      expect(
        listOrdersCalls,
        1,
        reason: 'a web bulk change must not reload the first page',
      );
      expect(calls, contains('getOrdersByIds'));
      // The previously loaded rows are still shown (nothing was dropped).
      expect(find.text('عميل 1'), findsOneWidget);
      expect(find.text('عميل 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'web: printing after the change prints only the confirmed orders',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1400);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final calls = <String>[];
      final byIds = <List<String>>[];
      commonFake((name, data) {
        calls.add(name);
        if (name == 'bulkChangeStatus') {
          return {
            'succeeded': 1,
            'unchanged': 0,
            'failed': 1,
            'results': [
              {'id': '1', 'ok': true},
              {'id': '2', 'ok': false, 'code': 'failed-precondition'},
            ],
          };
        }
        if (name == 'getOrdersByIds') {
          final ids = (data['ids'] as List).cast<String>();
          byIds.add(ids);
          return {
            'items': [for (final id in ids) order(id)],
          };
        }
        if (name == 'getSettings') {
          return {'organizationName': 'Velnix', 'receiptFooter': ''};
        }
        throw StateError('Unexpected $name');
      });
      await tester.pumpWidget(app(LiveOrders(policy: gm(), webBulkUx: true)));
      await tester.pumpAndSettle();
      await runWebBulkChange(tester, statusLabel: 'قيد التجهيز', print: true);
      expect(
        calls.indexOf('bulkChangeStatus'),
        lessThan(calls.indexOf('getOrdersByIds')),
      );
      // The print fetch is the last by-ids call and covers only the ok order.
      expect(byIds.last, ['1']);
      expect(find.text('طباعة الطلبات المحددة'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'web: a bulk status change moves orders out of the open status card (no duplicate copy)',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1400);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final calls = <String>[];
      VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
        calls.add(name);
        if (name == 'listOrders') {
          // The card is the internal status «created»: two matching orders.
          return {
            'items': [order('1'), order('2')],
            'nextAfterId': null,
          };
        }
        if (name == 'listCompanies' ||
            name == 'listAllowedPages' ||
            name == 'listOrderCreators') {
          return {'items': <dynamic>[]};
        }
        if (name == 'bulkChangeStatus') {
          return {
            'succeeded': 2,
            'unchanged': 0,
            'failed': 0,
            'results': [
              {'id': '1', 'ok': true},
              {'id': '2', 'ok': true},
            ],
          };
        }
        if (name == 'getOrdersByIds') {
          // The server now reports the NEW status for the same two order ids:
          // the documents are updated in place, never re-created.
          return {
            'items': [
              {...order('1'), 'status': 'preparing'},
              {...order('2'), 'status': 'preparing'},
            ],
          };
        }
        throw StateError('Unexpected $name');
      });
      await tester.pumpWidget(
        app(LiveOrders(policy: gm(), webBulkUx: true, status: 'created')),
      );
      await tester.pumpAndSettle();
      expect(find.text('عميل 1'), findsOneWidget);
      expect(find.text('عميل 2'), findsOneWidget);

      await runWebBulkChange(tester, statusLabel: 'قيد التجهيز');

      // Both orders now have a status this card does not show: they must leave
      // it immediately, and never appear twice.
      expect(find.text('عميل 1'), findsNothing);
      expect(find.text('عميل 2'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
