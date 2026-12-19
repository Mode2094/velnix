import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velnix/core/theme.dart';
import 'package:velnix/data/demo_store.dart';
import 'package:velnix/live/gateway.dart';
import 'package:velnix/live/live_app.dart';
import 'package:velnix/models/entities.dart';
import 'package:velnix/screens/delivery_screens.dart';

/// Guards the delivery-company management screens against the removed
/// duplicated "الطلبات حسب الحالة" status cards.
void main() {
  final original = VelnixGateway.instance;
  tearDown(() => VelnixGateway.instance = original);

  Widget wrap(Widget child, {DemoStore? store}) {
    final app = MaterialApp(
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
    return store == null ? app : StoreScope(store: store, child: app);
  }

  testWidgets(
    'live company management keeps its actions without status cards',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final requested = <String>[];
      final company = <String, dynamic>{
        'id': 'company',
        'name': 'شركة توصيل للاختبار المحلي فقط',
        'provider': 'generic_v1',
        'enabled': true,
        'archived': false,
        'apiUrl': 'https://local-contract.example',
        'statusMap': {'done': 'delivered'},
      };
      VelnixGateway.instance = VelnixGateway.forTesting((name, data) async {
        requested.add(name);
        if (name == 'listCompanies') {
          return {
            'items': [company],
          };
        }
        throw StateError('Unexpected call $name');
      });
      final policy = SessionPolicy({
        'id': 'gm',
        'name': 'مدير اختبار عربي',
        'role': 'generalManager',
        'active': true,
        'permissions': [
          'viewAllOrders',
          'editAllOrders',
          'updateOrderStatus',
          'manageCompanies',
          'viewAmounts',
        ],
      });
      await tester.pumpWidget(wrap(LiveCompanies(policy: policy)));
      await tester.pumpAndSettle();

      expect(find.text('الطلبات حسب الحالة'), findsNothing);
      for (final label in statusLabels.values) {
        expect(find.text(label), findsNothing, reason: label);
      }
      expect(requested, isNot(contains('companyStats')));
      // Management functions stay available.
      expect(find.text('شركة توصيل للاختبار المحلي فقط'), findsOneWidget);
      expect(find.text('إضافة شركة'), findsOneWidget);
      expect(find.text('تعديل'), findsOneWidget);
      expect(find.text('اختبار الاتصال'), findsOneWidget);
      expect(find.text('أرشفة'), findsOneWidget);
    },
  );

  testWidgets(
    'demo preview company screen keeps actions without status cards',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final store = DemoStore();
      addTearDown(store.dispose);
      store.chooseUser(
        store.members
            .firstWhere((member) => member.role == UserRole.generalManager)
            .id,
      );
      await tester.pumpWidget(
        wrap(const DeliveryCompaniesScreen(), store: store),
      );
      await tester.pumpAndSettle();

      expect(find.text('الطلبات حسب الحالة'), findsNothing);
      for (final status in OrderStatus.values) {
        expect(find.text(status.label), findsNothing, reason: status.label);
      }
      // Company management functions stay available in the preview.
      expect(find.byTooltip('أرشفة الشركة'), findsWidgets);
      expect(find.byTooltip('تعديل إعدادات الشركة'), findsWidgets);
    },
  );
}
