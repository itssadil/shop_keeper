import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

Map<String, dynamic> product({
  required double price,
  int quantity = 1,
  String discountType = 'amount',
  double discountValue = 0,
  bool isSelected = true,
}) {
  return {
    'type': 'product',
    'name': 'Test product',
    'barcode': '1',
    'price': price,
    'quantity': quantity,
    'discountType': discountType,
    'discountValue': discountValue,
    'isSelected': isSelected,
  };
}

Map<String, dynamic> discount({
  required double value,
  String discountType = 'amount',
  double minSpend = 0,
  bool isActive = true,
  String expiryType = 'manual',
  String? expiryDate,
  int remainingUses = 10,
}) {
  return {
    'type': 'discount',
    'name': 'Test discount',
    'barcode': 'test_discount',
    'minSpend': minSpend,
    'discountType': discountType,
    'discountValue': value,
    'quantity': 1,
    'isSelected': true,
    'isActive': isActive,
    'expiryType': expiryType,
    'expiryDate': expiryDate,
    'remainingUses': remainingUses,
  };
}

void main() {
  // These examples add tax on top of the prices.
  setUp(
    () => StoreProfileState.notifier.value = const StoreProfile(
      taxIncluded: false,
    ),
  );

  test('default tax rate is 7.5%', () {
    expect(Amounts.defaultTax, 0.075);
  });

  group('computeCartTotals', () {
    test('plain items: subtotal, tax and grand total', () {
      final t = ProductPricingHelper.computeCartTotals([
        product(price: 100, quantity: 2),
      ]);
      expect(t['subtotal'], closeTo(200.0, 1e-6));
      expect(t['discounts'], closeTo(0.0, 1e-6));
      expect(t['tax'], closeTo(15.0, 1e-6));
      expect(t['grandTotal'], closeTo(215.0, 1e-6));
    });

    test('percentage line discount is converted to an amount', () {
      final t = ProductPricingHelper.computeCartTotals([
        product(price: 120, discountType: 'percentage', discountValue: 15),
      ]);
      expect(t['discounts'], closeTo(18.0, 1e-6));
      expect(t['tax'], closeTo(7.65, 1e-6));
      expect(t['grandTotal'], closeTo(109.65, 1e-6));
    });

    test('cart discount applies when min spend is met', () {
      final t = ProductPricingHelper.computeCartTotals([
        product(price: 100, quantity: 2),
        discount(value: 20, minSpend: 50),
      ]);
      expect(t['discounts'], closeTo(20.0, 1e-6));
      expect(t['tax'], closeTo(13.5, 1e-6));
      expect(t['grandTotal'], closeTo(193.5, 1e-6));
    });

    test('cart discount is ignored when min spend is not met', () {
      final t = ProductPricingHelper.computeCartTotals([
        product(price: 30),
        discount(value: 20, minSpend: 50),
      ]);
      expect(t['discounts'], closeTo(0.0, 1e-6));
      expect(t['grandTotal'], closeTo(32.25, 1e-6));
    });

    test('inactive discount is ignored', () {
      final t = ProductPricingHelper.computeCartTotals([
        product(price: 100, quantity: 2),
        discount(value: 20, isActive: false),
      ]);
      expect(t['discounts'], closeTo(0.0, 1e-6));
      expect(t['grandTotal'], closeTo(215.0, 1e-6));
    });

    test('percentage cart discount applies after line discounts', () {
      final t = ProductPricingHelper.computeCartTotals([
        product(price: 120, discountType: 'percentage', discountValue: 15),
        discount(value: 10, discountType: 'percentages'),
      ]);
      expect(t['discounts'], closeTo(28.2, 1e-6));
      expect(t['tax'], closeTo(6.885, 1e-6));
      expect(t['grandTotal'], closeTo(98.685, 1e-6));
    });

    test('discount can never push the total below zero', () {
      final t = ProductPricingHelper.computeCartTotals([
        product(price: 10),
        discount(value: 50),
      ]);
      expect(t['discounts'], closeTo(10.0, 1e-6));
      expect(t['grandTotal'], closeTo(0.0, 1e-6));
    });

    test('items that are not selected are left out', () {
      final t = ProductPricingHelper.computeCartTotals([
        product(price: 100, isSelected: false),
      ]);
      expect(t['subtotal'], closeTo(0.0, 1e-6));
      expect(t['grandTotal'], closeTo(0.0, 1e-6));
    });
  });

  group('discount expiry', () {
    final DateTime now = DateTime(2026, 11, 29, 12);

    test('calendar discount is valid through the end of its expiry day', () {
      expect(
        ProductPricingHelper.isDiscountExpired(
          discount(value: 5, expiryType: 'calendar', expiryDate: '2026-11-29'),
          now: now,
        ),
        isFalse,
      );
      expect(
        ProductPricingHelper.isDiscountExpired(
          discount(value: 5, expiryType: 'calendar', expiryDate: '2026-11-28'),
          now: now,
        ),
        isTrue,
      );
    });

    test('limited discount expires when no uses remain', () {
      expect(
        ProductPricingHelper.isDiscountExpired(
          discount(value: 5, expiryType: 'limited', remainingUses: 0),
        ),
        isTrue,
      );
      expect(
        ProductPricingHelper.isDiscountExpired(
          discount(value: 5, expiryType: 'limited', remainingUses: 1),
        ),
        isFalse,
      );
    });
  });

  group('parsing helpers', () {
    test('toDouble strips currency symbols and separators', () {
      expect(ProductPricingHelper.toDouble('£1,234.50'), 1234.5);
      expect(ProductPricingHelper.toDouble(null, 3.0), 3.0);
    });

    test('toInt falls back when the value is not a number', () {
      expect(ProductPricingHelper.toInt('x', 7), 7);
      expect(ProductPricingHelper.toInt('12'), 12);
    });

    test('safeQuantity never returns less than 1', () {
      expect(ProductPricingHelper.safeQuantity({'quantity': 0}), 1);
      expect(ProductPricingHelper.safeQuantity({'quantity': 4}), 4);
    });
  });
}
