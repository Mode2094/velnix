import 'package:flutter_test/flutter_test.dart';
import 'package:velnix/live/live_app.dart';

void main() {
  // Guards the exact client-reference order of the web orders grid (RTL: the
  // first entry sits at the far right). «الشحنة» is its own column right after
  // the internal «الحالة» so the two vocabularies are never merged into one
  // cell. Any accidental reorder fails CI.
  test(
    'the web orders grid lists the reference columns in exact RTL order',
    () {
      expect(webOrderGridColumnKeys(), const [
        'select', // مربع تحديد الطلب
        'serial', // #
        'orderNumber', // رقم الطلب
        'product', // المنتج
        'note', // الملاحظات
        'status', // الحالة (داخلية)
        'shipping', // الشحنة (شركة التوصيل)
        'source', // المصدر
        'customer', // الاسم
        'phone', // رقم الهاتف
        'creator', // المنشئ
        'city', // المحافظة
        'area', // المنطقة
        'amount', // السعر
        'company', // شركة التوصيل
      ]);
    },
  );

  // Regression: the list's «الحالة» chip is the INTERNAL store status, exactly
  // as stored. A carrier update never replaces it: the shipment state is a
  // separate fact («الشحنة») and is never derived into the internal status.
  group('the internal status chip is never replaced by a carrier state', () {
    test('an internally preparing order stays قيد التجهيز', () {
      expect(internalStatusFor({'status': 'preparing'}).label, 'قيد التجهيز');
      // Even when the shipment is awaiting approval at the carrier.
      expect(
        internalStatusFor({
          'status': 'preparing',
          'shippingStatus': 'awaitingPickup',
        }).label,
        'قيد التجهيز',
      );
      expect(
        internalStatusFor({
          'status': 'review',
          'shippingStatus': 'awaitingPickup',
        }).label,
        'قيد المراجعة',
      );
      expect(
        internalStatusFor({
          'status': 'created',
          'shippingStatus': 'awaitingPickup',
        }).label,
        'جديد',
      );
    });

    test('the shipment state is exposed separately, labelled', () {
      expect(
        shippingStatusFor({
          'status': 'preparing',
          'shippingStatus': 'awaitingPickup',
        })?.label,
        'قيد انتظار الموافقة',
      );
      expect(
        shippingStatusFor({
          'status': 'preparing',
          'shippingStatus': 'outForDelivery',
        })?.label,
        'في الشحن',
      );
      // No shipment at all: no carrier state is invented.
      expect(shippingStatusFor({'status': 'preparing'}), isNull);
      // An unrecognised carrier value is never shown as a made-up state.
      expect(
        shippingStatusFor({
          'status': 'preparing',
          'shippingStatus': 'not-a-state',
        }),
        isNull,
      );
    });

    test(
      'a hand-confirmed internal delivery is independent of the carrier',
      () {
        // The employee confirmed «تم التسليم» after the statement while the
        // carrier still shows the shipment awaiting approval: both are true and
        // neither overwrites the other.
        final order = {
          'status': 'delivered',
          'shippingStatus': 'awaitingPickup',
        };
        expect(internalStatusFor(order).label, 'تم التسليم');
        expect(shippingStatusFor(order)?.label, 'قيد انتظار الموافقة');
      },
    );

    test('reading the labels never mutates the stored values', () {
      final order = {
        'status': 'preparing',
        'shippingStatus': 'carrierWarehouse',
      };
      internalStatusFor(order);
      shippingStatusFor(order);
      expect(order['status'], 'preparing');
      expect(order['shippingStatus'], 'carrierWarehouse');
    });
  });
}
