// Large catalogues: Products and the Sell catalogue show 25 products at a
// time and load 25 more as they scroll; search, barcode scans and the
// store's totals still use every product.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cart/catalog_grid.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/products/products_grid.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/screens/products_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/stock/stock_value.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/incremental_pager.dart';
import 'package:shopkeeper/widgets/product_list_tile_card.dart';

String code(int i) => 'B${i.toString().padLeft(3, '0')}';
String name(int i) => 'Item ${i.toString().padLeft(3, '0')}';

/// [n] products, "Item 000"… by name; the last 10 have 3 left (low stock),
/// the rest 20. All £10.
List<Map<String, dynamic>> catalogue(int n) => [
  for (int i = 0; i < n; i++)
    {
      'type': 'product',
      'name': name(i),
      'barcode': code(i),
      'ogPrice': 4,
      'price': 10,
      'discountType': 'amount',
      'discountValue': 0,
      'stock': i >= n - 10 ? 3 : 20,
      'isSelected': false,
      'quantity': 1,
    },
];

Finder k(String key) => find.byKey(Key(key));

int shownBy(WidgetTester tester, String pagerKey) =>
    tester.state<IncrementalPagerState>(k(pagerKey)).shown;

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> pump(
  WidgetTester tester,
  Widget screen, {
  Size size = const Size(800, 1400),
  bool dark = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.dark() : AppTheme.light(),
      home: Scaffold(body: screen),
    ),
  );
  await settle(tester);
}

/// Scrolls the scroll view holding [inside] down until [pagerKey] shows
/// at least [atLeast] items (or [maxDrags] drags).
Future<void> scrollUntil(
  WidgetTester tester,
  Finder inside,
  String pagerKey,
  int atLeast, {
  int maxDrags = 30,
}) async {
  for (int i = 0; i < maxDrags; i++) {
    if (shownBy(tester, pagerKey) >= atLeast) return;
    await tester.drag(inside, const Offset(0, -600), warnIfMissed: false);
    await settle(tester);
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
      name: 'Tiny Toes',
      receiptPrefix: 'TS',
      taxPercent: 0,
      taxIncluded: true,
      setupComplete: true,
    );
    Currencies.selectByCode('GBP');
    PaymentMethods.reset();
    ProductCategories.load(null);
    Products.products
      ..clear()
      ..addAll(catalogue(100));
    Discounts.discounts.clear();
    History.historyNotifier.value = [];
    Cart.cart.clear();
    Cart.defaultDiscountApplied = false;
  });

  group('IncrementalPager', () {
    Widget list(int total, {Object? reset}) => ListView(
      children: [
        IncrementalPager(
          key: const Key('p'),
          total: total,
          resetKey: reset,
          builder: (context, shown) => Column(
            children: [
              for (int i = 0; i < shown; i++)
                SizedBox(height: 100, child: Text('row $i')),
            ],
          ),
        ),
      ],
    );

    testWidgets('25 first, 25 more near the end, then the rest', (
      tester,
    ) async {
      await pump(tester, list(60), size: const Size(400, 800));
      expect(shownBy(tester, 'p'), 25);
      expect(find.text('Showing 25 of 60'), findsOneWidget);
      await scrollUntil(tester, find.byType(ListView), 'p', 50);
      expect(shownBy(tester, 'p'), greaterThanOrEqualTo(50));
      await scrollUntil(tester, find.byType(ListView), 'p', 60);
      expect(shownBy(tester, 'p'), 60);
      expect(k('pager-footer'), findsNothing, reason: 'all shown');
    });

    testWidgets('fewer than 25: all of them, no footer', (tester) async {
      await pump(tester, list(7), size: const Size(400, 800));
      expect(shownBy(tester, 'p'), 7);
      expect(k('pager-more'), findsNothing);
    });

    testWidgets('Show more, and a new reset key goes back to 25', (
      tester,
    ) async {
      await pump(tester, list(80, reset: 'a'), size: const Size(400, 800));
      await tester.ensureVisible(k('pager-more'));
      await tester.pump();
      await tester.tap(k('pager-more'));
      await settle(tester);
      expect(shownBy(tester, 'p'), greaterThanOrEqualTo(50));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: list(80, reset: 'b')),
        ),
      );
      await tester.pump();
      expect(shownBy(tester, 'p'), 25);
    });

    testWidgets('a tall window keeps loading until it is filled', (
      tester,
    ) async {
      // 25 rows of 100 px don't reach the bottom of a 4,000 px window.
      await pump(tester, list(200), size: const Size(400, 4000));
      expect(shownBy(tester, 'p'), greaterThan(25));
      expect(shownBy(tester, 'p'), lessThan(200));
    });
  });

  group('Products screen', () {
    testWidgets('25 cards first, more on scroll; totals use all 100', (
      tester,
    ) async {
      await pump(tester, const ProductsScreen());
      expect(shownBy(tester, 'products-pager'), 25);
      expect(find.byType(ProductManageCard), findsNWidgets(25));
      expect(find.text('Showing 25 of 100'), findsOneWidget);
      expect(find.textContaining('(100)'), findsWidgets);

      // Stock value and low stock count every product, not the 25 shown.
      expect(
        tester.widget<Text>(k('stock-value-retail')).data,
        StockValue.money(90 * 20 * 10 + 10 * 3 * 10),
      );
      expect(
        tester.widget<Text>(k('stock-value-detail')).data,
        contains('1830 units · 100 products'),
      );
      expect(
        find.descendant(
          of: k('summary-low-stock'),
          matching: find.text('10 Items'),
        ),
        findsOneWidget,
        reason: 'the low-stock products are #91–#100, none of them shown',
      );

      await scrollUntil(
        tester,
        find.byType(ListView).first,
        'products-pager',
        50,
      );
      expect(shownBy(tester, 'products-pager'), greaterThanOrEqualTo(50));
      await scrollUntil(
        tester,
        find.byType(ListView).first,
        'products-pager',
        100,
      );
      expect(shownBy(tester, 'products-pager'), 100);
      expect(find.byType(ProductManageCard), findsNWidgets(100));
    });

    testWidgets('low stock list finds products past the first 25', (
      tester,
    ) async {
      await pump(tester, const ProductsScreen());
      await tester.tap(k('summary-low-stock'));
      await settle(tester);
      for (int i = 90; i < 100; i++) {
        expect(find.text(name(i)), findsOneWidget);
      }
    });

    testWidgets('search looks through all 100 and pages the matches', (
      tester,
    ) async {
      await pump(tester, const ProductsScreen());
      await tester.tap(find.text('Search'));
      await settle(tester);
      expect(
        shownBy(tester, 'show-products-pager'),
        25,
        reason: 'everything matches an empty search',
      );
      await tester.enterText(find.byType(TextField).last, 'item 09');
      await settle(tester);
      expect(shownBy(tester, 'show-products-pager'), 10);
      expect(find.text(name(97)), findsOneWidget);
      // A barcode far down the list.
      await tester.enterText(find.byType(TextField).last, code(88));
      await settle(tester);
      expect(find.byType(ProductListTileCard), findsOneWidget);
      expect(find.text(name(88)), findsOneWidget);
      // Many matches: back to 25.
      await tester.enterText(find.byType(TextField).last, 'item');
      await settle(tester);
      expect(shownBy(tester, 'show-products-pager'), 25);
      expect(
        find.descendant(
          of: k('show-products-pager'),
          matching: find.text('Showing 25 of 100'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a new category goes back to 25', (tester) async {
      ProductCategories.load(null);
      ProductCategories.adoptLegacy(['Cups']);
      for (final Map p in Products.products) {
        ProductCategories.set(p, ['Cups']);
      }
      await pump(tester, const ProductsScreen());
      await tester.ensureVisible(k('products-page-more'));
      await tester.pump();
      await tester.tap(k('products-page-more'));
      await settle(tester);
      expect(shownBy(tester, 'products-pager'), greaterThanOrEqualTo(50));
      await tester.ensureVisible(k('category-filter-Cups'));
      await tester.pump();
      await tester.tap(k('category-filter-Cups'));
      await settle(tester);
      expect(shownBy(tester, 'products-pager'), 25);
      // Scrolling again loads the next 25 of the new filter.
      await scrollUntil(
        tester,
        find.byType(ListView).first,
        'products-pager',
        50,
      );
      expect(shownBy(tester, 'products-pager'), greaterThanOrEqualTo(50));
    });

    for (final (String label, double width, bool dark) in [
      ('320 px', 320, false),
      ('360 px', 360, false),
      ('320 px dark', 320, true),
      ('360 px dark', 360, true),
      ('desktop dark', 1280, true),
    ]) {
      testWidgets('$label: no overflow, footer fits', (tester) async {
        await pump(
          tester,
          const ProductsScreen(),
          size: Size(width, 800),
          dark: dark,
        );
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(k('products-page-footer'));
        await tester.pump();
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(k('products-page-more')).right,
          lessThanOrEqualTo(width),
        );
        await tester.tap(k('products-page-more'));
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(shownBy(tester, 'products-pager'), greaterThanOrEqualTo(50));
      });
    }
  });

  group('Sell catalogue', () {
    const Size wide = Size(1280, 800);

    testWidgets('25 cards first, more as the pane scrolls', (tester) async {
      await pump(tester, const HomeScreen(), size: wide);
      expect(shownBy(tester, 'catalog-pager'), 25);
      expect(k('catalog-card-${code(24)}'), findsOneWidget);
      expect(k('catalog-card-${code(25)}'), findsNothing);
      await scrollUntil(tester, k('sell-catalog-pane'), 'catalog-pager', 50);
      expect(shownBy(tester, 'catalog-pager'), greaterThanOrEqualTo(50));
    });

    testWidgets('search filters all 100, pages matches, resets to 25', (
      tester,
    ) async {
      await pump(tester, const HomeScreen(), size: wide);
      await scrollUntil(tester, k('sell-catalog-pane'), 'catalog-pager', 50);
      await tester.drag(k('sell-catalog-pane'), const Offset(0, 5000));
      await settle(tester);

      await tester.enterText(find.byType(TextField).first, 'item 0');
      await settle(tester);
      expect(
        shownBy(tester, 'catalog-pager'),
        25,
        reason: 'a new search starts at 25 again',
      );
      expect(find.text('Showing 25 of 100'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'item 093');
      await settle(tester);
      expect(k('catalog-card-${code(93)}'), findsOneWidget);
      expect(k('catalog-pager-footer'), findsNothing);
      expect(
        CatalogGrid.matching(
          List<Map>.from(Products.products),
          code(71),
        ).single['name'],
        name(71),
      );
    });

    testWidgets('scanning a barcode past #25 adds it to the cart', (
      tester,
    ) async {
      await pump(tester, const HomeScreen(), size: wide);
      expect(k('catalog-card-${code(99)}'), findsNothing);
      await tester.enterText(find.byType(TextField).first, code(99));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      final Map line = Cart.cart.single as Map;
      expect(line['barcode'], code(99));
      expect(line['name'], name(99));
    });

    testWidgets('no search match says so', (tester) async {
      await pump(tester, const HomeScreen(), size: wide);
      await tester.enterText(find.byType(TextField).first, 'zzz');
      await settle(tester);
      expect(find.text('No products match "zzz"'), findsOneWidget);
    });

    for (final bool dark in [false, true]) {
      testWidgets('desktop ${dark ? 'dark' : 'light'}: no overflow', (
        tester,
      ) async {
        await pump(tester, const HomeScreen(), size: wide, dark: dark);
        expect(tester.takeException(), isNull);
        await scrollUntil(tester, k('sell-catalog-pane'), 'catalog-pager', 50);
        expect(tester.takeException(), isNull);
      });
    }

    for (final (String label, double width, bool dark) in [
      ('320 px', 320, false),
      ('360 px', 360, false),
      ('320 px dark', 320, true),
      ('360 px dark', 360, true),
    ]) {
      testWidgets('$label phone Sell: no overflow with 100 products', (
        tester,
      ) async {
        await pump(
          tester,
          const HomeScreen(),
          size: Size(width, 800),
          dark: dark,
        );
        expect(tester.takeException(), isNull);
        await tester.enterText(find.byType(TextField).first, 'item');
        await settle(tester);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
