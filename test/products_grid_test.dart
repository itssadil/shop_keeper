import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cart/quick_keys.dart';
import 'package:shopkeeper/products/catalog_widgets.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/products/product_image_widgets.dart';
import 'package:shopkeeper/screens/products_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/stock/stock_screen.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/add_to_cart_dialog.dart';
import 'package:shopkeeper/widgets/edit_product_dialog.dart';

/// The Products screen in the Sell screen's style: the shared category
/// strip and product cards, with management actions instead of a cart
/// stepper.

Map<String, dynamic> product(
  String name,
  String barcode, {
  double price = 50,
  String type = 'percentages',
  double discount = 0,
  int stock = 20,
  List<String>? categories,
}) => {
  'type': 'product',
  'name': name,
  'barcode': barcode,
  'price': price,
  'ogPrice': price / 2,
  'stock': stock,
  'quantity': 1,
  'isSelected': false,
  'discountType': type,
  'discountValue': discount,
  'categories': ?categories,
};

Future<void> pumpProducts(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: const Scaffold(body: ProductsScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

Finder k(String key) => find.byKey(Key(key));
String textOf(WidgetTester tester, Finder f) => tester.widget<Text>(f).data!;

/// Shows [f] (the screen is one scrolling list) and settles.
Future<void> show(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
}

Future<void> menu(WidgetTester tester, String code, String action) async {
  await show(tester, k('product-card-menu-$code'));
  await tester.tap(k('product-card-menu-$code'));
  await tester.pumpAndSettle();
  await tester.tap(k('product-action-$action'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile();
    Currencies.selectByCode('GBP');
    ProductCategories.load(null);
    Products.products
      ..clear()
      ..addAll([
        product('Tea', 'T1', discount: 10, categories: ['Drinks']),
        product(
          'Cola',
          'K1',
          type: 'amount',
          discount: 5,
          stock: 3,
          categories: ['Drinks', 'Snacks'],
        ),
        product('Crisps', 'C1', stock: 0, categories: ['Snacks']),
        product('Soap', 'S1'),
      ]);
    Cart.cart.clear();
    Discounts.discounts.clear();
  });

  group('Category strip', () {
    testWidgets('the Sell screen\'s strip: All first with counts, the '
        'active pill filled; it filters the grid', (tester) async {
      await pumpProducts(tester, const Size(1366, 1400));
      expect(find.byType(CategoryStrip), findsOneWidget);
      final List<double> xs = [
        for (final String l in ['All', 'Drinks', 'Snacks'])
          tester.getCenter(k('category-filter-$l')).dx,
      ];
      expect(xs[0], lessThan(xs[1]));
      expect(xs[1], lessThan(xs[2]));
      String count(String l) => textOf(
        tester,
        find.descendant(
          of: k('category-filter-count-$l'),
          matching: find.byType(Text),
        ),
      );
      expect(count('All'), '4');
      expect(count('Drinks'), '2');
      expect(count('Snacks'), '2');
      Color fill(String l) =>
          tester.widget<Material>(k('category-filter-$l')).color!;
      expect(fill('All'), AppPalette.light.primary);
      expect(find.text('Products (4)'), findsOneWidget);

      await tester.tap(k('category-filter-Snacks'));
      await tester.pumpAndSettle();
      expect(fill('Snacks'), AppPalette.light.primary);
      expect(fill('All'), isNot(AppPalette.light.primary));
      expect(find.text('Snacks (2)'), findsOneWidget);
      expect(k('product-card-card-C1'), findsOneWidget);
      expect(k('product-card-card-K1'), findsOneWidget);
      expect(k('product-card-card-T1'), findsNothing);
      expect(k('product-card-card-S1'), findsNothing);

      await tester.tap(k('category-filter-All'));
      await tester.pumpAndSettle();
      expect(k('product-card-card-T1'), findsOneWidget);
      expect(k('product-card-card-S1'), findsOneWidget);
    });

    testWidgets('a chosen category that is deleted falls back to All', (
      tester,
    ) async {
      await pumpProducts(tester, const Size(900, 1400));
      await tester.tap(k('category-filter-Snacks'));
      await tester.pumpAndSettle();
      expect(k('product-card-card-T1'), findsNothing);

      await ProductCategories.delete('Snacks');
      await ProductCategories.delete('snacks');
      await tester.pumpAndSettle();
      expect(k('category-filter-Snacks'), findsNothing);
      expect(
        tester.widget<Material>(k('category-filter-All')).color,
        AppPalette.light.primary,
      );
      expect(k('product-card-card-T1'), findsOneWidget);
      expect(find.text('Products (4)'), findsOneWidget);
    });
  });

  group('Product cards', () {
    for (final (Size size, int minColumns) in const [
      (Size(360, 2000), 2),
      (Size(600, 2000), 3),
      (Size(900, 2000), 4),
      (Size(1366, 2000), 6),
    ]) {
      testWidgets('${size.width.toInt()} px: photo on top, category, name, '
          'price (discounted + struck + badge), stock; at least '
          '$minColumns columns; no overflow', (tester) async {
        await pumpProducts(tester, size);
        expect(tester.takeException(), isNull);
        expect(k('products-grid'), findsOneWidget);

        // Every card fits the screen and the grid has enough columns.
        final List<Rect> cards = [
          for (final String c in ['C1', 'K1', 'S1', 'T1'])
            tester.getRect(k('product-card-card-$c')),
        ];
        for (final Rect r in cards) {
          expect(r.width, lessThanOrEqualTo(CatalogCard.maxWidth));
          expect(r.right, lessThanOrEqualTo(size.width));
          expect(r.left, greaterThanOrEqualTo(0));
        }
        final int firstRow = cards
            .where((r) => (r.top - cards.first.top).abs() < 1)
            .length;
        expect(firstRow, greaterThanOrEqualTo(minColumns.clamp(0, 4)));

        // Photo first, then category, name, price.
        final Rect card = tester.getRect(k('product-card-card-T1'));
        final Rect photo = tester.getRect(
          find.descendant(
            of: k('product-card-card-T1'),
            matching: find.byType(ProductThumbnail),
          ),
        );
        expect(photo.top, moreOrLessEquals(card.top, epsilon: 2));
        expect(photo.height, CatalogCard.photoHeight);
        final Rect cat = tester.getRect(k('product-card-category-T1'));
        final Rect name = tester.getRect(k('product-card-name-T1'));
        final Rect price = tester.getRect(k('product-card-price-T1'));
        expect(photo.bottom, lessThanOrEqualTo(cat.top));
        expect(cat.bottom, lessThanOrEqualTo(name.top));
        expect(name.bottom, lessThan(price.top));
        expect(price.bottom, lessThanOrEqualTo(card.bottom));
        expect(textOf(tester, k('product-card-category-T1')), 'Drinks');
        expect(textOf(tester, k('product-card-category-S1')), 'Uncategorised');
        expect(
          tester.widget<Text>(k('product-card-category-T1')).style!.color,
          AppPalette.light.textMuted,
        );

        // Percentage and fixed discounts.
        expect(textOf(tester, k('product-card-price-T1')), '£45.00');
        expect(textOf(tester, k('product-card-was-T1')), '£50.00');
        expect(
          tester.widget<Text>(k('product-card-was-T1')).style!.decoration,
          TextDecoration.lineThrough,
        );
        expect(
          find.descendant(
            of: k('product-card-discount-T1'),
            matching: find.text('10% OFF'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: k('product-card-discount-K1'),
            matching: find.text('£5.00 OFF'),
          ),
          findsOneWidget,
        );
        // No discount: one price.
        expect(textOf(tester, k('product-card-price-S1')), '£50.00');
        expect(k('product-card-was-S1'), findsNothing);
        expect(k('product-card-discount-S1'), findsNothing);

        // Stock: plain, low, out, in the stock line only: no "Out of
        // stock" badge on the Products screen's photos.
        expect(textOf(tester, k('product-card-stock-S1')), 'Stock: 20');
        expect(textOf(tester, k('product-card-stock-K1')), 'Low stock: 3');
        expect(textOf(tester, k('product-card-stock-C1')), 'Out of stock');
        for (final String c in ['C1', 'K1', 'S1', 'T1']) {
          expect(k('product-card-out-$c'), findsNothing);
        }
        expect(
          find.descendant(
            of: k('product-card-card-C1'),
            matching: find.text('Out of stock'),
          ),
          findsOneWidget,
          reason: 'just the stock line',
        );

        // Add to cart and the ⋮ menu, side by side after the price, all
        // inside every card; no Sell stepper.
        for (final String c in ['C1', 'K1', 'S1', 'T1']) {
          final Rect cardR = tester.getRect(k('product-card-card-$c'));
          final Rect cart = tester.getRect(k('product-card-cart-$c'));
          final Rect menu = tester.getRect(k('product-card-menu-$c'));
          final Rect priceR = tester.getRect(k('product-card-price-$c'));
          expect(priceR.right, lessThanOrEqualTo(cart.left + 0.5));
          expect(cart.right, lessThanOrEqualTo(menu.left + 0.5));
          expect(menu.right, lessThanOrEqualTo(cardR.right));
          expect(cart.bottom, lessThanOrEqualTo(cardR.bottom));
          expect((cart.center.dy - menu.center.dy).abs(), lessThan(1));
        }
        expect(find.byKey(const Key('catalog-add-T1')), findsNothing);
        expect(find.byKey(const Key('catalog-stepper-T1')), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a very long name and price still fit on a phone', (
      tester,
    ) async {
      Products.products.add(
        product(
          'Extra large wholemeal seeded sandwich loaf, family size',
          'X1',
          price: 125400,
          discount: 12.5,
        ),
      );
      await pumpProducts(tester, const Size(360, 2400));
      expect(tester.takeException(), isNull);
      await show(tester, k('product-card-card-X1'));
      final Rect card = tester.getRect(k('product-card-card-X1'));
      for (final String key in [
        'product-card-price-X1',
        'product-card-was-X1',
        'product-card-name-X1',
        'product-card-menu-X1',
        'product-card-cart-X1',
      ]) {
        final Rect r = tester.getRect(k(key));
        expect(r.right, lessThanOrEqualTo(card.right), reason: key);
        expect(r.bottom, lessThanOrEqualTo(card.bottom), reason: key);
      }
    });
  });

  group('Management actions', () {
    testWidgets('tapping a card opens Edit Product, as before', (tester) async {
      await pumpProducts(tester, const Size(900, 1600));
      await show(tester, k('product-card-name-T1'));
      await tester.tap(k('product-card-name-T1'));
      await tester.pumpAndSettle();
      expect(find.byType(EditProductDialog), findsOneWidget);
      expect(find.byKey(const Key('edit-product-save')), findsOneWidget);
    });

    testWidgets('edit, save, then tap the same card again: Edit Product '
        'opens every time (and shows the saved change)', (tester) async {
      await pumpProducts(tester, const Size(900, 1600));
      for (int i = 0; i < 3; i++) {
        await show(tester, k('product-card-name-T1'));
        await tester.tap(k('product-card-name-T1'));
        await tester.pumpAndSettle();
        expect(find.byType(EditProductDialog), findsOneWidget, reason: '$i');
        await tester.enterText(
          find
              .descendant(
                of: find.byType(EditProductDialog),
                matching: find.byType(TextField),
              )
              .first,
          'Tea $i',
        );
        await tester.tap(find.byKey(const Key('edit-product-save')));
        await tester.pumpAndSettle();
        expect(find.byType(EditProductDialog), findsNothing);
        expect(textOf(tester, k('product-card-name-T1')), 'Tea $i');
      }
      // Cancel, then open again.
      await tester.tap(k('product-card-name-T1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      await tester.tap(k('product-card-name-T1'));
      await tester.pumpAndSettle();
      expect(find.byType(EditProductDialog), findsOneWidget);
    });

    testWidgets('after a save, the row swapped for an equal copy without a '
        'rebuild (cloud sync echoing the save back): the card still opens '
        'Edit Product, and the other actions act on the live row', (
      tester,
    ) async {
      await pumpProducts(tester, const Size(900, 1600));
      await show(tester, k('product-card-name-T1'));
      await tester.tap(k('product-card-name-T1'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('edit-product-save')));
      await tester.pumpAndSettle();

      int at() =>
          Products.products.indexWhere((p) => p is Map && p['barcode'] == 'T1');
      // What sync does: list[idx] = {...remote}; no change is reported.
      Products.products[at()] = Map<String, dynamic>.from(
        Products.products[at()] as Map,
      );

      await tester.tap(k('product-card-name-T1'));
      await tester.pumpAndSettle();
      expect(find.byType(EditProductDialog), findsOneWidget);
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();

      Products.products[at()] = Map<String, dynamic>.from(
        Products.products[at()] as Map,
      );
      await menu(tester, 'T1', 'quickKey');
      expect(
        (Products.products[at()] as Map)[QuickKeys.key],
        isTrue,
        reason: 'the quick key went on the live row, not a stale copy',
      );
    });

    testWidgets('a sold-out card still opens Edit Product', (tester) async {
      await pumpProducts(tester, const Size(900, 1600));
      await show(tester, k('product-card-name-C1'));
      await tester.tap(k('product-card-name-C1'));
      await tester.pumpAndSettle();
      expect(find.byType(EditProductDialog), findsOneWidget);
    });

    testWidgets('menu → Edit opens Edit Product', (tester) async {
      await pumpProducts(tester, const Size(900, 1600));
      await menu(tester, 'S1', 'edit');
      expect(find.byType(EditProductDialog), findsOneWidget);
    });

    testWidgets('menu → quick key on and off, with a bolt on the card', (
      tester,
    ) async {
      await pumpProducts(tester, const Size(900, 1600));
      expect(k('product-card-quickkey-T1'), findsNothing);
      await menu(tester, 'T1', 'quickKey');
      expect(QuickKeys.isQuickKey(Products.products.first), isTrue);
      expect(k('product-card-quickkey-T1'), findsOneWidget);
      expect(find.text('Tea is now a quick key.'), findsOneWidget);
      await menu(tester, 'T1', 'quickKey');
      expect(QuickKeys.isQuickKey(Products.products.first), isFalse);
      expect(k('product-card-quickkey-T1'), findsNothing);
    });

    testWidgets('menu → Receive stock and Adjust stock open the stock '
        'dialogs; receiving updates the card', (tester) async {
      await pumpProducts(tester, const Size(900, 1600));
      await menu(tester, 'S1', 'adjust');
      expect(find.byType(AdjustStockDialog), findsOneWidget);
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();

      await menu(tester, 'S1', 'receive');
      expect(find.byType(ReceiveStockDialog), findsOneWidget);
      await tester.enterText(k('receive-qty'), '5');
      await tester.pump();
      await tester.tap(k('receive-confirm'));
      await tester.pumpAndSettle();
      expect(textOf(tester, k('product-card-stock-S1')), 'Stock: 25');
    });

    testWidgets('menu → Delete asks first; Cancel keeps it, Delete removes '
        'it', (tester) async {
      await pumpProducts(tester, const Size(900, 1600));
      await menu(tester, 'S1', 'delete');
      expect(find.text('Delete product?'), findsOneWidget);
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(k('product-card-card-S1'), findsOneWidget);

      await menu(tester, 'S1', 'delete');
      await tester.tap(k('product-delete-confirm'));
      await tester.pumpAndSettle();
      expect(k('product-card-card-S1'), findsNothing);
      expect(
        Products.products.any((p) => p is Map && p['barcode'] == 'S1'),
        isFalse,
      );
      expect(find.text('Products (3)'), findsOneWidget);
    });
  });

  group('Add to cart', () {
    Map line(String code) =>
        Cart.cart.firstWhere((c) => c is Map && c['barcode'] == code) as Map;

    Future<void> addVia(WidgetTester tester, String code) async {
      await show(tester, k('product-card-cart-$code'));
      await tester.tap(k('product-card-cart-$code'));
      await tester.pumpAndSettle();
      expect(find.byType(AddToCartDialog), findsOneWidget);
      await tester.tap(find.text('Add to Cart'));
      await tester.pumpAndSettle();
    }

    for (final Size size in const [
      Size(360, 2000),
      Size(600, 2000),
      Size(900, 2000),
      Size(1366, 2000),
    ]) {
      testWidgets('${size.width.toInt()} px: the button opens the quantity '
          'dialog and adds the product, with a confirmation', (tester) async {
        await pumpProducts(tester, size);
        await addVia(tester, 'T1');
        expect(tester.takeException(), isNull);
        expect(line('T1')['quantity'], 1);
        expect(line('T1')['isSelected'], isTrue);
        expect(find.text('Added 1 × Tea to the cart.'), findsOneWidget);
        // The tap didn't also open Edit Product.
        expect(find.byType(EditProductDialog), findsNothing);
      });
    }

    testWidgets('adding again adds to the line, up to the stock', (
      tester,
    ) async {
      await pumpProducts(tester, const Size(900, 1600));
      await addVia(tester, 'K1'); // stock 3
      await addVia(tester, 'K1');
      expect(line('K1')['quantity'], 2);
      expect(
        find.text('Added 1 × Cola to the cart (2 in the cart).'),
        findsOneWidget,
      );
      await addVia(tester, 'K1');
      await addVia(tester, 'K1');
      expect(line('K1')['quantity'], 3, reason: 'capped at the stock');
      expect(
        Cart.cart.where((c) => c is Map && c['barcode'] == 'K1'),
        hasLength(1),
      );
    });

    testWidgets('sold out: the button is off and nothing is added', (
      tester,
    ) async {
      await pumpProducts(tester, const Size(900, 1600));
      await show(tester, k('product-card-cart-C1'));
      expect(
        tester.widget<IconButton>(k('product-card-cart-C1')).onPressed,
        isNull,
      );
      await tester.tap(k('product-card-cart-C1'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AddToCartDialog), findsNothing);
      expect(Cart.cart, isEmpty);
    });

    testWidgets('the card still opens Edit Product and the ⋮ menu still '
        'works beside the button', (tester) async {
      await pumpProducts(tester, const Size(360, 2000));
      await menu(tester, 'S1', 'quickKey');
      expect(k('product-card-quickkey-S1'), findsOneWidget);
      await show(tester, k('product-card-name-S1'));
      await tester.tap(k('product-card-name-S1'));
      await tester.pumpAndSettle();
      expect(find.byType(EditProductDialog), findsOneWidget);
      expect(Cart.cart, isEmpty);
    });
  });
}
