import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/stock_helper.dart';
import 'package:shopkeeper/widgets/add_product_sheet.dart';
import 'package:shopkeeper/widgets/edit_product_dialog.dart';

/// Members-only discounts (including Free Product offers) for a minimum
/// card tier: Blue (every member), Bronze (Bronze & Gold) or Gold only.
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

  /// Buy 2 Soap, get 1 Cream free, for members of [min] cards or higher.
  Map<String, dynamic> soap({MemberTier? min, int qty = 2}) => {
    'type': 'product',
    'name': 'Soap',
    'barcode': 'soap',
    'price': 10.0,
    'ogPrice': 5.0,
    'stock': 20,
    'quantity': qty,
    'isSelected': true,
    'discountType': 'free item',
    'discountValue': 0.0,
    'freeCount': 2,
    'freeProductName': 'Cream',
    'freeProductPrice': 4.0,
    'freeProductQty': 1,
    'membersOnly': true,
    Membership.minTierKey: ?min?.name,
  };

  Map<String, dynamic> cream() => {
    'type': 'product',
    'name': 'Cream',
    'barcode': 'cream',
    'price': 4.0,
    'stock': 10,
    'quantity': 1,
  };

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

  int freeUnits(Map line) =>
      StockHelper.freeUnits(line, ProductPricingHelper.safeQuantity(line));

  setUp(() {
    Products.products
      ..clear()
      ..addAll([soap(), cream()]);
    Cart.cart.clear();
    Cart.member = null;
    Members.members.clear();
    History.historyNotifier.value = [];
    Membership.policy.value = tiers;
  });

  tearDown(() => Cart.member = null);

  group('eligibility', () {
    // [min card] → which customers get the offer.
    final Map<MemberTier, Map<MemberTier?, bool>> matrix = {
      MemberTier.blue: {
        null: false,
        MemberTier.blue: true,
        MemberTier.bronze: true,
        MemberTier.gold: true,
      },
      MemberTier.bronze: {
        null: false,
        MemberTier.blue: false,
        MemberTier.bronze: true,
        MemberTier.gold: true,
      },
      MemberTier.gold: {
        null: false,
        MemberTier.blue: false,
        MemberTier.bronze: false,
        MemberTier.gold: true,
      },
    };

    matrix.forEach((min, who) {
      who.forEach((tier, gets) {
        test('Free Product for ${min.label}+: '
            '${tier?.label ?? 'no member'} ${gets ? 'gets' : 'does not get'} '
            'it', () {
          Cart.member = tier == null ? null : member(tier);
          final Map<String, dynamic> line = soap(min: min);
          expect(Membership.discountUnlocked(line), gets);
          expect(freeUnits(line), gets ? 1 : 0);
          // Checkout takes the free Cream off the shelf only when earned.
          final List<StockMove> moves = StockHelper.deductMoves([line]);
          expect(
            moves.any((m) => m.item['name'] == 'Cream' && m.delta == -1),
            gets,
          );

          // The completed sale keeps the decision: receipt and refunds.
          final Map<String, dynamic> sale = {
            'receiptNumber': 'TS1',
            'items': [line],
            'subtotal': 20.0,
            'tax': 0.0,
            'taxRate': 0.0,
            'grandTotal': 20.0,
          };
          Membership.stampSale(sale);
          Cart.member = null;
          final Map stamped = (sale['items'] as List).single as Map;
          expect(stamped['memberUnlocked'], gets);
          expect(freeUnits(stamped), gets ? 1 : 0);
          final ReceiptData r = ReceiptData.fromSale(sale);
          final bool printed = r.items.single.notes.any(
            (n) => n.label.contains('FREE: Cream'),
          );
          expect(printed, gets);
          expect(
            String.fromCharCodes(buildEscPosReceipt(r, PaperWidth.mm58))
                .contains('FREE: Cream'),
            gets,
          );
          // A refund of the Soap puts back only a Cream that was given.
          expect(StockHelper.freeItemDelta(stamped, 2, 0).isNotEmpty, gets);
        });
      });
    });

    test('older members-only products (no tier saved) are for Blue', () {
      final Map<String, dynamic> line = soap();
      expect(Membership.minTierOf(line), MemberTier.blue);
      Cart.member = member(MemberTier.blue);
      expect(freeUnits(line), 1);
    });

    test('percentage and amount discounts are for every member', () {
      // Even with a stale minimum saved, only Free Product uses it.
      final Map<String, dynamic> pct = {
        ...soap(min: MemberTier.bronze),
        'discountType': 'percentages',
        'discountValue': 10.0,
        'quantity': 1,
      };
      final Map<String, dynamic> amount = {
        ...pct,
        'discountType': 'amount',
        'discountValue': 2.0,
      };
      expect(Membership.minTierOf(pct), MemberTier.blue);
      expect(Membership.minTierOf(amount), MemberTier.blue);
      Cart.member = null;
      expect(ProductPricingHelper.lineDiscountAmount(pct), 0);
      expect(ProductPricingHelper.lineDiscountAmount(amount), 0);
      Cart.member = member(MemberTier.blue);
      expect(ProductPricingHelper.lineDiscountAmount(pct), greaterThan(0));
      expect(ProductPricingHelper.lineDiscountAmount(amount), greaterThan(0));
      expect(Membership.lineTier(pct), MemberTier.blue);
      Cart.member = member(MemberTier.bronze);
      // 10% + Bronze's 5% extra.
      expect(ProductPricingHelper.lineDiscountAmount(pct), closeTo(1.5, 1e-9));
      expect(Membership.lineTier(pct), MemberTier.bronze);
    });

    test('an expired Gold card counts as Blue', () {
      final Map<String, dynamic> lapsed = member(
        MemberTier.gold,
        expired: true,
      );
      Cart.member = lapsed;
      expect(Membership.tierOf(lapsed), MemberTier.blue);
      expect(freeUnits(soap(min: MemberTier.bronze)), 0);
      expect(freeUnits(soap(min: MemberTier.gold)), 0);
      expect(freeUnits(soap(min: MemberTier.blue)), 1);
    });

    test('an expired Bronze card counts as Blue', () {
      Cart.member = member(MemberTier.bronze, expired: true);
      expect(freeUnits(soap(min: MemberTier.bronze)), 0);
      expect(freeUnits(soap(min: MemberTier.blue)), 1);
    });
  });

  group('checkout', () {
    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    int stockOf(String barcode) =>
        (Products.products.firstWhere((p) => p['barcode'] == barcode)
                as Map)['stock']
            as int;

    Future<Map> sell(WidgetTester tester, MemberTier? card) async {
      SharedPreferences.setMockInitialValues({});
      await LocalStore.instance.init();
      StoreProfileState.notifier.value = const StoreProfile(
        receiptPrefix: 'TS',
        taxPercent: 0,
        setupComplete: true,
      );
      Currencies.selectByCode('GBP');
      Discounts.discounts.clear();
      Products.products
        ..clear()
        ..addAll([
          {...soap(min: MemberTier.bronze), 'isSelected': false},
          cream(),
        ]);
      final Map<String, dynamic>? m = card == null ? null : member(card);
      if (m != null) Members.members.add(m);
      Cart.member = m;
      Cart.cart
        ..clear()
        ..add(soap(min: MemberTier.bronze));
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
      final Finder pay = find.text('Print Receipt & Complete Sale');
      await tester.ensureVisible(pay);
      await tester.tap(pay);
      await settle(tester);
      await tester.tap(find.text('Done'));
      await settle(tester);
      return History.historyNotifier.value.single as Map;
    }

    testWidgets('Bronze+ free item: a Gold member gets the Cream', (
      tester,
    ) async {
      final Map sale = await sell(tester, MemberTier.gold);
      expect(stockOf('soap'), 18);
      expect(stockOf('cream'), 9, reason: 'one free Cream given');
      expect(
        ReceiptData.fromSale(sale).items.first.notes
            .any((n) => n.label.contains('FREE: Cream')),
        isTrue,
      );
    });

    testWidgets('Bronze+ free item: a Blue member pays, no Cream', (
      tester,
    ) async {
      final Map sale = await sell(tester, MemberTier.blue);
      expect(stockOf('soap'), 18);
      expect(stockOf('cream'), 10, reason: 'no free Cream for Blue');
      expect(
        ReceiptData.fromSale(sale).items.first.notes
            .any((n) => n.label.contains('FREE')),
        isFalse,
      );
    });
  });

  group('product forms', () {
    Future<void> pumpHost(
      WidgetTester tester,
      Widget Function(BuildContext) b,
    ) async {
      tester.view.physicalSize = const Size(700, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(builder: (c) => Center(child: b(c))),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder field(String labelStart) => find.byWidgetPredicate(
      (w) =>
          w is TextField &&
          (w.decoration?.labelText ?? '').startsWith(labelStart),
    );

    Future<void> pickTier(WidgetTester tester, MemberTier tier) async {
      await tester.tap(find.byKey(const Key('member-min-tier')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tier.eligibleLabel).last);
      await tester.pumpAndSettle();
    }

    for (final MemberTier tier in MemberTier.values) {
      testWidgets('Add Product saves ${tier.label} as the minimum card', (
        tester,
      ) async {
        Products.products.clear();
        await pumpHost(
          tester,
          (context) => ElevatedButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => AddProductSheet(
                onAddProduct: (p) => Products.products.add(p),
              ),
            ),
            child: const Text('open'),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        // Hidden until Members-only is on; then Blue by default.
        expect(find.byKey(const Key('member-min-tier')), findsNothing);
        await tester.tap(find.byKey(const Key('members-only-toggle')));
        await tester.pumpAndSettle();
        // Percentage (the default) has no tier; Free Item shows it.
        expect(find.byKey(const Key('member-min-tier')), findsNothing);
        await tester.tap(find.text('Free Item'));
        await tester.pumpAndSettle();
        expect(find.text('Eligible membership tier'), findsOneWidget);
        expect(find.text(MemberTier.blue.eligibleLabel), findsOneWidget);
        if (tier != MemberTier.blue) await pickTier(tester, tier);
        await tester.enterText(field('Product Name'), 'Soap');
        await tester.enterText(field('Original Price'), '5');
        await tester.enterText(field('Selling Price'), '10');
        await tester.tap(find.text('Save Product'));
        await tester.pumpAndSettle();
        final Map p = Products.products.single as Map;
        expect(p['membersOnly'], isTrue);
        expect(p[Membership.minTierKey], tier.name);
      });
    }

    for (final int option in [0, 1]) {
      testWidgets('Add Product: no tier dropdown for option $option, '
          'saved for every member', (tester) async {
        Products.products.clear();
        Currencies.selectByCode('GBP');
        await pumpHost(
          tester,
          (context) => ElevatedButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => AddProductSheet(
                onAddProduct: (p) => Products.products.add(p),
              ),
            ),
            child: const Text('open'),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('members-only-toggle')));
        await tester.pumpAndSettle();
        // Free Item first (tier shown, Gold picked), then switch away.
        await tester.tap(find.text('Free Item'));
        await tester.pumpAndSettle();
        await pickTier(tester, MemberTier.gold);
        await tester.tap(find.text(option == 0 ? '%' : '£'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('member-min-tier')), findsNothing);
        expect(find.text('Eligible membership tier'), findsNothing);
        await tester.enterText(field('Product Name'), 'Soap');
        await tester.enterText(field('Original Price'), '5');
        await tester.enterText(field('Selling Price'), '10');
        await tester.tap(find.text('Save Product'));
        await tester.pumpAndSettle();
        final Map p = Products.products.single as Map;
        expect(p['membersOnly'], isTrue);
        expect(p[Membership.minTierKey], MemberTier.blue.name);
      });
    }

    testWidgets('Edit Product: no tier dropdown for a percentage discount', (
      tester,
    ) async {
      Products.products
        ..clear()
        ..add({
          ...soap(),
          'discountType': 'percentages',
          'discountValue': 10.0,
        });
      await pumpHost(
        tester,
        (context) => ElevatedButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => EditProductDialog(
              index: 0,
              products: Products.products,
              isForCart: false,
              onStateChanged: () {},
            ),
          ),
          child: const Text('open'),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('members-only-toggle')), findsOneWidget);
      expect(find.byKey(const Key('member-min-tier')), findsNothing);
    });

    testWidgets('Edit Product: an older product shows Blue, saves Gold', (
      tester,
    ) async {
      Products.products
        ..clear()
        ..add(soap()); // members-only, no tier saved
      await pumpHost(
        tester,
        (context) => ElevatedButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => EditProductDialog(
              index: 0,
              products: Products.products,
              isForCart: false,
              onStateChanged: () {},
            ),
          ),
          child: const Text('open'),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text(MemberTier.blue.eligibleLabel), findsOneWidget);
      await pickTier(tester, MemberTier.gold);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final Map p = Products.products.single as Map;
      expect(p[Membership.minTierKey], 'gold');
      expect(p['discountType'], 'free item');
      expect(p['freeProductName'], 'Cream');
    });
  });
}
