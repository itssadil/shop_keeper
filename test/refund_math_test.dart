import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

const String paidKey = ProductPricingHelper.paidUnitPriceKey;
const String taxKey = ProductPricingHelper.paidUnitTaxKey;

Map<String, dynamic> _product(String name, double price, int qty) => {
  'type': 'product',
  'name': name,
  'barcode': name,
  'price': price,
  'discountType': 'amount',
  'discountValue': 0,
  'quantity': qty,
  'isSelected': true,
};

Map<String, dynamic> _cartDiscount(double amount) => {
  'type': 'discount',
  'name': 'Discount',
  'barcode': 'disc',
  'discountType': 'amount',
  'discountValue': amount,
  'minSpend': 0.0,
  'isActive': true,
  'expiryType': 'manual',
  'quantity': 1,
  'isSelected': true,
};

double _sumPaid(List lines) => lines
    .where((l) => l is Map && !ProductPricingHelper.isDiscountRow(l))
    .fold(
      0.0,
      (sum, l) =>
          sum +
          ProductPricingHelper.toDouble(l[paidKey]) *
              ProductPricingHelper.safeQuantity(l),
    );

void main() {
  // These examples add tax on top of the prices.
  StoreProfileState.notifier.value = const StoreProfile(taxIncluded: false);
  // £100 of goods, £20 off the whole cart, 7.5% tax on top → £86 paid.
  final List cart = [
    _product('Shoes', 60, 1),
    _product('Socks', 20, 2),
    _cartDiscount(20),
  ];
  final Map<String, double> totals = ProductPricingHelper.computeCartTotals(
    cart,
  );

  test('checkout totals for the example cart', () {
    expect(totals['subtotal'], 100);
    expect(totals['discounts'], 20);
    expect(totals['tax'], closeTo(6, 1e-9));
    expect(totals['grandTotal'], closeTo(86, 1e-9));
  });

  group('withPaidAmounts', () {
    final List<Map<String, dynamic>> lines =
        ProductPricingHelper.withPaidAmounts(
          cart,
          grandTotal: totals['grandTotal']!,
          tax: totals['tax']!,
        );

    test('paid amounts add up to what the customer paid', () {
      expect(_sumPaid(lines), closeTo(86, 1e-9));
    });

    test('cart discount and tax are shared by line value', () {
      // Shoes are 60% of the goods → 60% of £86.
      expect(lines[0][paidKey], closeTo(51.6, 1e-9));
      expect(lines[0][taxKey], closeTo(3.6, 1e-9));
      // Each pair of socks: 20% of £86 / 2 units.
      expect(lines[1][paidKey], closeTo(17.2, 1e-9));
    });

    test('a full refund is £86, not the £100 list price', () {
      final double refund = lines
          .where((l) => !ProductPricingHelper.isDiscountRow(l))
          .fold(
            0.0,
            (s, l) =>
                s +
                ProductPricingHelper.paidUnitPrice(l) *
                    ProductPricingHelper.safeQuantity(l),
          );
      expect(ProductPricingHelper.roundMoney(refund), 86.0);
    });

    test('lines already stamped at checkout are kept as they are', () {
      final again = ProductPricingHelper.withPaidAmounts(
        lines,
        grandTotal: 999, // would change shares if it were re-allocated
        tax: 99,
      );
      expect(again[0][paidKey], lines[0][paidKey]);
    });

    test('remaining totals after returning the shoes', () {
      final List remaining = [lines[1], lines[2]];
      final Map<String, double> left = ProductPricingHelper.totalsFromPaidLines(
        remaining,
      );
      expect(left['subtotal'], 40.0);
      expect(left['grandTotal'], 34.4);
      expect(left['tax'], 2.4);
      // subtotal − discounts + tax == total
      expect(
        left['subtotal']! - left['discounts']! + left['tax']!,
        closeTo(left['grandTotal']!, 0.011),
      );
    });
  });

  group('replacement pricing', () {
    test('a new product costs today\'s price plus the sale\'s tax', () {
      final Map<String, dynamic> stamped =
          ProductPricingHelper.stampAtCurrentPrice({
            ..._product('Hat', 30, 1),
            paidKey: 1.0, // stale stamp copied from the old line
            taxKey: 0.1,
          }, taxRate: 0.075);
      expect(stamped[paidKey], closeTo(32.25, 1e-9));
      expect(stamped[taxKey], closeTo(2.25, 1e-9));
    });
  });

  group('taxRateOf', () {
    test('uses the rate saved at checkout', () {
      expect(ProductPricingHelper.taxRateOf({'taxRate': 0.2}), 0.2);
    });

    test('works it out from old sales\' totals', () {
      expect(
        ProductPricingHelper.taxRateOf({
          'subtotal': 100.0,
          'discounts': 20.0,
          'tax': 6.0,
        }),
        closeTo(0.075, 1e-9),
      );
    });

    test('falls back when nothing is known', () {
      expect(ProductPricingHelper.taxRateOf({}, fallback: 0.1), 0.1);
    });
  });
}
