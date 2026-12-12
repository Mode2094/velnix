import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velnix/core/theme.dart';
import 'package:velnix/live/gateway.dart';
import 'package:velnix/live/live_app.dart';
import 'package:velnix/models/entities.dart';
import 'package:velnix/models/shipping_status.dart';

void main() {
  final original = VelnixGateway.instance;
  tearDown(() => VelnixGateway.instance = original);

  SessionPolicy policy({String role = 'generalManager'}) => SessionPolicy({
    'id': 'user_cards',
    'name': 'مدير الاختبار',
    'role': role,
    'active': true,
  });

  Map<String, dynamic> counters({
    required int allPerStatus,
    required int deliveryPerStatus,
    required int internalCreated,
  }) => {
    'all': {
      for (final status in statusLabels.keys)
        status: {'count': allPerStatus, 'amountMinor': 1000},
    },
    'delivery': {
      for (final status in statusLabels.keys)
        status: {'count': deliveryPerStatus, 'amountMinor': 2000},
    },
    'internal': {
      for (final status in statusLabels.keys)
        status: {
          'count': status == 'created' ? internalCreated : 0,
          'amountMinor': status == 'created' ? 500 : 0,
        },
    },
  };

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

  Future<void> viewport(WidgetTester tester, double width) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pump();
  }

  testWidgets('dashboard renders four cards from a single stats call', (
    tester,
  ) async {
    var calls = 0;
    VelnixGateway.instance = VelnixGateway.forTesting((name, _) async {
      if (name == 'dashboardStats') {
        calls++;
        return {
          'counters': counters(
            allPerStatus: 2,
            deliveryPerStatus: 1,
            internalCreated: 3,
          ),
          'partial': false,
        };
      }
      throw StateError(name);
    });
    await viewport(tester, 390);
    await tester.pumpWidget(
      app(LiveDashboard(policy: policy(), onNavigate: (_, _) {})),
    );
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('جميع طلبات المتجر'), findsOneWidget);
    expect(find.text('الطلبات الداخلية'), findsOneWidget);
    expect(find.text('طلبات شركة التوصيل'), findsOneWidget);
    expect(find.text('المتاجر'), findsOneWidget);
    // The store card is the whole order book (18), never derived from the
    // delivery facet; the delivery card shows its own count (9).
    expect(find.text('18'), findsWidgets);
    expect(find.text('9'), findsOneWidget);
    // Android (the test VM is not web) shows the title, count and amount only:
    // no per-status mini-details or colour dots under the cards.
    expect(find.textContaining('جديد:'), findsNothing);
    expect(find.textContaining('قيد المراجعة:'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('each card opens the orders list with its own bucket', (
    tester,
  ) async {
    final navigations = <String>[];
    VelnixGateway.instance = VelnixGateway.forTesting((name, _) async {
      if (name == 'dashboardStats') {
        return {
          'counters': counters(
            allPerStatus: 2,
            deliveryPerStatus: 1,
            internalCreated: 3,
          ),
          'partial': false,
        };
      }
      throw StateError(name);
    });
    await viewport(tester, 390);
    await tester.pumpWidget(
      app(
        LiveDashboard(
          policy: policy(),
          onNavigate: (bucket, status) =>
              navigations.add('$bucket:${status ?? 'all'}'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final entry in {
      'جميع طلبات المتجر': 'all:all',
      'الطلبات الداخلية': 'internal:all',
      'طلبات شركة التوصيل': 'delivery:all',
    }.entries) {
      final target = find.text(entry.key);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(navigations.last, entry.value);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping an order card opens its bucket status grid', (
    tester,
  ) async {
    String? openedBucket;
    VelnixGateway.instance = VelnixGateway.forTesting((name, _) async {
      if (name == 'dashboardStats') {
        return {
          'counters': counters(
            allPerStatus: 2,
            deliveryPerStatus: 1,
            internalCreated: 3,
          ),
          'partial': false,
        };
      }
      throw StateError(name);
    });
    await viewport(tester, 390);
    await tester.pumpWidget(
      app(
        LiveDashboard(
          policy: policy(),
          onNavigate: (_, _) {},
          onOpenBucket: (bucket) => openedBucket = bucket,
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final entry in {
      'جميع طلبات المتجر': 'all',
      'الطلبات الداخلية': 'internal',
      'طلبات شركة التوصيل': 'delivery',
    }.entries) {
      final target = find.text(entry.key);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(openedBucket, entry.value);
      openedBucket = null;
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('the bucket status grid opens orders with the composite filter', (
    tester,
  ) async {
    VelnixGateway.instance = VelnixGateway.forTesting((name, _) async {
      if (name == 'dashboardStats') {
        return {
          'counters': {
            for (final bucket in ['all', 'delivery', 'internal'])
              bucket: {
                for (final status in statusLabels.keys)
                  status: {
                    'count': status == 'dispatched' && bucket == 'delivery'
                        ? 4
                        : 1,
                    'amountMinor': 1000,
                  },
              },
            // The delivery bucket renders the carrier vocabulary, so a
            // shipping state (never an internal status) must be what shows.
            'shipping': {
              for (final s in ShippingStatus.values)
                s.name: {
                  'count': s == ShippingStatus.deferred ? 4 : 1,
                  'amountMinor': 1000,
                },
            },
          },
          'partial': false,
        };
      }
      throw StateError(name);
    });
    String? opened;
    await viewport(tester, 390);
    await tester.pumpWidget(
      app(
        LiveBucketStatusGrid(
          policy: policy(),
          bucket: 'delivery',
          onOpenOrders: (bucket, state, facet) =>
              opened = '$bucket:$state:$facet',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('طلبات شركة التوصيل'), findsWidgets);
    // Only the real carrier states remain: the operational group is removed.
    expect(find.text('حالة الإرسال التشغيلية'), findsNothing);
    expect(find.text('غير مرسلة (بانتظار الإرسال)'), findsNothing);
    expect(find.text('تحتاج مراجعة'), findsNothing);
    expect(find.text('حالات شركة التوصيل الفعلية'), findsOneWidget);
    // A carrier state label, not an internal status such as «تم الإرسال».
    expect(find.text('مؤجل'), findsOneWidget);
    expect(find.text('تم الإرسال'), findsNothing);
    // The grand total is the carrier-confirmed delivery subset (the `delivery`
    // facet: 4 for the dispatched status + 1 for the other eight = 12), never
    // the overlapping carrier facet summed on top.
    expect(find.text('الإجمالي: 12 طلب'), findsOneWidget);
    final deferredTile = find.text('مؤجل');
    await tester.ensureVisible(deferredTile);
    await tester.pumpAndSettle();
    await tester.tap(deferredTile);
    await tester.pumpAndSettle();
    expect(opened, 'delivery:deferred:shipping');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'internal grid is internal-only; android cards drop the status details',
    (tester) async {
      VelnixGateway.instance = VelnixGateway.forTesting((name, _) async {
        if (name == 'dashboardStats') {
          // The INTERNAL facet deliberately carries a non-zero legacy CARRIER
          // status key too, so the card's COUNT must cover every key the server
          // returns — not only the internal vocabulary — or its number would
          // under-count the list its tap opens.
          final internalNames = {
            for (final s in internalChangeableStatuses) s.name,
          };
          return {
            'counters': {
              for (final bucket in ['all', 'delivery', 'internal'])
                bucket: {
                  for (final status in statusLabels.keys)
                    status: {
                      'count': bucket == 'all'
                          ? 3
                          : bucket == 'internal'
                          ? (internalNames.contains(status) ? 2 : 1)
                          : 1,
                      'amountMinor': 1000,
                    },
                },
              'shipping': {
                for (final s in ShippingStatus.values)
                  s.name: {
                    'count': s == ShippingStatus.awaitingPickup ? 7 : 1,
                    'amountMinor': 1000,
                  },
              },
            },
            'partial': false,
          };
        }
        throw StateError(name);
      });
      await viewport(tester, 390);

      // The internal bucket grid (phone, not web) must show the internal store
      // vocabulary only — never the carrier states.
      await tester.pumpWidget(
        app(
          LiveBucketStatusGrid(
            policy: policy(),
            bucket: 'internal',
            onOpenOrders: (_, _, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('جديد'), findsOneWidget);
      expect(find.text('ملغي'), findsOneWidget);
      expect(find.text('تم الإرسال'), findsNothing);
      expect(find.text('قيد التوصيل'), findsNothing);
      expect(find.text('مرتجع'), findsNothing);

      // Android dashboard: every card shows its FULL title, the count and the
      // amount only — no per-status mini-details under the cards — and all the
      // cards share one height. The full breakdown stays one tap away.
      await tester.pumpWidget(
        app(LiveDashboard(policy: policy(), onNavigate: (_, _) {})),
      );
      await tester.pumpAndSettle();
      // Internal = 6 internal statuses × 2 + 3 carrier/legacy statuses × 1 = 15
      // (every key counted); delivery = 9 × 1 = 9. Distinct, so the check below
      // proves the internal card counted the carrier-status key too.
      expect(find.text('15'), findsOneWidget);
      expect(find.text('9'), findsOneWidget);
      expect(find.text('جميع طلبات المتجر'), findsOneWidget);
      expect(find.text('طلبات شركة التوصيل'), findsOneWidget);
      expect(find.textContaining('قيد انتظار الموافقة:'), findsNothing);
      expect(find.textContaining('في مخزن الشحن:'), findsNothing);
      expect(find.textContaining('جديد:'), findsNothing);
      // Every card is the same height: no summary line, one tidy grid.
      final heights = [
        for (final title in const [
          'جميع طلبات المتجر',
          'الطلبات الداخلية',
          'طلبات شركة التوصيل',
          'المتاجر',
        ])
          tester
              .getSize(
                find
                    .ancestor(
                      of: find.text(title),
                      matching: find.byType(Material),
                    )
                    .first,
              )
              .height,
      ];
      expect(
        heights.toSet().length,
        1,
        reason: 'card heights must match: $heights',
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final width in [320.0, 390.0, 768.0, 1440.0]) {
    testWidgets('cards stay responsive at ${width.toInt()} px', (tester) async {
      VelnixGateway.instance = VelnixGateway.forTesting((name, _) async {
        if (name == 'dashboardStats') {
          return {
            'counters': counters(
              allPerStatus: 1234,
              deliveryPerStatus: 567,
              internalCreated: 12,
            ),
            'partial': false,
          };
        }
        throw StateError(name);
      });
      await viewport(tester, width);
      await tester.pumpWidget(
        app(LiveDashboard(policy: policy(), onNavigate: (_, _) {})),
      );
      await tester.pumpAndSettle();
      expect(find.text('جميع طلبات المتجر'), findsOneWidget);
      expect(find.text('11106'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('amounts stay hidden without the viewAmounts permission', (
    tester,
  ) async {
    VelnixGateway.instance = VelnixGateway.forTesting((name, _) async {
      if (name == 'dashboardStats') {
        return {
          'counters': counters(
            allPerStatus: 2,
            deliveryPerStatus: 1,
            internalCreated: 3,
          ),
          'partial': false,
        };
      }
      throw StateError(name);
    });
    await viewport(tester, 390);
    await tester.pumpWidget(
      app(
        LiveDashboard(
          policy: policy(role: 'dataEntry'),
          onNavigate: (_, _) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('د.أ'), findsNothing);
    expect(find.text('18'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('applied bucket filter shows an indicator and can be cleared', (
    tester,
  ) async {
    final buckets = <String>[];
    VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
      if (name == 'listOrders') {
        buckets.add(data['bucket']?.toString() ?? '');
        return {'items': <Map<String, dynamic>>[]};
      }
      if (name == 'listCompanies' || name == 'listOrderCreators') {
        return {'items': <Map<String, dynamic>>[]};
      }
      throw StateError(name);
    });
    await viewport(tester, 390);
    await tester.pumpWidget(
      app(LiveOrders(policy: policy(), bucket: 'delivery')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('الفلتر المطبق'), findsOneWidget);
    expect(find.textContaining('شركات التوصيل'), findsWidgets);
    expect(buckets.first, 'delivery');
    final clear = find.text('مسح الفلتر');
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(buckets.last, 'all');
    expect(find.textContaining('الفلتر المطبق'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no filter indicator is shown for the default orders view', (
    tester,
  ) async {
    VelnixGateway.instance = VelnixGateway.forTesting((name, _) async {
      if (name == 'listOrders') return {'items': <Map<String, dynamic>>[]};
      if (name == 'listCompanies' || name == 'listOrderCreators') {
        return {'items': <Map<String, dynamic>>[]};
      }
      throw StateError(name);
    });
    await viewport(tester, 390);
    await tester.pumpWidget(app(LiveOrders(policy: policy())));
    await tester.pumpAndSettle();
    expect(find.textContaining('الفلتر المطبق'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the applied filter survives refresh, paging and search', (
    tester,
  ) async {
    final calls = <Map<String, dynamic>>[];
    VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
      calls.add({...data, 'op': name});
      if (name == 'listOrders') {
        return {
          'items': <Map<String, dynamic>>[],
          'nextAfterId': 'next_${calls.length}',
        };
      }
      if (name == 'searchOrders') return {'items': <Map<String, dynamic>>[]};
      if (name == 'listCompanies' || name == 'listOrderCreators') {
        return {'items': <Map<String, dynamic>>[]};
      }
      throw StateError(name);
    });
    await viewport(tester, 390);
    await tester.pumpWidget(
      app(LiveOrders(policy: policy(), bucket: 'delivery')),
    );
    await tester.pumpAndSettle();
    expect(calls.first['op'], 'listOrders');
    expect(calls.first['bucket'], 'delivery');

    await tester.tap(find.byTooltip('تحديث القائمة'));
    await tester.pumpAndSettle();
    expect(calls.last['bucket'], 'delivery');

    final more = find.text('تحميل المزيد');
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(calls.last['bucket'], 'delivery');
    expect(calls.last['afterId'], isNotNull);

    await tester.enterText(find.byType(TextField).first, 'عميل');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(calls.last['op'], 'searchOrders');
    expect(calls.last['bucket'], 'delivery');
    expect(tester.takeException(), isNull);
  });
}
