import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Membership cards can only be bought as an upgrade (Blue → Bronze →
/// Gold), and a higher card already in the cart is never replaced by a
/// lower one.
void main() {
  const MembershipPolicy tiers = MembershipPolicy(
    membershipOn: true,
    bronzeOn: true,
    bronzePrice: 10,
    bronzeExtra: 5,
    goldOn: true,
    goldPrice: 25,
    goldExtra: 5,
  );

  Map<String, dynamic> member(MemberTier tier, {bool expired = false}) {
    final Map<String, dynamic> m = {
      'name': 'Ann',
      'barcode': 'm-000000000001',
      Membership.idKey: 'id-1',
      'phone': '07700900123',
      'tier': 'blue',
    };
    if (tier != MemberTier.blue) {
      final DateTime bought = expired
          ? DateTime.now().subtract(const Duration(days: 400))
          : DateTime.now();
      Membership.upgrade(m, tier, now: bought);
    }
    return m;
  }

  setUp(() {
    Membership.policy.value = tiers;
    Cart.cart.clear();
    Cart.member = null;
  });

  tearDown(() {
    Cart.member = null;
    Cart.cart.clear();
  });

  group('cardPurchaseProblem', () {
    test('Gold member: Gold, Bronze and Blue are refused', () {
      for (final MemberTier t in MemberTier.values) {
        final String? problem = Membership.cardPurchaseProblem(
          member(MemberTier.gold),
          t,
        );
        expect(problem, isNotNull, reason: t.label);
        expect(problem, contains('only upgrade'));
        expect(problem, contains('Gold card'));
      }
    });

    test('Bronze member: Bronze and Blue refused, Gold allowed', () {
      final Map<String, dynamic> bronze = member(MemberTier.bronze);
      expect(
        Membership.cardPurchaseProblem(bronze, MemberTier.bronze),
        contains('only upgrade'),
      );
      expect(
        Membership.cardPurchaseProblem(bronze, MemberTier.blue),
        isNotNull,
      );
      expect(Membership.cardPurchaseProblem(bronze, MemberTier.gold), isNull);
    });

    test('Blue member: Bronze and Gold allowed, Blue refused', () {
      final Map<String, dynamic> blue = member(MemberTier.blue);
      expect(Membership.cardPurchaseProblem(blue, MemberTier.bronze), isNull);
      expect(Membership.cardPurchaseProblem(blue, MemberTier.gold), isNull);
      expect(Membership.cardPurchaseProblem(blue, MemberTier.blue), isNotNull);
    });

    test('an expired Gold card counts as Blue, so Bronze is allowed', () {
      final Map<String, dynamic> lapsed = member(
        MemberTier.gold,
        expired: true,
      );
      expect(Membership.cardPurchaseProblem(lapsed, MemberTier.bronze), isNull);
    });

    test('no member yet: nothing to check', () {
      for (final MemberTier t in MemberTier.values) {
        expect(Membership.cardPurchaseProblem(null, t), isNull);
      }
    });
  });

  group('Home screen', () {
    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> pumpHome(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      await LocalStore.instance.init();
      StoreProfileState.notifier.value = const StoreProfile(
        receiptPrefix: 'TS',
        setupComplete: true,
      );
      Currencies.selectByCode('GBP');
      Products.products.clear();
      Discounts.discounts.clear();
      History.historyNotifier.value = [];
      Cart.defaultDiscountApplied = false;
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: HomeScreen()),
        ),
      );
      await settle(tester);
    }

    Future<void> tapCard(WidgetTester tester, MemberTier tier) async {
      final Finder chip = find.byKey(Key('buy-${tier.name}-card'));
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await settle(tester);
    }

    List<MemberTier?> cardsInCart() => [
      for (final dynamic l in Cart.cart)
        if (l is Map && Membership.isCardLine(l)) Membership.cardTierIn([l]),
    ];

    testWidgets('Gold chosen, then Bronze: Gold stays, with a message', (
      tester,
    ) async {
      await pumpHome(tester);
      await tapCard(tester, MemberTier.gold);
      expect(cardsInCart(), [MemberTier.gold]);
      expect(find.byKey(const Key('card-tier-error')), findsNothing);

      await tapCard(tester, MemberTier.bronze);
      expect(cardsInCart(), [MemberTier.gold]);
      expect(find.byKey(const Key('card-tier-error')), findsOneWidget);
      expect(
        find.textContaining("lower card can't replace it"),
        findsOneWidget,
      );
    });

    testWidgets('Bronze chosen, then Gold: upgraded to Gold', (tester) async {
      await pumpHome(tester);
      await tapCard(tester, MemberTier.bronze);
      expect(cardsInCart(), [MemberTier.bronze]);
      await tapCard(tester, MemberTier.gold);
      expect(cardsInCart(), [MemberTier.gold]);
      expect(find.byKey(const Key('card-tier-error')), findsNothing);
    });

    testWidgets('the same card twice stays one card', (tester) async {
      await pumpHome(tester);
      await tapCard(tester, MemberTier.bronze);
      await tapCard(tester, MemberTier.bronze);
      expect(cardsInCart(), [MemberTier.bronze]);
      expect(find.textContaining('already in the cart'), findsOneWidget);
    });

    testWidgets('a Gold member on the sale cannot buy Gold or Bronze', (
      tester,
    ) async {
      Cart.member = member(MemberTier.gold);
      await pumpHome(tester);
      for (final MemberTier t in [MemberTier.gold, MemberTier.bronze]) {
        await tapCard(tester, t);
        expect(cardsInCart(), isEmpty, reason: t.label);
        expect(find.byKey(const Key('card-tier-error')), findsOneWidget);
        expect(find.textContaining('only upgrade'), findsOneWidget);
      }
    });

    testWidgets('a Bronze member can upgrade to Gold, not buy Bronze', (
      tester,
    ) async {
      Cart.member = member(MemberTier.bronze);
      await pumpHome(tester);
      await tapCard(tester, MemberTier.bronze);
      expect(cardsInCart(), isEmpty);
      expect(find.textContaining('only upgrade'), findsOneWidget);
      await tapCard(tester, MemberTier.gold);
      expect(cardsInCart(), [MemberTier.gold]);
    });

    testWidgets('checkout refuses a card the member already has', (
      tester,
    ) async {
      // A Gold card in the cart, then a Gold member linked to the sale.
      Cart.cart.add(Membership.cardLine(MemberTier.gold));
      Cart.member = member(MemberTier.gold);
      await pumpHome(tester);
      final Finder pay = find.text('Print Receipt & Complete Sale');
      await tester.ensureVisible(pay);
      await tester.tap(pay);
      await settle(tester);
      expect(find.byKey(const Key('card-tier-error')), findsOneWidget);
      expect(find.textContaining('Remove the Gold card'), findsOneWidget);
      expect(History.historyNotifier.value, isEmpty);
    });
  });
}
