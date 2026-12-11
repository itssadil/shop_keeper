// Products screen: the stock on hand, across every product. The card shows
// the total cost (cost price × units); tapping it opens the breakdown.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/screens/products_screen.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/stock/stock_value.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

Map<String, dynamic> item(
  String name,
  String code, {
  required double price,
  double cost = 0,
  Object? stock,
  List<String>? categories,
}) => {
  'type': 'product',
  'name': name,
  'barcode': code,
  'price': price,
  'ogPrice': cost,
  'stock': ?stock,
  'quantity': 1,
  'categories': ?categories,
};

/// Tea 10 × £2.50 (cost £1), Soap 4 × £1.25 (cost £0.50), Rice none left,
/// Salt −3 (oversold), Gift no stock tracking, a discount row.
List<Map<String, dynamic>> shop() => [
  item('Tea', 'T1', price: 2.5, cost: 1, stock: 10, categories: ['Drinks']),
  item('Soap', 'S1', price: 1.25, cost: 0.5, stock: 4),
  item('Rice', 'R1', price: 9, cost: 6, stock: 0),
  item('Salt', 'X1', price: 1, cost: 0.4, stock: -3),
  item('Gift', 'G1', price: 5, cost: 2),
  {
    'type': 'discount',
    'name': '10% off',
    'barcode': 'd-000000000001',
    'price': 0,
    'stock': 50,
    'discountType': 'percentages',
    'discountValue': 10,
  },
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

  group('StockValue.of', () {
    test('units in stock × selling price and × cost price', () {
      final StockValue v = StockValue.of(shop());
      expect(v.retail, 30); // 10 × 2.50 + 4 × 1.25
      expect(v.cost, 12); // 10 × 1.00 + 4 × 0.50
      expect(v.units, 14);
      expect(v.products, 2);
      expect(v.uncosted, 0);
    });

    test(
      'negative, zero and untracked stock and discount rows add nothing',
      () {
        expect(
          StockValue.of([
            item('Salt', 'X1', price: 1, cost: 0.4, stock: -3),
            item('Rice', 'R1', price: 9, stock: 0),
            item('Gift', 'G1', price: 5),
          ]).retail,
          0,
        );
        expect(StockValue.of(const []).retail, 0);
        expect(StockValue.of(const []).units, 0);
      },
    );

    test('stock saved as text counts; cent rounding is clean', () {
      final StockValue v = StockValue.of([
        item('Pen', 'P1', price: 0.1, cost: 0.07, stock: '3'),
        item('Ink', 'I1', price: 0.2, stock: 1),
      ]);
      expect(v.retail, 0.5); // not 0.5000000001
      expect(v.cost, 0.21);
      expect(v.uncosted, 1, reason: 'Ink has no cost price');
    });

    test('in the store currency', () {
      expect(StockValue.money(1234.5), '£1234.50');
      Currencies.selectByCode('USD');
      expect(StockValue.money(30), r'$30.00');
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

    testWidgets('shows the value, at cost and the units', (tester) async {
      Products.products.addAll(shop());
      await pump(tester);
      expect(k('stock-value'), findsOneWidget);
      expect(textOf(tester, 'stock-value-cost'), '£12.00');
      final String detail = textOf(tester, 'stock-value-detail');

      expect(detail, contains('14 units'));
      expect(detail, contains('2 products'));
      expect(find.text('Total cost'), findsOneWidget);
      // Above the product grid.
      expect(
        tester.getRect(k('stock-value')).bottom,
        lessThan(tester.getRect(k('products-catalog')).top),
      );
    });

    // Today's Sales → Stock value → Low Stock: one row of equal cards on
    // every width (compact below 600 px, 6 px apart; 10 px above), both
    // themes, no overflow, and only one stock card.
    for (final (String name, double width, bool dark) in [
      ('320 px', 320, false),
      ('320 px dark', 320, true),
      ('360 px', 360, false),
      ('360 px dark', 360, true),
      ('390 px', 390, false),
      ('412 px dark', 412, true),
      ('600 px', 600, false),
      ('768 px', 768, false),
      ('1280 px', 1280, false),
      ('1280 px dark', 1280, true),
    ]) {
      testWidgets('$name: Today\'s Sales, Stock value, Low Stock in a row', (
        tester,
      ) async {
        Products.products.addAll(shop());
        await pump(tester, size: Size(width, 1400), dark: dark);
        expect(tester.takeException(), isNull);
        expect(find.byType(StockValueCard), findsOneWidget);
        expect(k('stock-value'), findsOneWidget);
        final Rect sales = tester.getRect(k('summary-sales'));
        final Rect value = tester.getRect(k('stock-value'));
        final Rect low = tester.getRect(k('summary-low-stock'));
        expect(find.text("Today's Sales"), findsOneWidget);
        expect(find.text('Total cost'), findsOneWidget);
        expect(find.text('Low Stock Alert'), findsOneWidget);
        final double gap = width - 32 < 600 ? 6 : 10;
        // One row, left to right, the same size, [gap] apart.
        expect(value.left, closeTo(sales.right + gap, 0.5));
        expect(low.left, closeTo(value.right + gap, 0.5));
        expect(value.top, closeTo(sales.top, 0.5));
        expect(low.top, closeTo(sales.top, 0.5));
        expect(value.center.dy, closeTo(sales.center.dy, 0.5));
        expect(low.center.dy, closeTo(sales.center.dy, 0.5));
        expect(value.height, closeTo(sales.height, 0.5));
        expect(low.height, closeTo(sales.height, 0.5));
        expect(value.width, closeTo(sales.width, 0.5));
        expect(low.width, closeTo(sales.width, 0.5));
        // Inside the 16 px page margins; above the buttons and the grid.
        for (final Rect r in [sales, value, low]) {
          expect(r.left, greaterThanOrEqualTo(16 - 0.5));
          expect(r.right, lessThanOrEqualTo(width - 16 + 0.5));
          expect(r.bottom, lessThan(tester.getRect(k('products-catalog')).top));
        }
        // The amounts stay inside their cards.
        for (final (String amount, Rect card) in [
          ('stock-value-cost', value),
          ('summary-low-stock-count', low),
        ]) {
          final Rect box = tester.getRect(
            find.ancestor(of: k(amount), matching: find.byType(FittedBox)),
          );
          expect(box.left, greaterThanOrEqualTo(card.left));
          expect(box.right, lessThanOrEqualTo(card.right));
        }
      });
    }
    testWidgets('the whole stock, whatever category is chosen', (tester) async {
      await tester.runAsync(() => ProductCategories.add('Drinks'));
      Products.products.addAll(shop());
      await pump(tester);
      await tester.tap(k('category-filter-Drinks'));
      await tester.pumpAndSettle();
      expect(textOf(tester, 'stock-value-cost'), '£12.00');
    });

    testWidgets('no products: £0.00, no cost line', (tester) async {
      await pump(tester);
      expect(textOf(tester, 'stock-value-cost'), '£0.00');
      expect(textOf(tester, 'stock-value-detail'), '0 units · 0 products');
    });

    testWidgets('updates when stock changes and when a product is deleted', (
      tester,
    ) async {
      Products.products.addAll(shop());
      await pump(tester);
      expect(textOf(tester, 'stock-value-cost'), '£12.00');

      // Another till sold 4 teas (synced in).
      Products.products.first['stock'] = 6;
      AppData.instance.remoteChanges.value++;
      await tester.pumpAndSettle();
      expect(textOf(tester, 'stock-value-detail'), contains('10 units'));
      expect(textOf(tester, 'stock-value-cost'), '£8.00'); // 6 × £1 + 4 × £0.50

      // Deleted here: Soap.
      await tester.ensureVisible(k('product-card-menu-S1'));
      await tester.tap(k('product-card-menu-S1'));
      await tester.pumpAndSettle();
      await tester.tap(k('product-action-delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(textOf(tester, 'stock-value-cost'), '£6.00');
      expect(textOf(tester, 'stock-value-detail'), contains('6 units'));
    });

    for (final (String name, double width, bool dark) in [
      ('320 px', 320, false),
      ('360 px', 360, false),
      ('320 px dark', 320, true),
    ]) {
      testWidgets('$name: a large value fits without overflow', (tester) async {
        Products.products.addAll([
          item('Gold bar', 'GB', price: 98765.43, cost: 90000, stock: 999),
          item('Ink', 'I1', price: 3, stock: 7),
        ]);
        await pump(tester, size: Size(width, 1400), dark: dark);
        expect(tester.takeException(), isNull);
        expect(textOf(tester, 'stock-value-cost'), '£89910000.00');
        final Rect card = tester.getRect(k('stock-value'));
        expect(card.right, lessThanOrEqualTo(width));
        // The amount is drawn inside the card (scaled down if needed).
        final Rect amount = tester.getRect(
          find.ancestor(
            of: k('stock-value-cost'),
            matching: find.byType(FittedBox),
          ),
        );
        expect(amount.right, lessThanOrEqualTo(card.right));
        expect(
          textOf(tester, 'stock-value-detail'),
          '1006 units\n2 products',
        );
      });
    }
  });
}
