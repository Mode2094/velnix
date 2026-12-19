import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velnix/core/theme.dart';
import 'package:velnix/live/gateway.dart';
import 'package:velnix/live/live_app.dart';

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

/// An order that is INTERNALLY «قيد التجهيز» while its Click shipment is still
/// «قيد انتظار الموافقة». The two facts must stay visibly separate everywhere.
final mixingOrder = <String, dynamic>{
  'id': 'mixOrder00000000000000000001',
  'orderNumber': 'VNX-000321',
  'customer': 'عميل الخلط',
  'status': 'preparing',
  'internalStatus': 'preparing',
  'phone': '0791234567',
  'city': 'عمان',
  'area': 'وسط',
  'address': 'شارع',
  'description': 'طرد',
  'quantity': 1,
  'amount': 12.345,
  'companyId': 'click',
  'companyName': 'Click Delivery',
  'companyProvider': 'click_delivery_v1',
  'dispatchState': 'sent',
  'deliveryAccepted': true,
  'shippingStatus': 'awaitingPickup',
  'shippingStatusSource': 'click_api',
  'clickAcceptanceState': 'awaiting_approval',
  'clickStatusVerified': true,
  'createdAt': '2026-10-19T10:00:00.000Z',
  'actions': {
    'edit': false,
    'assign': false,
    'dispatch': false,
    'resolve': false,
    'statuses': ['ready', 'cancelled'],
  },
};

void main() {
  final original = VelnixGateway.instance;
  tearDown(() => VelnixGateway.instance = original);

  SessionPolicy gm() =>
      SessionPolicy({'id': 'gm', 'role': 'generalManager', 'active': true});

  testWidgets(
    'the store-wide list keeps the internal status; the shipment state stays separate',
    (tester) async {
      VelnixGateway.instance = VelnixGateway.forTesting((name, _) async {
        if (name == 'listOrders') {
          return {
            'items': [mixingOrder],
          };
        }
        if (name == 'listCompanies' || name == 'listOrderCreators') {
          return {'items': <Map<String, dynamic>>[]};
        }
        throw StateError(name);
      });
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // «جميع طلبات المتجر»: the «الحالة» chip is the INTERNAL store status in
      // every scope, exactly as in the internal scope. A shipment the delivery
      // company CONFIRMED never replaces it — the carrier state has its own
      // «حالة الشحنة» facet and its own section in the details, so the internal
      // «قيد التجهيز» stays visible here and the carrier state is never mixed in.
      await tester.pumpWidget(
        app(LiveOrders(key: const ValueKey('store'), policy: gm())),
      );
      await tester.pumpAndSettle();
      expect(find.text('قيد التجهيز'), findsOneWidget);
      expect(find.text('قيد انتظار الموافقة'), findsNothing);

      // «الطلبات الداخلية» keeps the internal workflow chip untouched.
      await tester.pumpWidget(
        app(
          LiveOrders(
            key: const ValueKey('internal'),
            policy: gm(),
            bucket: 'internal',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('قيد التجهيز'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the order details show the internal status AND the carrier state apart',
    (tester) async {
      VelnixGateway.instance = VelnixGateway.forTesting((name, _) async {
        if (name != 'getOrder') throw StateError(name);
        return {'order': mixingOrder, 'events': <Map<String, dynamic>>[]};
      });
      await tester.pumpWidget(
        app(LiveOrderDetail(id: mixingOrder['id'] as String, policy: gm())),
      );
      await tester.pumpAndSettle();
      // Internal status chip: the store's own state.
      expect(find.text('قيد التجهيز'), findsOneWidget);
      // Shipment state: its own labelled section, never the order status.
      expect(find.text('حالة الشحنة لدى Click Delivery'), findsOneWidget);
      expect(find.text('قيد انتظار الموافقة'), findsOneWidget);
      // The next step says explicitly that Click has not approved it yet.
      expect(find.textContaining('بانتظار اعتماد Click'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'an internal «تم التسليم» confirmation is independent of the shipment',
    (tester) async {
      // The employee confirmed delivery after the statement while the carrier
      // still reports the parcel awaiting approval.
      final confirmed = {
        ...mixingOrder,
        'status': 'delivered',
        'internalStatus': 'delivered',
      };
      VelnixGateway.instance = VelnixGateway.forTesting((name, _) async {
        if (name != 'getOrder') throw StateError(name);
        return {'order': confirmed, 'events': <Map<String, dynamic>>[]};
      });
      await tester.pumpWidget(
        app(LiveOrderDetail(id: confirmed['id'] as String, policy: gm())),
      );
      await tester.pumpAndSettle();
      // The internal status is «تم التسليم» (it may appear in more than one
      // place, e.g. the status chip and the journey stepper — all agree it is
      // the internal state, not a carrier one).
      expect(find.text('تم التسليم'), findsWidgets);
      // The carrier state is still awaiting approval: the internal confirmation
      // never forged a carrier delivery.
      expect(find.text('قيد انتظار الموافقة'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
