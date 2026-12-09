import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cart/catalog_grid.dart';
import 'package:shopkeeper/cart/quick_keys.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/products/product_discount.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/widgets/product_list_tile_card.dart';

/// Product discounts on catalogue cards: the shared rule, the Sell grid's
/// cards and the Products list's cards.

Map<String, dynamic> product(
  String name,
  String barcode, {
  double price = 50,
  String type = 'percentages',
  double discount = 0,
  double minSpend = 0,
  bool membersOnly = false,
}) => {
  'type': 'product',
  'name': name,
  'barcode': barcode,
  'price': price,
  'ogPrice': price / 2,
  'stock': 20,
  'quantity': 1,
  'isSelected': false,
  'discountType': type,
  'discountValue': discount,
  if (minSpend > 0) 'minSpend': minSpend,
  if (membersOnly) 'membersOnly': true,
};

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> pumpAt(WidgetTester tester, Size size, Widget child) async {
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
  await settle(tester);
}

String textOf(WidgetTester tester, Finder f) => tester.widget<Text>(f).data!;

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
      receiptPrefix: 'TS',
      taxPercent: 0,
      taxIncluded: false,
      setupComplete: true,
    );
    Currencies.selectByCode('GBP');
    ProductCategories.load(null);
    Products.products.clear();
    Discounts.discounts.clear();
    Cart.cart.clear();
    Cart.member = null;
    Cart.defaultDiscountApplied = false;
    Membership.policy.value = const MembershipPolicy(minSpend: 0);
  });

  group('ProductDiscount rule', () {
    test('percentage: the price after it and a "% OFF" badge', () {
      final ProductDiscount d = ProductDiscount.of(
        product('Tea', '1', discount: 10),
      );
      expect(d.applies, isTrue);
      expect(d.price, 50);
      expect(d.finalPrice, 45);
      expect(d.badge, '10% OFF');
    });

    test('fractional percent keeps one decimal', () {
      expect(
        ProductDiscount.of(product('Tea', '1', discount: 12.5)).badge,
        '12.5% OFF',
      );
    });

    test('fixed amount: "£5.00 OFF"; never below zero', () {
      final ProductDiscount d = ProductDiscount.of(
        product('Tea', '1', type: 'amount', discount: 5),
      );
      expect(d.finalPrice, 45);
      expect(d.badge, '£5.00 OFF');
      final ProductDiscount big = ProductDiscount.of(
        product('Tea', '1', price: 3, type: 'amount', discount: 5),
      );
      expect(big.finalPrice, 0);
      expect(big.badge, '£3.00 OFF');
    });

    test('no discount, a free-item promo or a discount row: the regular '
        'price, no badge', () {
      for (final Map<String, dynamic> p in [
        product('Tea', '1'),
        product('Tea', '1', type: 'free item', discount: 1),
        product('Off', 'D1', discount: 10)..['type'] = 'discount',
      ]) {
        final ProductDiscount d = ProductDiscount.of(p);
        expect(d.applies, isFalse, reason: '$p');
        expect(d.badge, isNull);
        expect(d.finalPrice, d.price);
      }
    });

    test('a minimum spend above one unit only applies in a bigger cart', () {
      expect(
        ProductDiscount.of(product('Tea', '1', discount: 10, minSpend: 100))
            .applies,
        isFalse,
      );
      expect(
        ProductDiscount.of(product('Tea', '1', discount: 10, minSpend: 50))
            .applies,
        isTrue,
      );
    });

    test('matches what the cart charges for one unit', () {
      for (final Map<String, dynamic> p in [
        product('A', '1', discount: 10),
        product('B', '2', type: 'amount', discount: 7.5),
        product('C', '3'),
      ]) {
        expect(
          ProductDiscount.of(p).finalPrice,
          moreOrLessEquals(ProductPricingHelper.unitFinalPrice(p)),
        );
      }
    });

    group('members-only (tiered)', () {
      setUp(() {
        Membership.policy.value = const MembershipPolicy(
          membershipOn: true,
          minSpend: 0,
          bronzeOn: true,
          bronzePrice: 10,
          bronzeExtra: 5,
          goldOn: true,
          goldPrice: 25,
          goldExtra: 5,
        );
      });
      Map<String, dynamic> mango() =>
          product('Mango', 'M1', discount: 10, membersOnly: true);

      test('no member: no price on the till; a member price on the '
          'Products list', () {
        expect(ProductDiscount.of(mango()).applies, isFalse);
        final ProductDiscount preview = ProductDiscount.of(
          mango(),
          memberPreview: true,
        );
        expect(preview.badge, '10% OFF');
        expect(preview.finalPrice, 45);
        expect(preview.membersOnly, isTrue);
      });

      test('a Gold member gets the tier\'s extra percent, as in the cart', () {
        Membership.attachToCart({
          'memberId': 'm1',
          'name': 'Ann',
          'tier': MemberTier.gold.name,
        });
        final ProductDiscount d = ProductDiscount.of(mango());
        expect(d.badge, '20% OFF'); // 10 + Bronze 5 + Gold 5
        expect(d.finalPrice, 40);
        expect(
          d.finalPrice,
          moreOrLessEquals(ProductPricingHelper.unitFinalPrice(mango())),
        );
      });
    });
  });

  group('Sell grid cards', () {
    void stock() => Products.products.addAll([
      product('Percent Tea', 'P1', discount: 10),
      product('Fixed Bread', 'F1', type: 'amount', discount: 5),
      product('Plain Milk', 'N1'),
      product('Very Expensive Item', 'X1', price: 25400, discount: 15),
    ]);

    Finder k(String key) => find.byKey(Key(key));

    for (final Size size in const [
      Size(1366, 1400),
      Size(1024, 1400),
      Size(900, 1400),
    ]) {
      testWidgets('${size.width.toInt()} px: badge, discounted price and '
          'struck original on discounted cards; plain price otherwise; no '
          'overflow with the stepper', (tester) async {
        stock();
        await pumpAt(tester, size, const HomeScreen());
        expect(tester.takeException(), isNull);
        expect(find.byType(CatalogGrid), findsOneWidget);

        expect(textOf(tester, k('catalog-price-P1')), '£45.00');
        expect(textOf(tester, k('catalog-was-P1')), '£50.00');
        expect(
          tester.widget<Text>(k('catalog-was-P1')).style!.decoration,
          TextDecoration.lineThrough,
        );
        expect(
          find.descendant(
            of: k('catalog-discount-P1'),
            matching: find.text('10% OFF'),
          ),
          findsOneWidget,
        );

        expect(textOf(tester, k('catalog-price-F1')), '£45.00');
        expect(textOf(tester, k('catalog-was-F1')), '£50.00');
        expect(
          find.descendant(
            of: k('catalog-discount-F1'),
            matching: find.text('£5.00 OFF'),
          ),
          findsOneWidget,
        );

        // No discount: one price, as before.
        expect(textOf(tester, k('catalog-price-N1')), '£50.00');
        expect(k('catalog-was-N1'), findsNothing);
        expect(k('catalog-discount-N1'), findsNothing);

        // The badge sits on the photo, inside the card; the prices stay
        // left of the + / stepper.
        for (final String code in ['P1', 'F1', 'X1']) {
          final Rect card = tester.getRect(k('catalog-card-$code'));
          final Rect badge = tester.getRect(k('catalog-discount-$code'));
          expect(card.contains(badge.topLeft), isTrue);
          expect(card.contains(badge.bottomRight), isTrue);
          expect(badge.bottom, lessThan(card.top + CatalogGrid.photoHeight));
        }

        // Add the long-priced one so the full stepper shows beside it.
        await tester.tap(k('catalog-add-X1'));
        await settle(tester);
        expect(tester.takeException(), isNull);
        final Rect stepper = tester.getRect(k('catalog-stepper-X1'));
        final Rect card = tester.getRect(k('catalog-card-X1'));
        for (final String key in ['catalog-price-X1', 'catalog-was-X1']) {
          final Rect r = tester.getRect(k(key));
          expect(r.right, lessThanOrEqualTo(stepper.left + 0.5), reason: key);
          expect(r.left, greaterThanOrEqualTo(card.left));
          expect(r.bottom, lessThanOrEqualTo(card.bottom));
        }
        expect(stepper.right, lessThanOrEqualTo(card.right));
        expect(textOf(tester, k('catalog-price-X1')), '£21590.00');
      });
    }

    testWidgets('a members-only discount shows on the till only once a '
        'member is on the sale', (tester) async {
      Membership.policy.value = const MembershipPolicy(
        membershipOn: true,
        minSpend: 0,
      );
      Products.products.add(
        product('Mango', 'M1', discount: 10, membersOnly: true),
      );
      await pumpAt(tester, const Size(1280, 1200), const HomeScreen());
      expect(
        textOf(tester, find.byKey(const Key('catalog-price-M1'))),
        '£50.00',
      );
      expect(find.byKey(const Key('catalog-discount-M1')), findsNothing);
    });

    testWidgets('adding a discounted card charges the discounted price', (
      tester,
    ) async {
      stock();
      await pumpAt(tester, const Size(1280, 1400), const HomeScreen());
      await tester.tap(find.byKey(const Key('catalog-add-P1')));
      await settle(tester);
      expect(textOf(tester, find.byKey(const Key('checkout-total'))), '£45.00');
    });
  });

  group('Products list cards', () {
    Widget tiles(List<Map<String, dynamic>> items) => ListView(
      padding: const EdgeInsets.all(12),
      children: [
        for (final Map<String, dynamic> p in items)
          ProductListTileCard(
            key: ValueKey('tile-${p['barcode']}'),
            item: p,
            isForCart: false,
            onTap: () {},
            onCartAction: () {},
          ),
      ],
    );

    Finder inTile(String code, Finder f) =>
        find.descendant(of: find.byKey(ValueKey('tile-$code')), matching: f);

    for (final Size size in const [
      Size(360, 900),
      Size(768, 900),
      Size(1280, 900),
    ]) {
      testWidgets('${size.width.toInt()} px: badge, discounted price and '
          'struck original; plain price without a discount; no overflow', (
        tester,
      ) async {
        await pumpAt(
          tester,
          size,
          tiles([
            product(
              'Percent Tea with a rather long product name',
              'P1',
              discount: 10,
            ),
            product('Fixed Bread', 'F1', type: 'amount', discount: 5),
            product('Plain Milk', 'N1'),
          ]),
        );
        expect(tester.takeException(), isNull);
        const ValueKey<String> badge = ValueKey('product-discount-badge');
        const ValueKey<String> struck = ValueKey('struck-price');

        for (final (String code, String label) in [
          ('P1', '10% OFF'),
          ('F1', '£5.00 OFF'),
        ]) {
          expect(
            find.descendant(
              of: inTile(code, find.byKey(badge)),
              matching: find.text(label),
            ),
            findsOneWidget,
          );
          expect(inTile(code, find.text('£45.00')), findsOneWidget);
          final Finder was = inTile(code, find.byKey(struck));
          expect(textOf(tester, was), '£50.00');
          expect(
            tester.widget<Text>(was).style!.decoration,
            TextDecoration.lineThrough,
          );
          // Badge above the prices, all inside the card.
          final Rect card = tester.getRect(find.byKey(ValueKey('tile-$code')));
          final Rect b = tester.getRect(inTile(code, find.byKey(badge)));
          expect(
            b.bottom,
            lessThanOrEqualTo(
              tester.getRect(inTile(code, find.text('£45.00'))).top,
            ),
          );
          expect(b.right, lessThanOrEqualTo(card.right));
        }

        expect(inTile('N1', find.byKey(badge)), findsNothing);
        expect(inTile('N1', find.text('£50.00')), findsOneWidget);
        // (ogPrice is below price here, so nothing is struck.)
        expect(inTile('N1', find.byKey(struck)), findsNothing);
      });
    }

    testWidgets('members-only: shown as a member price with the badge', (
      tester,
    ) async {
      Membership.policy.value = const MembershipPolicy(
        membershipOn: true,
        minSpend: 0,
      );
      await pumpAt(
        tester,
        const Size(600, 600),
        tiles([product('Mango', 'M1', discount: 10, membersOnly: true)]),
      );
      expect(find.text('10% OFF'), findsOneWidget);
      expect(find.text('Membership Discount: 10% OFF'), findsOneWidget);
      expect(find.text('£45.00'), findsOneWidget);
    });

    testWidgets('a minimum spend above the price: no badge or struck price', (
      tester,
    ) async {
      await pumpAt(
        tester,
        const Size(600, 600),
        tiles([product('Tea', 'T1', discount: 10, minSpend: 200)]),
      );
      expect(
        find.byKey(const ValueKey('product-discount-badge')),
        findsNothing,
      );
      expect(find.text('£50.00'), findsOneWidget);
    });
  });

  group('Quick keys', () {
    void keys() => Products.products.addAll([
      for (final Map<String, dynamic> p in [
        product('Percent Tea', 'P1', discount: 10),
        product('Fixed Bread', 'F1', type: 'amount', discount: 5),
        product('Plain Milk', 'N1'),
        product(
          'Extra large wholemeal seeded sandwich loaf',
          'X1',
          price: 25400,
          discount: 12.5,
        ),
        product('Sold Out Jam', 'S1', discount: 10)..['stock'] = 0,
      ])
        p..[QuickKeys.key] = true,
    ]);

    Finder k(String key) => find.byKey(Key(key));

    for (final Size size in const [
      Size(1366, 1200),
      Size(900, 1200),
      Size(600, 1400),
      Size(360, 1400),
    ]) {
      testWidgets('${size.width.toInt()} px: discounted keys show the new '
          'price over the struck original and a badge under the pill; '
          'others just the price; nothing spills', (tester) async {
        keys();
        await pumpAt(tester, size, const HomeScreen());
        expect(tester.takeException(), isNull);

        for (final (String code, String badge) in [
          ('P1', '10% OFF'),
          ('F1', '£5.00 OFF'),
          ('X1', '12.5% OFF'),
        ]) {
          final Rect tile = tester.getRect(k('quick-key-tile-$code'));
          final Rect pill = tester.getRect(k('quick-key-price-$code'));
          final Rect b = tester.getRect(k('quick-key-discount-$code'));
          final Rect name = tester.getRect(k('quick-key-name-$code'));
          expect(
            find.descendant(
              of: k('quick-key-discount-$code'),
              matching: find.text(badge),
            ),
            findsOneWidget,
            reason: code,
          );
          final Text was = tester.widget<Text>(k('quick-key-was-$code'));
          expect(was.style!.decoration, TextDecoration.lineThrough);
          // Pill top-right, badge under it, both inside the key.
          expect(pill.right, moreOrLessEquals(tile.right - 6, epsilon: 0.5));
          expect(b.top, greaterThanOrEqualTo(pill.bottom));
          for (final Rect r in [pill, b]) {
            expect(r.left, greaterThanOrEqualTo(tile.left), reason: code);
            expect(r.right, lessThanOrEqualTo(tile.right), reason: code);
            expect(r.bottom, lessThanOrEqualTo(tile.bottom), reason: code);
          }
          if (code != 'X1') {
            // One-line names stay clear of the badge.
            expect(b.bottom, lessThanOrEqualTo(name.top), reason: code);
          }
        }
        String pillText(String code) => tester
            .widgetList<Text>(
              find.descendant(
                of: k('quick-key-price-$code'),
                matching: find.byType(Text),
              ),
            )
            .first
            .data!;
        expect(pillText('P1'), '£45.00');
        expect(textOf(tester, k('quick-key-was-P1')), '£50.00');
        expect(pillText('F1'), '£45.00');
        expect(pillText('X1'), '£22225.00');
        expect(textOf(tester, k('quick-key-was-X1')), '£25400.00');

        // No discount: the single price, unchanged.
        expect(
          find.descendant(
            of: k('quick-key-price-N1'),
            matching: find.byType(Text),
          ),
          findsOneWidget,
        );
        expect(pillText('N1'), '£50.00');
        expect(k('quick-key-was-N1'), findsNothing);
        expect(k('quick-key-discount-N1'), findsNothing);

        // Sold out: just "Out of stock", no badge.
        expect(k('quick-key-out-S1'), findsOneWidget);
        expect(k('quick-key-discount-S1'), findsNothing);
      });
    }

    testWidgets('a discounted quick key charges the discounted price', (
      tester,
    ) async {
      keys();
      await pumpAt(tester, const Size(1280, 1200), const HomeScreen());
      await tester.tap(find.byKey(const Key('quick-key-P1')));
      await settle(tester);
      expect(textOf(tester, find.byKey(const Key('checkout-total'))), '£45.00');
    });
  });
}
