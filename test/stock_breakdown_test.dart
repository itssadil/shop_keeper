// Products screen: the stock card shows the total cost (cost price ×
// units); tapping it opens the breakdown (units, products, cost, selling
// price and discounts without members-only ones). Today's Sales → stock
// card → Low Stock on every width, light and dark.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/screens/products_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/stock/stock_value.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

Map<String, dynamic> item(
  String name,
  String code, {
  Object? price,
  Object? cost = 0,
  Object? stock,
  String? discountType,
  Object? discountValue,
  bool membersOnly = false,
}) => {
  'type': 'product',
  'name': name,
  'barcode': code,
  'price': price,
  'ogPrice': cost,
  'stock': ?stock,
  'quantity': 1,
  'discountType': ?discountType,
  'discountValue': ?discountValue,
  if (membersOnly) 'membersOnly': true,
};

/// In stock: Tea 10 × £2.50 (cost £1, 10% off), Soap 4 × £1.25 (cost
/// £0.50, £0.25 off), Mug 2 × £8 (cost £5, 50% off, members only), Card
/// 5 × £3 (cost £2, free item promo), Bag 3 with no price or cost. Out of
/// stock: Rice (cost £6, 10% off).
List<Map<String, dynamic>> shop() => [
  item(
    'Tea',
    'T1',
    price: 2.5,
    cost: 1,
    stock: 10,
    discountType: 'percentages',
    discountValue: 10,
  ),
  item(
    'Soap',
    'S1',
    price: 1.25,
    cost: 0.5,
    stock: 4,
    discountType: 'amount',
    discountValue: 0.25,
  ),
  item(
    'Mug',
    'M1',
    price: 8,
    cost: 5,
    stock: 2,
    discountType: 'percentages',
    discountValue: 50,
    membersOnly: true,
  ),
  item(
    'Card',
    'C1',
    price: 3,
    cost: 2,
    stock: 5,
    discountType: 'free item',
    discountValue: 1,
  ),
  item('Bag', 'B1', price: '', cost: '', stock: 3),
  item(
    'Rice',
    'R1',
    price: 9,
    cost: 6,
    stock: 0,
    discountType: 'percentages',
    discountValue: 10,
  ),
];

Finder k(String key) => find.byKey(Key(key));
String textOf(WidgetTester tester, String key) =>
    tester.widget<Text>(k(key)).data!;

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(setupComplete: true);
    Currencies.selectByCode('GBP');
    ProductCategories.load(null);
    Products.products.clear();
  });
  tearDown(Products.products.clear);

  group('StockValue totals', () {
    test('cost, selling price and non-member discounts', () {
      final StockValue v = StockValue.of(shop());
      expect(v.units, 24); // 10 + 4 + 2 + 5 + 3
      expect(v.products, 5);
      expect(v.cost, 32); // 10 × 1 + 4 × 0.50 + 2 × 5 + 5 × 2 (+ Bag: none)
      expect(v.uncosted, 1, reason: 'Bag has no cost price');
      expect(v.retail, 61); // 25 + 5 + 16 + 15
      // Tea 0.25 × 10 + Soap 0.25 × 4; the members-only Mug, the free-item
      // Card and the out-of-stock Rice add nothing.
      expect(v.discounts, 3.5);
    });

    test('blank, text and NaN prices and costs count as 0', () {
      final StockValue v = StockValue.of([
        item('A', 'A1', price: null, cost: null, stock: 2),
        item('B', 'B1', price: 'abc', cost: 'abc', stock: 1),
        item('C', 'C1', price: double.nan, cost: double.nan, stock: 1),
        item('D', 'D1', price: '1.10', cost: '0.55', stock: '2'),
      ]);
      expect(v.cost, 1.1);
      expect(v.retail, 2.2);
      expect(v.discounts, 0);
      expect(v.units, 6);
      expect(StockValue.money(double.nan), '£0.00');
      expect(StockValue.money(double.infinity), '£0.00');
    });

    test('in the store currency', () {
      Currencies.selectByCode('BDT');
      expect(StockValue.money(14.75), '${Currencies.selectedSymbol}14.75');
      expect(StockValue.count(1, 'unit'), '1 unit');
      expect(StockValue.count(0, 'product'), '0 products');
    });
  });

  group('Products screen', () {
    Future<void> pump(
      WidgetTester tester, {
      Size size = const Size(1280, 1400),
      bool dark = false,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? AppTheme.dark() : AppTheme.light(),
          home: const Scaffold(body: ProductsScreen()),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openBreakdown(WidgetTester tester) async {
      await tester.tap(k('stock-value'));
      await tester.pumpAndSettle();
    }

    testWidgets('the card shows the total cost', (tester) async {
      Products.products.addAll(shop());
      await pump(tester);
      expect(find.text('Total cost'), findsOneWidget);
      expect(textOf(tester, 'stock-value-cost'), '£32.00');
      expect(textOf(tester, 'stock-value-detail'), '24 units · 5 products');
      expect(k('stock-breakdown'), findsNothing);
    });

    testWidgets('tap: all five totals', (tester) async {
      Products.products.addAll(shop());
      await pump(tester);
      await openBreakdown(tester);
      expect(k('stock-breakdown'), findsOneWidget);
      final Map<String, (String, String)> expected = {
        'units': ('Total units', '24'),
        'products': ('Total products', '5'),
        'cost': ('Total cost', '£32.00'),
        'selling-price': ('Total selling price', '£61.00'),
        'discounts': ('Total discounts price (excluding membership)', '£3.50'),
      };
      double lastTop = -1;
      for (final MapEntry(:key, value: (label, shown)) in expected.entries) {
        final Finder row = k('stock-breakdown-$key');
        expect(row, findsOneWidget);
        expect(
          find.descendant(of: row, matching: find.text(label)),
          findsOneWidget,
        );
        expect(textOf(tester, 'stock-breakdown-$key-value'), shown);
        // In the order listed.
        final double top = tester.getRect(row).top;
        expect(top, greaterThan(lastTop));
        lastTop = top;
      }
    });

    testWidgets('empty store: zeros, no NaN', (tester) async {
      await pump(tester);
      expect(textOf(tester, 'stock-value-cost'), '£0.00');
      await openBreakdown(tester);
      for (final String key in ['cost', 'selling-price', 'discounts']) {
        expect(textOf(tester, 'stock-breakdown-$key-value'), '£0.00');
      }
      expect(textOf(tester, 'stock-breakdown-units-value'), '0');
      expect(textOf(tester, 'stock-breakdown-products-value'), '0');
      expect(find.textContaining('NaN'), findsNothing);
    });

    for (final (String name, double width, bool dark) in [
      ('320 px', 320, false),
      ('320 px dark', 320, true),
      ('360 px', 360, false),
      ('360 px dark', 360, true),
      ('390 px', 390, false),
      ('412 px dark', 412, true),
      ('768 px', 768, false),
      ('1280 px', 1280, false),
      ('1280 px dark', 1280, true),
    ]) {
      testWidgets('$name: Today\'s Sales → stock → Low Stock; sheet fits', (
        tester,
      ) async {
        Products.products.addAll([
          ...shop(),
          item('Gold bar', 'GB', price: 98765432.1, cost: 90000000, stock: 999),
        ]);
        await pump(tester, size: Size(width, 1000), dark: dark);
        expect(tester.takeException(), isNull);
        final Rect sales = tester.getRect(k('summary-sales'));
        final Rect stock = tester.getRect(k('stock-value'));
        final Rect low = tester.getRect(k('summary-low-stock'));
        // One row on every width, phones too: same top and centre line.
        expect(find.byType(StockValueCard), findsOneWidget);
        expect(stock.left, greaterThan(sales.right));
        expect(low.left, greaterThan(stock.right));
        for (final Rect r in [stock, low]) {
          expect(r.top, closeTo(sales.top, 0.5));
          expect(r.center.dy, closeTo(sales.center.dy, 0.5));
          expect(r.width, closeTo(sales.width, 0.5));
        }
        for (final Rect r in [sales, stock, low]) {
          expect(r.right, lessThanOrEqualTo(width));
        }

        await openBreakdown(tester);
        expect(tester.takeException(), isNull);
        expect(textOf(tester, 'stock-breakdown-cost-value'), '£89910000032.00');
        for (final String label in [
          'Total units',
          'Total products',
          'Total cost',
          'Total selling price',
          'Total discounts price (excluding membership)',
        ]) {
          expect(
            find.descendant(
              of: k('stock-breakdown'),
              matching: find.text(label),
            ),
            findsOneWidget,
          );
        }
        for (final String key in [
          'units',
          'products',
          'cost',
          'selling-price',
          'discounts',
        ]) {
          final Rect row = tester.getRect(k('stock-breakdown-$key'));
          expect(row.right, lessThanOrEqualTo(width));
          expect(
            tester
                .getRect(
                  find.ancestor(
                    of: k('stock-breakdown-$key-value'),
                    matching: find.byType(FittedBox),
                  ),
                )
                .right,
            closeTo(row.right, 0.5),
            reason: 'amounts line up on the right',
          );
        }
      });
    }
  });
}
