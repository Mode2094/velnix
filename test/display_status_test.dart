import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velnix/core/theme.dart';
import 'package:velnix/live/gateway.dart';
import 'package:velnix/live/live_app.dart';
import 'package:velnix/models/entities.dart';
import 'package:velnix/models/shipping_status.dart';

/// The store-wide DISPLAY classification («جميع طلبات المتجر»): one derived
/// operational state per order, shared by the status column, the filter, the
/// counters and the cards.
void main() {
  final original = VelnixGateway.instance;
  tearDown(() => VelnixGateway.instance = original);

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

  SessionPolicy policy() => SessionPolicy({
    'id': 'user_display',
    'name': 'مدير الاختبار',
    'role': 'generalManager',
    'active': true,
  });

  Map<String, dynamic> order({
    String status = 'preparing',
    Map<String, dynamic> extra = const {},
  }) => {
    'id': 'order_display_0001',
    'customer': 'عميل العرض',
    'status': status,
    ...extra,
  };

  group('the derived store-wide display state', () {
    test('an unsent order keeps its real internal status', () {
      expect(derivedDisplayKey(order()), 'preparing');
      expect(displayStatusFor(order()).label, 'قيد التجهيز');
      expect(displayStatusFor(order()).kind, 'internal');
      expect(derivedDisplayKey(order(status: 'review')), 'review');
    });

    test('a confirmed shipment shows the real carrier state, never the internal '
        'status', () {
      for (final entry in {
        'awaitingPickup': 'ship_awaitingPickup',
        'outForDelivery': 'ship_outForDelivery',
        'delivered': 'ship_delivered',
        'returned': 'ship_returned',
      }.entries) {
        final confirmed = order(
          extra: {
            'deliveryAccepted': true,
            'shippingStatus': entry.key,
            'dispatchState': 'sent',
          },
        );
        expect(derivedDisplayKey(confirmed), entry.value);
        expect(displayKeyOf(confirmed), entry.value);
        expect(displayStatusFor(confirmed).kind, 'carrier');
      }
      final inTransit = order(
        extra: {
          'deliveryAccepted': true,
          'shippingStatus': 'outForDelivery',
          'dispatchState': 'sent',
        },
      );
      // The very same order is internally «قيد التجهيز»: the display state must
      // not be it.
      expect(derivedDisplayKey(inTransit), isNot('preparing'));
    });

    test('an unresolved send and a not-yet-read shipment are explicit', () {
      expect(
        derivedDisplayKey(order(extra: {'dispatchState': 'needs_review'})),
        kDisplayReview,
      );
      expect(
        displayStatusFor(order(extra: {'dispatchState': 'needs_review'})).label,
        'تحتاج مراجعة الإرسال',
      );
      final unread = order(
        extra: {'deliveryAccepted': true, 'dispatchState': 'sent'},
      );
      expect(derivedDisplayKey(unread), kDisplaySentUnknown);
      expect(
        displayStatusFor(unread).label,
        'تم الإرسال — حالة الشحنة غير مؤكدة',
      );
      // Neither claims a carrier state.
      expect(displayStatusFor(unread).isCarrier, isTrue);
      expect(allStoreDisplayKeys.contains(kDisplayReview), isTrue);
    });

    test(
      'a failed read keeps the last confirmed state and marks it not updated',
      () {
        final stale = order(
          extra: {
            'deliveryAccepted': true,
            'shippingStatus': 'outForDelivery',
            'dispatchState': 'sent',
            'clickSyncState': 'failed',
            'clickSyncUnverified': true,
          },
        );
        expect(derivedDisplayStale(stale), isTrue);
        final status = displayStatusFor(stale);
        expect(status.key, 'ship_outForDelivery');
        expect(status.stale, isTrue);
        expect(status.label, contains('لم تُحدَّث'));
        // It never reverts to the stale internal status.
        expect(status.label, isNot('قيد التجهيز'));
      },
    );

    test('the server classifier is preferred when present', () {
      final served = order(
        status: 'preparing',
        extra: {
          'status': 'preparing',
          'displayState': 'ship_inShippingToSender',
          'displayKind': 'carrier',
          'displayStale': true,
        },
      );
      final status = displayStatusFor(served);
      expect(status.key, 'ship_inShippingToSender');
      expect(status.stale, isTrue);
      expect(status.isCarrier, isTrue);
    });

    test(
      'the internal and carrier name collision stays two distinct states',
      () {
        final internalDelivered = order(status: 'delivered');
        final carrierDelivered = order(
          extra: {
            'deliveryAccepted': true,
            'shippingStatus': 'delivered',
            'dispatchState': 'sent',
          },
        );
        expect(displayKeyOf(internalDelivered), 'delivered');
        expect(displayKeyOf(carrierDelivered), 'ship_delivered');
        expect(displayStatusFor(internalDelivered).kind, 'internal');
        expect(displayStatusFor(carrierDelivered).kind, 'carrier');
        // The two never share a filter key, so a list can never mix them.
        expect(
          displayStatusFor(carrierDelivered).label,
          contains('شركة التوصيل'),
        );
      },
    );

    test('the display vocabulary is an exact partition of every key', () {
      final keys = allStoreDisplayKeys;
      expect(keys.toSet().length, keys.length, reason: 'no key may repeat');
      expect(keys.first, kDisplayReview);
      expect(keys.last, kDisplaySentUnknown);
      for (final key in keys) {
        expect(displayStatusForKey(key).label.isNotEmpty, isTrue);
      }
      for (final s in OrderStatus.values) {
        expect(keys.contains(s.name), isTrue);
      }
      for (final s in ShippingStatus.values) {
        expect(keys.contains(carrierDisplayKey(s.name)), isTrue);
      }
    });
  });

  testWidgets('the all-store grid renders the display tiles and opens them '
      'with the display facet', (tester) async {
    final opened = <String>[];
    VelnixGateway.instance = VelnixGateway.forTesting((name, _) async {
      if (name == 'dashboardStats') {
        return {
          'counters': {
            'all': {
              for (final status in statusLabels.keys)
                status: {'count': 1, 'amountMinor': 1000},
            },
            // One unsent order, one confirmed shipment in «في الشحن», one
            // confirmed shipment «تم التسليم», one unresolved send and one
            // confirmed-but-not-yet-read shipment.
            'display': {
              'preparing': {'count': 3, 'amountMinor': 3000},
              'ship_outForDelivery': {'count': 2, 'amountMinor': 2000},
              'ship_delivered': {'count': 5, 'amountMinor': 5000},
              'review_dispatch': {'count': 1, 'amountMinor': 1000},
              'sent_unknown': {'count': 4, 'amountMinor': 4000},
              for (final key in allStoreDisplayKeys)
                if (!const {
                  'preparing',
                  'ship_outForDelivery',
                  'ship_delivered',
                  'review_dispatch',
                  'sent_unknown',
                }.contains(key))
                  key: {'count': 0, 'amountMinor': 0},
            },
          },
          'partial': false,
        };
      }
      throw StateError(name);
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      app(
        LiveBucketStatusGrid(
          policy: policy(),
          bucket: 'all',
          onOpenOrders: (bucket, state, facet) =>
              opened.add('$bucket:$state:$facet'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The tile labels are the display vocabulary, not a bare internal list.
    expect(find.text('قيد التجهيز'), findsOneWidget);
    expect(find.text('في الشحن'), findsOneWidget);
    expect(find.text('تحتاج مراجعة الإرسال'), findsOneWidget);
    expect(find.text('تم الإرسال — حالة الشحنة غير مؤكدة'), findsOneWidget);
    // The internal «تم التسليم» and the carrier «تم التسليم» stay two distinct
    // tiles; the carrier one is named explicitly.
    expect(find.text('تم التسليم'), findsOneWidget);
    expect(find.text('تم التسليم (شركة التوصيل)'), findsOneWidget);
    // Each tile shows exactly the count its list would open.
    expect(find.text('3 طلب'), findsWidgets);
    expect(find.text('2 طلب'), findsWidgets);
    expect(find.text('4 طلب'), findsWidgets);
    expect(find.text('5 طلب'), findsWidgets);
    // Tapping a carrier tile opens the list on the display facet.
    final carrierTile = find.text('في الشحن');
    await tester.ensureVisible(carrierTile);
    await tester.pumpAndSettle();
    await tester.tap(carrierTile);
    await tester.pumpAndSettle();
    expect(opened, ['all:ship_outForDelivery:display']);
    expect(tester.takeException(), isNull);
  });
}
