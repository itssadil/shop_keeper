import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/stock_helper.dart';

List<Map<String, dynamic>> _catalog() => [
  {'name': 'Rice Cooker', 'barcode': 'RC', 'stock': 10},
  {'name': 'Cream', 'barcode': 'CR', 'stock': 3},
];

int _stock(List p, String code) =>
    (p.firstWhere((x) => x['barcode'] == code) as Map)['stock'] as int;

/// Buy 2 rice cookers, get 1 cream free.
Map<String, dynamic> _riceCookerLine(int qty) => {
  'name': 'Rice Cooker',
  'barcode': 'RC',
  'price': 120.0,
  'quantity': qty,
  'discountType': 'free item',
  'freeCount': 2,
  'freeProductName': 'Cream',
  'freeProductQty': 1,
};

void main() {
  group('Buy X get Y free stock', () {
    test('free units per quantity bought', () {
      expect(StockHelper.freeUnits(_riceCookerLine(1), 1), 0);
      expect(StockHelper.freeUnits(_riceCookerLine(2), 2), 1);
      expect(StockHelper.freeUnits(_riceCookerLine(5), 5), 2);
    });

    test('checkout takes the free item off the shelf too', () {
      final products = _catalog();
      StockHelper.apply(
        StockHelper.deductMoves([_riceCookerLine(4)]),
        products: products,
      );
      expect(_stock(products, 'RC'), 6);
      expect(_stock(products, 'CR'), 1); // 2 free creams
    });

    test('not enough free items is reported as a shortage', () {
      final products = _catalog();
      final problems = StockHelper.shortages(
        StockHelper.deductMoves([_riceCookerLine(8)]), // needs 4 creams
        products: products,
      );
      expect(problems.single, contains('Cream'));
    });

    test('partial return gives back only the free items no longer earned', () {
      // Bought 4 (2 free), returns 1 → keeps 3 (1 free) → 1 cream back.
      final moves = StockHelper.freeItemDelta(_riceCookerLine(4), 4, 3);
      expect(moves.single.delta, 1);
      // Returning 1 of 5 (2 free → 2 free) gives back none.
      expect(StockHelper.freeItemDelta(_riceCookerLine(5), 5, 4), isEmpty);
    });

    test('void restores products and free items', () {
      final products = _catalog();
      StockHelper.apply(
        StockHelper.restoreMoves([_riceCookerLine(2)]),
        products: products,
      );
      expect(_stock(products, 'RC'), 12);
      expect(_stock(products, 'CR'), 4);
    });
  });

  group('Cart discount lost on partial return', () {
    Map<String, dynamic> item(String name, double price, int qty) => {
      'name': name,
      'barcode': name,
      'price': price,
      'quantity': qty,
      'discountType': 'amount',
      'discountValue': 0,
    };
    final Map<String, dynamic> over50 = {
      'type': 'discount',
      'name': '£20 off over £50',
      'barcode': 'd20',
      'discountType': 'amount',
      'discountValue': 20.0,
      'minSpend': 50.0,
      'isSelected': true,
    };

    test('keeping enough items keeps the discount', () {
      final lost = ProductPricingHelper.lostCartDiscounts(
        allLines: [item('A', 40, 1), item('B', 30, 1), over50],
        keptLines: [item('A', 40, 1), item('B', 30, 1)],
        taxRate: 0.2,
      );
      expect(lost, isEmpty);
    });

    test('dropping below the minimum takes back its share plus tax', () {
      // £70 basket, £20 off. Customer returns B (£30) and keeps A (£40):
      // A's share of the discount = 20 × 40/70 = 11.43, plus 20% tax.
      final lost = ProductPricingHelper.lostCartDiscounts(
        allLines: [item('A', 40, 1), item('B', 30, 1), over50],
        keptLines: [item('A', 40, 1)],
        taxRate: 0.2,
      );
      expect(lost.single['name'], '£20 off over £50');
      expect(lost.single['clawback'], closeTo(13.71, 0.01));
    });

    test('discounts without a minimum spend are never taken back', () {
      final lost = ProductPricingHelper.lostCartDiscounts(
        allLines: [
          item('A', 40, 1),
          item('B', 30, 1),
          {...over50, 'minSpend': 0.0},
        ],
        keptLines: [item('A', 40, 1)],
        taxRate: 0.2,
      );
      expect(lost, isEmpty);
    });
  });
}
