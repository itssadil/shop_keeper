import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/products/catalog_widgets.dart';
import 'package:shopkeeper/products/category_widgets.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/screens/products_screen.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/add_product_sheet.dart';
import 'package:shopkeeper/widgets/edit_product_dialog.dart';

Map<String, dynamic> item(
  String name,
  String barcode, {
  List<String>? categories,
  int stock = 5,
}) => {
  'type': 'product',
  'name': name,
  'barcode': barcode,
  'ogPrice': 1.0,
  'price': 2.5,
  'stock': stock,
  'quantity': 1,
  'discountType': 'percentages',
  'discountValue': 0,
  'isSelected': false,
  'categories': ?categories,
};

Future<void> pumpPage(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(600, 1600),
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(body: child),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Finder field(String labelStart) => find.byWidgetPredicate(
  (w) =>
      w is TextField && (w.decoration?.labelText ?? '').startsWith(labelStart),
);

/// The category field's arrow (the middle may be a chip's delete button).
final Finder openPicker = find.descendant(
  of: find.byKey(const ValueKey('product-categories-field')),
  matching: find.byIcon(Icons.arrow_drop_down),
);

void setCategories(List<String> list) {
  ProductCategories.load(null);
  ProductCategories.adoptLegacy(list); // in this order
}

/// Ticks [names] in the open category checklist and presses Done.
Future<void> pickCategories(WidgetTester tester, List<String> names) async {
  await tester.ensureVisible(
    find.byKey(const ValueKey('product-categories-field')),
  );
  await tester.pumpAndSettle();
  await tester.tap(openPicker);
  await tester.pumpAndSettle();
  for (final String n in names) {
    await tester.tap(find.byKey(ValueKey('category-option-$n')));
    await tester.pump();
  }
  await tester.tap(find.byKey(const ValueKey('category-picker-done')));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    Products.products.clear();
    Cart.cart.clear();
    Discounts.discounts.clear();
    StoreProfileState.notifier.value = const StoreProfile();
    ProductCategories.load(null);
  });

  group('Product categories data', () {
    test('older products have none; zero, one or many are kept', () {
      expect(ProductCategories.of(item('Tea', 'T1')), isEmpty);
      final Map<String, dynamic> p = item('Tea', 'T1');
      ProductCategories.set(p, ['Drinks', ' drinks ', 'Hot']);
      expect(p['categories'], ['Drinks', 'Hot']);
      ProductCategories.set(p, []);
      expect(p.containsKey('categories'), isFalse);
      // A single category saved as text still reads.
      expect(ProductCategories.of({'category': 'Snacks'}), ['Snacks']);
    });

    test('older store profiles read with no categories; the records '
        'save and load on the device', () {
      expect(StoreProfile.fromJson(const {}).productCategories, isEmpty);
      final StoreProfile s = const StoreProfile().copyWith(
        productCategories: ['Drinks', 'Snacks'],
      );
      expect(StoreProfile.fromJson(s.toJson()).productCategories, [
        'Drinks',
        'Snacks',
      ]);
      setCategories(['Drinks', 'Snacks']);
      final String saved = ProductCategories.encode();
      ProductCategories.load(null);
      expect(ProductCategories.all, isEmpty);
      ProductCategories.load(saved);
      expect(ProductCategories.all, ['Drinks', 'Snacks']);
    });

    test('add, rename and delete update the products too', () async {
      Products.products.addAll([
        item('Tea', 'T1', categories: ['Drinks']),
        item('Crisps', 'C1', categories: ['Snacks', 'Drinks']),
      ]);
      expect(await ProductCategories.add('Drinks'), isNull);
      expect(await ProductCategories.add('drinks'), contains('exists'));
      expect(await ProductCategories.add('All'), isNotNull);
      expect(await ProductCategories.add('Snacks'), isNull);

      expect(await ProductCategories.rename('Drinks', 'Beverages'), isNull);
      expect(ProductCategories.all, ['Beverages', 'Snacks']);
      expect(ProductCategories.of(Products.products[0]), ['Beverages']);
      expect(ProductCategories.of(Products.products[1]), [
        'Snacks',
        'Beverages',
      ]);

      await ProductCategories.delete('Beverages');
      expect(ProductCategories.all, ['Snacks']);
      expect(ProductCategories.of(Products.products[0]), isEmpty);
      expect(Products.products, hasLength(2), reason: 'products stay');
    });
  });

  group('Products screen', () {
    testWidgets('a Categories tile opens the manager; categories can be '
        'made and given products', (tester) async {
      Products.products.addAll([item('Tea', 'T1'), item('Crisps', 'C1')]);
      await pumpPage(tester, const ProductsScreen());
      expect(find.byKey(const Key('products-action-7')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('products-action-7')),
          matching: find.text('Categories'),
        ),
        findsOneWidget,
      );
      // In the same row as Due Payment, Reorder and Reports.
      final double rowY = tester
          .getCenter(find.byKey(const Key('products-action-4')))
          .dy;
      expect(
        tester.getCenter(find.byKey(const Key('products-action-7'))).dy,
        rowY,
      );

      await tester.tap(find.byKey(const Key('products-action-7')));
      await tester.pumpAndSettle();
      expect(find.byType(CategoriesScreen), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('category-new-field')),
        'Drinks',
      );
      await tester.tap(find.byKey(const ValueKey('category-add')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('category-tile-Drinks')),
        findsOneWidget,
      );
      expect(find.text('0 products'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('category-tile-Drinks')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('category-assign-T1')));
      await tester.tap(find.byKey(const ValueKey('category-assign-save')));
      await tester.pumpAndSettle();
      expect(find.text('1 product'), findsOneWidget);
      expect(ProductCategories.of(Products.products[0]), ['Drinks']);

      // Rename, then delete.
      await tester.tap(find.byKey(const ValueKey('category-menu-Drinks')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('category-rename-field')),
        'Hot drinks',
      );
      await tester.tap(find.byKey(const ValueKey('category-rename-save')));
      await tester.pumpAndSettle();
      expect(ProductCategories.of(Products.products[0]), ['Hot drinks']);
      await tester.tap(find.byKey(const ValueKey('category-menu-Hot drinks')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('category-delete-confirm')));
      await tester.pumpAndSettle();
      expect(ProductCategories.all, isEmpty);
      expect(ProductCategories.of(Products.products[0]), isEmpty);
    });

    testWidgets('wide: the category strip above the grid (All first) '
        'filters the products', (tester) async {
      setCategories(['Drinks', 'Snacks']);
      Products.products.addAll([
        item('Tea', 'T1', categories: ['Drinks']),
        item('Crisps', 'C1', categories: ['Snacks']),
        item('Cola', 'K1', categories: ['Drinks', 'Snacks']),
        item('Soap', 'S1'),
      ]);
      await pumpPage(
        tester,
        const ProductsScreen(),
        size: const Size(1000, 1400),
      );
      final Finder filter = find.byKey(const ValueKey('category-filter'));
      expect(filter, findsOneWidget);
      // Above the products, a row: All, then A–Z.
      expect(
        tester.getRect(filter).bottom,
        lessThan(tester.getRect(find.text('Tea')).top),
      );
      final List<double> xs = [
        for (final String l in ['All', 'Drinks', 'Snacks'])
          tester.getCenter(find.byKey(ValueKey('category-filter-$l'))).dx,
      ];
      expect(xs[0], lessThan(xs[1]), reason: '"All" first');
      expect(xs[1], lessThan(xs[2]));
      for (final String n in ['Tea', 'Crisps', 'Cola', 'Soap']) {
        expect(find.text(n), findsOneWidget);
      }

      await tester.tap(find.byKey(const ValueKey('category-filter-Drinks')));
      await tester.pumpAndSettle();
      expect(find.text('Tea'), findsOneWidget);
      expect(find.text('Cola'), findsOneWidget);
      expect(find.text('Crisps'), findsNothing);
      expect(find.text('Soap'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('category-filter-Snacks')));
      await tester.pumpAndSettle();
      expect(find.text('Crisps'), findsOneWidget);
      expect(find.text('Cola'), findsOneWidget);
      expect(find.text('Tea'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('category-filter-All')));
      await tester.pumpAndSettle();
      expect(find.text('Soap'), findsOneWidget);
      expect(find.text('Tea'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('narrow: the categories scroll sideways and still filter, '
        'with many categories and no overflow', (tester) async {
      setCategories([for (int i = 0; i < 20; i++) 'Category $i']);
      Products.products.addAll([
        item('Tea', 'T1', categories: ['Category 19']),
        item('Soap', 'S1'),
      ]);
      await pumpPage(
        tester,
        const ProductsScreen(),
        size: const Size(360, 1400),
      );
      expect(tester.takeException(), isNull);
      final Finder last = find.byKey(
        const ValueKey('category-filter-Category 19'),
      );
      await tester.dragUntilVisible(
        last,
        find.byKey(const ValueKey('category-filter')),
        const Offset(-200, 0),
      );
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(find.text('Tea'), findsOneWidget);
      expect(find.text('Soap'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('Categories tile in the action row', () {
    for (final (String label, Size size) in const [
      ('mobile', Size(360, 1400)),
      ('tablet', Size(768, 1400)),
      ('desktop', Size(1280, 1400)),
    ]) {
      testWidgets('$label: beside Stock Control, Reorder and Reports, with '
          'its icon, the same size as them', (tester) async {
        await pumpPage(tester, const ProductsScreen(), size: size);
        expect(tester.takeException(), isNull);
        final Finder tile = find.byKey(const Key('products-action-7'));
        expect(tile, findsOneWidget);
        expect(
          find.descendant(of: tile, matching: find.text('Categories')),
          findsOneWidget,
        );
        final Finder icon = find.descendant(
          of: tile,
          matching: find.byIcon(Icons.label_rounded),
        );
        expect(icon, findsOneWidget);
        expect(tester.getSize(icon).width, greaterThan(0));

        // One row: Stock Control, Reorder, Reports, Categories.
        final List<Rect> row = [
          for (final int i in [4, 5, 6, 7])
            tester.getRect(find.byKey(Key('products-action-$i'))),
        ];
        for (final Rect r in row) {
          expect(r.top, row.first.top);
          expect(r.size, row.first.size, reason: 'same tile size');
        }
        for (int i = 1; i < row.length; i++) {
          expect(row[i].left, greaterThan(row[i - 1].right - 0.5));
        }
        // Same icon size as the Due Payment tile.s.
        final Finder stockIcon = find.descendant(
          of: find.byKey(const Key('products-action-4')),
          matching: find.byIcon(Icons.pending_actions_rounded),
        );
        expect(tester.getSize(icon), tester.getSize(stockIcon));
        expect(row.last.right, lessThanOrEqualTo(size.width));
      });
    }

    testWidgets('its icon is a plain Material glyph from the built-in font, '
        'like the tiles beside it', (tester) async {
      await pumpPage(
        tester,
        const ProductsScreen(),
        size: const Size(1280, 1400),
      );
      Icon iconOf(int i) => tester.widget<Icon>(
        find.descendant(
          of: find.byKey(Key('products-action-$i')),
          matching: find.byType(Icon),
        ),
      );
      final IconData categories = iconOf(7).icon!;
      expect(categories, Icons.label_rounded);
      for (final int i in [4, 5, 6]) {
        final IconData other = iconOf(i).icon!;
        expect(categories.fontFamily, other.fontFamily);
        expect(categories.fontPackage, other.fontPackage);
      }
      expect(categories.fontFamily, 'MaterialIcons');
      expect(categories.fontPackage, isNull);
      expect(categories.codePoint, isNonZero);
    });
  });

  group('Categories sorted A–Z (ignoring case)', () {
    const List<String> made = ['snacks', 'Bakery', 'drinks', 'Apples'];
    const List<String> az = ['Apples', 'Bakery', 'drinks', 'snacks'];

    test('the list, whatever order they were made in', () async {
      for (final String c in made) {
        expect(await ProductCategories.add(c), isNull);
      }
      expect(ProductCategories.all, az);
      // A category only on a product is sorted in too.
      Products.products.add(item('Cola', 'K1', categories: ['Cereal']));
      expect(ProductCategories.all, [
        'Apples',
        'Bakery',
        'Cereal',
        'drinks',
        'snacks',
      ]);
    });

    List<double> topsOf(WidgetTester tester, String prefix, List<String> l) => [
      for (final String c in l)
        tester.getCenter(find.byKey(ValueKey('$prefix$c'))).dy,
    ];

    void expectInOrder(List<double> ys) {
      for (int i = 1; i < ys.length; i++) {
        expect(ys[i], greaterThan(ys[i - 1]));
      }
    }

    List<double> xsOf(WidgetTester tester, String prefix, List<String> l) => [
      for (final String c in l)
        tester.getCenter(find.byKey(ValueKey('$prefix$c'))).dx,
    ];

    testWidgets('Products strip: "All" first, then A–Z', (tester) async {
      setCategories(made);
      await pumpPage(
        tester,
        const ProductsScreen(),
        size: const Size(1000, 1400),
      );
      expectInOrder(xsOf(tester, 'category-filter-', ['All', ...az]));
    });

    testWidgets('the shared strip (Sell and Products): "All" first, then '
        'A–Z', (tester) async {
      setCategories(made);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: CategoryStrip(selected: null, onSelected: (_) {}),
          ),
        ),
      );
      expectInOrder(xsOf(tester, 'sell-category-', ['All', ...az]));
    });

    testWidgets('Categories manager: A–Z', (tester) async {
      setCategories(made);
      await pumpPage(tester, const CategoriesScreen());
      expectInOrder(topsOf(tester, 'category-tile-', az));
    });

    testWidgets('Add and Edit Product picker: A–Z, and saved A–Z', (
      tester,
    ) async {
      setCategories(made);
      Products.products.add(item('Tea', 'T1'));
      await pumpPage(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog(
              context: context,
              builder: (_) => EditProductDialog(
                index: 0,
                isForCart: false,
                products: Products.products,
                onStateChanged: () {},
              ),
            ),
            child: const Text('open edit'),
          ),
        ),
      );
      await tester.tap(find.text('open edit'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('product-categories-field')),
      );
      await tester.pumpAndSettle();
      await tester.tap(openPicker);
      await tester.pumpAndSettle();
      expectInOrder(topsOf(tester, 'category-option-', az));
      // Ticked in another order: kept A–Z.
      for (final String c in ['snacks', 'Apples', 'drinks']) {
        await tester.tap(find.byKey(ValueKey('category-option-$c')));
        await tester.pump();
      }
      await tester.tap(find.byKey(const ValueKey('category-picker-done')));
      await tester.pumpAndSettle();
      final List<double> chips = [
        for (final String c in ['Apples', 'drinks', 'snacks'])
          tester.getCenter(find.byKey(ValueKey('product-category-chip-$c'))).dx,
      ];
      expectInOrder(chips);

      // The Add Product sheet's picker is the same widget.
      Navigator.of(tester.element(find.byType(EditProductDialog))).pop();
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: AddProductSheet(onAddProduct: (_) {})),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('product-categories-field')),
      );
      await tester.pumpAndSettle();
      await tester.tap(openPicker);
      await tester.pumpAndSettle();
      expectInOrder(topsOf(tester, 'category-option-', az));
    });
  });

  group('Add and Edit Product categories (optional)', () {
    Future<void> openAdd(WidgetTester tester) async {
      await pumpPage(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              builder: (_) => AddProductSheet(
                onAddProduct: (p) => Products.products.add(p),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> fillAndSave(WidgetTester tester, String name) async {
      await tester.enterText(field('Product Name'), name);
      await tester.enterText(field('Original Price'), '1');
      await tester.enterText(field('Selling Price'), '2');
      await tester.ensureVisible(find.text('Save Product'));
      await tester.tap(find.text('Save Product'));
      await tester.pumpAndSettle();
    }

    testWidgets('no category: saved without one', (tester) async {
      setCategories(['Drinks', 'Snacks']);
      await openAdd(tester);
      expect(find.text('Categories (Optional)'), findsOneWidget);
      await fillAndSave(tester, 'Soap');
      expect(Products.products, hasLength(1));
      expect(
        (Products.products.single as Map).containsKey('categories'),
        isFalse,
      );
    });

    testWidgets('one category', (tester) async {
      setCategories(['Drinks', 'Snacks']);
      await openAdd(tester);
      await pickCategories(tester, ['Drinks']);
      expect(
        find.byKey(const ValueKey('product-category-chip-Drinks')),
        findsOneWidget,
      );
      await fillAndSave(tester, 'Tea');
      expect(ProductCategories.of(Products.products.single), ['Drinks']);
    });

    testWidgets('several categories, including one made in the picker', (
      tester,
    ) async {
      setCategories(['Drinks', 'Snacks']);
      await openAdd(tester);
      await tester.tap(openPicker);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('category-picker-new')),
        'Offers',
      );
      await tester.tap(find.byKey(const ValueKey('category-picker-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('category-option-Snacks')));
      await tester.tap(find.byKey(const ValueKey('category-option-Drinks')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('category-picker-done')));
      await tester.pumpAndSettle();
      await fillAndSave(tester, 'Cola');
      expect(ProductCategories.all, ['Drinks', 'Offers', 'Snacks']);
      // A–Z.
      expect(ProductCategories.of(Products.products.single), [
        'Drinks',
        'Offers',
        'Snacks',
      ]);
    });

    testWidgets('Edit Product: change to several, then clear to none', (
      tester,
    ) async {
      setCategories(['Drinks', 'Snacks']);
      Products.products.add(item('Tea', 'T1', categories: ['Drinks']));
      Future<void> openEdit() async {
        await pumpPage(
          tester,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog(
                context: context,
                builder: (_) => EditProductDialog(
                  index: 0,
                  isForCart: false,
                  products: Products.products,
                  onStateChanged: () {},
                ),
              ),
              child: const Text('open'),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
      }

      Future<void> save() async {
        final Finder button = find.text('Save');
        await tester.ensureVisible(button.last);
        await tester.tap(button.last);
        await tester.pumpAndSettle();
      }

      await openEdit();
      expect(
        find.byKey(const ValueKey('product-category-chip-Drinks')),
        findsOneWidget,
      );
      await pickCategories(tester, ['Snacks']);
      await save();
      expect(ProductCategories.of(Products.products.single), [
        'Drinks',
        'Snacks',
      ]);

      await openEdit();
      await tester.ensureVisible(
        find.byKey(const ValueKey('product-categories-field')),
      );
      await tester.pumpAndSettle();
      await tester.tap(openPicker);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('category-picker-clear')));
      await tester.pumpAndSettle();
      expect(find.text('None'), findsOneWidget);
      await save();
      expect(ProductCategories.of(Products.products.single), isEmpty);
      expect(
        (Products.products.single as Map).containsKey('categories'),
        isFalse,
      );
    });
  });

  group('Sell screen search', () {
    final Finder search = find.byKey(const ValueKey('cart-search'));

    int qtyOf(String barcode) {
      for (final dynamic c in Cart.cart) {
        if (c is Map && c['barcode'] == barcode && c['isSelected'] == true) {
          return (c['quantity'] as num).toInt();
        }
      }
      return 0;
    }

    testWidgets('a name search lists products to tap; Enter adds nothing', (
      tester,
    ) async {
      Products.products.addAll([
        item('Green Tea', '11111111'),
        item('Tea Cake', '22222222'),
        item('Soap', '33333333'),
      ]);
      await pumpPage(tester, const HomeScreen(), settle: false);
      await tester.enterText(search, 'tea');
      await tester.pump();
      final Finder list = find.byKey(const ValueKey('search-suggestions'));
      expect(list, findsOneWidget);
      expect(
        find.byKey(const ValueKey('search-suggestion-22222222')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('search-suggestion-11111111')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('search-suggestion-33333333')),
        findsNothing,
      );
      // Names starting with the text first.
      expect(
        tester
            .getCenter(find.byKey(const ValueKey('search-suggestion-22222222')))
            .dy,
        lessThan(
          tester
              .getCenter(
                find.byKey(const ValueKey('search-suggestion-11111111')),
              )
              .dy,
        ),
      );

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(
        Cart.cart.where((c) => c is Map && c['isSelected'] == true),
        isEmpty,
      );
      expect(list, findsOneWidget, reason: 'still offered to tap');

      await tester.tap(
        find.byKey(const ValueKey('search-suggestion-11111111')),
      );
      await tester.pump();
      expect(qtyOf('11111111'), 1);
      expect(qtyOf('22222222'), 0);
      expect(find.byKey(const ValueKey('search-suggestions')), findsNothing);
      expect(tester.widget<TextFormField>(search).controller!.text, isEmpty);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a barcode with Enter is still added at once', (tester) async {
      Products.products.add(item('Green Tea', '11111111'));
      await pumpPage(tester, const HomeScreen(), settle: false);
      await tester.enterText(search, '11111111');
      await tester.pump();
      expect(find.byKey(const ValueKey('search-suggestions')), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(qtyOf('11111111'), 1);
      await tester.pump(const Duration(seconds: 5));
    });
  });
}
