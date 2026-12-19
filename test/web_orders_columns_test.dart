import 'package:flutter_test/flutter_test.dart';
import 'package:velnix/live/live_app.dart';
import 'package:velnix/models/entities.dart';
import 'package:velnix/models/shipping_status.dart';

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

  // The «الحالة» cell is the internal store status in EVERY scope, including the
  // store-wide «جميع طلبات المتجر» view: the shipment state keeps its own
  // «الشحنة» column, so the cell never duplicates it and always matches the
  // «الحالة» filter vocabulary.
  group('the status cell is the internal status in every scope', () {
    final confirmedClick = {
      'status': 'preparing',
      'internalStatus': 'preparing',
      'deliveryAccepted': true,
      'dispatchState': 'sent',
      'shippingStatus': 'awaitingPickup',
    };

    test(
      'a confirmed Click shipment keeps the internal status, not the carrier '
      'state',
      () {
        final cell = orderStatusCellFor(confirmedClick);
        expect(cell.label, 'قيد التجهيز');
        expect(cell.label, isNot('قيد انتظار الموافقة'));
        // The carrier state stays visible through its own «الشحنة» accessor.
        expect(shippingStatusFor(confirmedClick)?.label, 'قيد انتظار الموافقة');
      },
    );

    test('an unsent order keeps its internal status', () {
      expect(orderStatusCellFor({'status': 'preparing'}).label, 'قيد التجهيز');
    });
  });

  // Regression for the store-wide «الحالة» filter: it must offer the internal
  // store statuses (plus the two dispatch markers) and NEVER the carrier states,
  // which own the separate «حالة الشحنة» facet. Listing a carrier state here is
  // what duplicated «تم التسليم»/«ملغي»/«مرتجع» as «… (شركة التوصيل)».
  test('the store-wide «الحالة» filter lists internal statuses only', () {
    final keys = storeStatusFilterKeys;
    expect(keys, contains(kDisplayReview));
    expect(keys, contains(kDisplaySentUnknown));
    for (final s in OrderStatus.values) {
      expect(keys, contains(s.name));
    }
    for (final key in keys) {
      expect(
        key.startsWith(kCarrierDisplayPrefix),
        isFalse,
        reason: 'a carrier state must never appear in the «الحالة» filter',
      );
    }
    // No duplicate label in the closed list (the «عجقة» the store reported).
    final labels = [for (final key in keys) displayStatusForKey(key).label];
    expect(labels.toSet().length, labels.length);
    // The carrier vocabulary stays available in «حالة الشحنة».
    expect(ShippingStatus.values.length, greaterThan(0));
  });
}
