// A members-only discount shows its member price with a compact "M" badge
// ("Ⓜ £45.00") on the Products screen and the Sell screen; other products
// show no badge. On Sell the till price stays the regular one until a
// member is on the sale (the member price sits under it); once one is,
// the till price is the member's, with the badge.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cart/quick_keys.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/products/product_discount.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/screens/products_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/product_list_tile_card.dart';

import 'product_discount_display_test.dart' show product, settle;

Finder k(String key) => find.byKey(Key(key));
String textOf(WidgetTester tester, Finder f) => tester.widget<Text>(f).data!;

/// Mango: 10% off for members. Tea: 10% off for everyone. Salt: none.
void stock({bool quickKeys = false}) {
  Products.products.addAll([
    for (final Map<String, dynamic> p in [
      product('Mango', 'M1', discount: 10, membersOnly: true),
      product('Tea', 'T1', discount: 10),
      product('Salt', 'S1'),
    ])
      if (quickKeys) (p..[QuickKeys.key] = true) else p,
  ]);
}

Future<void> pump(
  WidgetTester tester,
  Widget screen, {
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
      home: Scaffold(body: screen),
    ),
  );
  await settle(tester);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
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
    Membership.policy.value = const MembershipPolicy(
      membershipOn: true,
      minSpend: 0,
    );
  });
  tearDown(() {
    Products.products.clear();
    Cart.member = null;
  });

  group('memberOffer', () {
    test('a members-only discount: the member price', () {
      final ProductDiscount? m = memberOffer(
        product('Mango', 'M1', discount: 10, membersOnly: true),
      );
      expect(m, isNotNull);
      expect(m!.finalPrice, 45);
    });

    test('none for an ordinary discount, no discount, or Membership off', () {
      expect(memberOffer(product('Tea', 'T1', discount: 10)), isNull);
      expect(memberOffer(product('Salt', 'S1')), isNull);
      expect(
        memberOffer(product('Mango', 'M1', membersOnly: true)),
        isNull,
        reason: 'members-only with no discount',
      );
      Membership.policy.value = const MembershipPolicy(minSpend: 0);
      expect(
        memberOffer(product('Mango', 'M1', discount: 10, membersOnly: true)),
        isNull,
      );
    });

    test('in the store currency', () {
      Currencies.selectByCode('USD');
      final Map<String, dynamic> m = product(
        'Mango',
        'M1',
        price: 5,
        type: 'fixed amount',
        discount: 1,
        membersOnly: true,
      );
      expect(memberOffer(m)!.finalPrice, 4);
      expect(memberOffer(m)!.badge, r'$1.00 OFF');
    });
  });

  group('Products screen', () {
    for (final (String name, Size size, bool dark) in [
      ('1280 px', const Size(1280, 1400), false),
      ('360 px', const Size(360, 1400), false),
      ('360 px dark', const Size(360, 1400), true),
    ]) {
      testWidgets('$name: Ⓜ £45.00 on the member card only', (tester) async {
        stock();
        await pump(tester, const ProductsScreen(), size: size, dark: dark);
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(k('product-card-card-M1'));
        await tester.pumpAndSettle();
        expect(k('product-card-member-M1'), findsOneWidget);
        expect(textOf(tester, k('product-card-price-M1')), '£45.00');
        expect(textOf(tester, k('product-card-was-M1')), '£50.00');
        // The badge right before the price, on one line.
        final Rect badge = tester.getRect(k('product-card-member-M1'));
        final Rect price = tester.getRect(k('product-card-price-M1'));
        expect(badge.right, lessThanOrEqualTo(price.left));
        expect(price.left - badge.right, lessThan(8));
        expect((badge.center.dy - price.center.dy).abs(), lessThan(3));
        expect(
          find.descendant(
            of: k('product-card-member-M1'),
            matching: find.text('M'),
          ),
          findsOneWidget,
        );
        // Inside its card.
        final Rect card = tester.getRect(k('product-card-card-M1'));
        expect(price.right, lessThanOrEqualTo(card.right));
        // An ordinary discount and no discount: no badge.
        expect(k('product-card-member-T1'), findsNothing);
        expect(k('product-card-member-S1'), findsNothing);
        expect(textOf(tester, k('product-card-price-T1')), '£45.00');
      });
    }

    testWidgets('list rows: Ⓜ before the member price only', (tester) async {
      stock();
      await pump(
        tester,
        ListView(
          children: [
            for (final Map p in Products.products)
              ProductListTileCard(
                key: ValueKey('tile-${p['barcode']}'),
                item: p,
                isForCart: false,
                onTap: () {},
                onCartAction: () {},
              ),
          ],
        ),
        size: const Size(360, 800),
      );
      expect(tester.takeException(), isNull);
      Finder inTile(String code, Finder f) =>
          find.descendant(of: find.byKey(ValueKey('tile-$code')), matching: f);
      expect(
        inTile('M1', find.byKey(const ValueKey('product-member-badge'))),
        findsOneWidget,
      );
      expect(
        textOf(
          tester,
          inTile('M1', find.byKey(const ValueKey('product-member-price'))),
        ),
        '£45.00',
      );
      for (final String code in ['T1', 'S1']) {
        expect(
          inTile(code, find.byKey(const ValueKey('product-member-badge'))),
          findsNothing,
        );
      }
    });
  });

  group('Sell screen', () {
    testWidgets('no member: the till price, and Ⓜ £45.00 under it', (
      tester,
    ) async {
      stock();
      await pump(tester, const HomeScreen());
      expect(tester.takeException(), isNull);
      // What the till charges now.
      expect(textOf(tester, k('catalog-price-M1')), '£50.00');
      expect(k('catalog-discount-M1'), findsNothing);
      // The member price with its badge.
      expect(k('catalog-member-M1'), findsOneWidget);
      expect(textOf(tester, k('catalog-member-price-M1')), '£45.00');
      final Rect badge = tester.getRect(k('catalog-member-M1'));
      final Rect member = tester.getRect(k('catalog-member-price-M1'));
      expect(badge.right, lessThanOrEqualTo(member.left));
      expect(
        member.top,
        greaterThanOrEqualTo(tester.getRect(k('catalog-price-M1')).bottom - 1),
      );
      expect(
        member.bottom,
        lessThanOrEqualTo(tester.getRect(k('catalog-card-M1')).bottom),
      );
      // No badge elsewhere.
      for (final String code in ['T1', 'S1']) {
        expect(k('catalog-member-$code'), findsNothing);
        expect(k('catalog-member-price-$code'), findsNothing);
      }
      expect(textOf(tester, k('catalog-price-T1')), '£45.00');
    });

    testWidgets('a member on the sale: the till price is theirs, with Ⓜ', (
      tester,
    ) async {
      stock();
      Membership.attachToCart({
        'memberId': 'm1',
        'name': 'Ann',
        'tier': MemberTier.blue.name,
      });
      await pump(tester, const HomeScreen());
      expect(tester.takeException(), isNull);
      expect(textOf(tester, k('catalog-price-M1')), '£45.00');
      expect(k('catalog-member-M1'), findsOneWidget);
      expect(k('catalog-member-price-M1'), findsNothing, reason: 'no repeat');
      expect(k('catalog-member-T1'), findsNothing);
    });

    for (final Size size in const [Size(1280, 1400), Size(360, 1400)]) {
      testWidgets('${size.width.toInt()} px quick keys: Ⓜ pill on the '
          'member key only', (tester) async {
        stock(quickKeys: true);
        await pump(tester, const HomeScreen(), size: size);
        expect(tester.takeException(), isNull);
        if (k('quick-key-tile-M1').evaluate().isEmpty) {
          markTestSkipped('quick keys not shown at this width');
          return;
        }
        expect(k('quick-key-member-M1'), findsOneWidget);
        expect(
          find.descendant(
            of: k('quick-key-member-price-M1'),
            matching: find.text('£45.00'),
          ),
          findsOneWidget,
        );
        // Inside the key.
        final Rect tile = tester.getRect(k('quick-key-tile-M1'));
        final Rect pill = tester.getRect(k('quick-key-member-price-M1'));
        expect(pill.right, lessThanOrEqualTo(tile.right));
        expect(pill.left, greaterThanOrEqualTo(tile.left));
        for (final String code in ['T1', 'S1']) {
          expect(k('quick-key-member-$code'), findsNothing);
        }
      });
    }
  });
}
