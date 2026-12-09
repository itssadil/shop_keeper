import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/members/member_codes.dart';
import 'package:shopkeeper/members/members_screen.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/widgets/cart_summary_card.dart';

class _FakeSender implements MemberCodeSender {
  final List<String> codes = [];

  @override
  Future<String?> send(MemberChannel c, String a, String code) async {
    codes.add(code);
    return null;
  }
}

const MembershipPolicy tiers = MembershipPolicy(
  minSpend: 0, // no activity rule here
  membershipOn: true,
  bronzeOn: true,
  bronzePrice: 10,
  bronzeExtra: 5,
  goldOn: true,
  goldPrice: 25,
  goldExtra: 5,
);

Map<String, dynamic> tv({String type = 'percentages', double value = 10}) => {
  'type': 'product',
  'name': 'TV',
  'barcode': 'TV1',
  'price': 100.0,
  'quantity': 1,
  'isSelected': true,
  'discountType': type,
  'discountValue': value,
  'membersOnly': true,
};

Map<String, dynamic> member(MemberTier tier) => {
  Membership.idKey: 'id-ann',
  'barcode': 'm-000000000001',
  'name': 'Ann',
  'phone': '07700900123',
  'tier': tier.name,
  'joinedAt': DateTime(2026, 1, 1).toIso8601String(),
};

void main() {
  setUp(() {
    Cart.cart.clear();
    Cart.member = null;
    Members.members.clear();
    History.historyNotifier.value = [];
    Membership.policy.value = tiers;
    Currencies.selectByCode('GBP');
  });

  group('Master switch', () {
    test('membership is off by default', () {
      expect(const MembershipPolicy().membershipOn, isFalse);
      expect(MembershipPolicy.fromJson(const {}).membershipOn, isFalse);
    });

    test('off: members-only discounts apply to everyone as "Disc"', () {
      Membership.policy.value = const MembershipPolicy();
      final Map<String, dynamic> line = tv();
      expect(ProductPricingHelper.lineDiscountAmount(line), 10);
      expect(Membership.lineTier(line), isNull);
      final Map<String, dynamic> sale = {
        'items': [line],
        'grandTotal': 90.0,
      };
      Membership.stampSale(sale);
      final String text = ReceiptData.fromSale(
        sale,
        currencySymbol: '£',
      ).plainLines.join('\n');
      expect(text, contains('Disc (-10%) -10.00'));
      expect(text, isNot(contains('Blue')));
    });

    testWidgets('off: member cards are refused at the till', (tester) async {
      Membership.policy.value = const MembershipPolicy();
      Members.members.add(member(MemberTier.blue));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (c) => ElevatedButton(
                onPressed: () => applyMemberCard(c, 'm-000000000001'),
                child: const Text('scan'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('scan'));
      await tester.pumpAndSettle();
      expect(find.textContaining('turned off'), findsOneWidget);
      expect(Cart.member, isNull);
    });
  });

  group('Tier rules', () {
    test('Bronze and Gold need a price and a positive extra percent', () {
      expect(
        const MembershipPolicy(membershipOn: true, bronzeOn: true).problem,
        contains('Bronze card price'),
      );
      expect(
        const MembershipPolicy(bronzeOn: true, bronzePrice: 5).problem,
        contains('extra discount'),
      );
      expect(
        const MembershipPolicy(
          goldOn: true,
          goldPrice: 5,
          goldExtra: 5,
        ).problem,
        contains('Gold needs Bronze'),
      );
      expect(tiers.problem, isNull);
    });

    test('turning Bronze off turns Gold off', () {
      final MembershipPolicy p = tiers.copyWith(bronzeOn: false);
      expect(p.goldOn, isFalse);
      expect(p.purchasableTiers, isEmpty);
      expect(
        MembershipPolicy.fromJson({...tiers.toJson(), 'bronzeOn': false})
            .goldOn,
        isFalse,
      );
      expect(Membership.setPolicy(goldOn: true, bronzeOn: false), isNull);
      expect(Membership.policy.value.goldOn, isFalse);
    });

    test('an invalid change is refused and nothing changes', () {
      expect(Membership.setPolicy(bronzeExtra: 0), isNotNull);
      expect(Membership.policy.value.bronzeExtra, 5);
    });

    test('discounts add up: Blue 10%, Bronze 15%, Gold 20%', () {
      double off(MemberTier t) {
        Membership.attachToCart(member(t));
        return ProductPricingHelper.lineDiscountAmount(tv());
      }

      expect(off(MemberTier.blue), 10);
      expect(off(MemberTier.bronze), 15);
      expect(off(MemberTier.gold), 20);
      expect(ProductPricingHelper.unitFinalPrice(tv()), 80);
      expect(ProductPricingHelper.shownPercent(tv()), 20);
    });

    test('capped at 100% and works for fixed-amount discounts', () {
      Membership.attachToCart(member(MemberTier.gold));
      expect(ProductPricingHelper.lineDiscountAmount(tv(value: 95)), 100);
      // £3 off plus Gold's 10% of £100.
      expect(
        ProductPricingHelper.lineDiscountAmount(tv(type: 'amount', value: 3)),
        13,
      );
    });

    test(
      'a completed sale keeps its tier discount when the policy changes',
      () {
        Membership.attachToCart(member(MemberTier.gold));
        final Map<String, dynamic> sale = {
          'items': [tv()],
          'grandTotal': 80.0,
        };
        Membership.stampSale(sale);
        final Map line = (sale['items'] as List).single as Map;
        expect(line['memberTier'], 'gold');
        expect(line['memberExtraPercent'], 10);
        expect(sale['memberTier'], 'gold');
        Membership.detachFromCart();
        Membership.policy.value = const MembershipPolicy(
          membershipOn: true,
          minSpend: 0,
        );
        expect(ProductPricingHelper.lineDiscountAmount(line), 20);
      },
    );
  });

  group('Tier labels', () {
    ReceiptData receiptFor(MemberTier t) {
      Membership.attachToCart(member(t));
      final Map<String, dynamic> sale = {
        'receiptNumber': 'R-1',
        'completedAt': DateTime(2026, 12, 1, 9),
        'items': [tv()],
        'subtotal': 100.0,
        'discounts': 20.0,
        'tax': 0.0,
        'grandTotal': 80.0,
        'amountTendered': 80.0,
      };
      Membership.stampSale(sale);
      Membership.detachFromCart();
      return ReceiptData.fromSale(
        sale,
        profile: const StoreProfile(name: 'Sonia Store'),
        currencySymbol: '£',
      );
    }

    test('receipts name the tier: Blue / Bronze / Gold Discount', () {
      expect(
        receiptFor(MemberTier.blue).plainLines.join('\n'),
        contains('Blue Discount (-10%) -10.00'),
      );
      expect(
        receiptFor(MemberTier.bronze).plainLines.join('\n'),
        contains('Bronze Discount (-15%) -15.00'),
      );
      final ReceiptData gold = receiptFor(MemberTier.gold);
      final String text = gold.plainLines.join('\n');
      expect(text, contains('Gold Discount (-20%) -20.00'));
      expect(text, contains('\nAnn · Gold (m-000000000001)\n'));
      expect(text, isNot(contains('Member Ann')));
      expect(
        String.fromCharCodes(buildEscPosReceipt(gold, PaperWidth.mm80)),
        contains('Gold Discount (-20%)'),
      );
    });

    testWidgets('checkout shows the tier discount line', (tester) async {
      Membership.attachToCart(member(MemberTier.bronze));
      Cart.cart.add(tv());
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: CartSummaryCard(
                subtotal: 100,
                discounts: 15,
                tax: 0,
                grandTotal: 85,
                onCompleteSale: (_, _) {},
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('tier-discount-row')), findsOneWidget);
      expect(find.text('  Bronze Discount (-15%)'), findsOneWidget);
      expect(find.text('-£15.00'), findsWidgets);
    });
  });

  group('Selling Bronze / Gold cards', () {
    test('card lines carry the policy price and the highest tier wins', () {
      final Map<String, dynamic> bronze = Membership.cardLine(
        MemberTier.bronze,
      );
      expect(bronze['price'], 10);
      expect(bronze['name'], 'Bronze Membership Card');
      expect(Membership.cardTierIn([tv(), bronze]), MemberTier.bronze);
      expect(
        Membership.cardTierIn([bronze, Membership.cardLine(MemberTier.gold)]),
        MemberTier.gold,
      );
      expect(Membership.cardTierIn([tv()]), isNull);
    });

    test('a bought card upgrades, never downgrades', () {
      final Map<String, dynamic> m = member(MemberTier.blue);
      expect(Membership.upgrade(m, MemberTier.gold), isTrue);
      expect(Membership.tierOf(m), MemberTier.gold);
      expect(Membership.upgrade(m, MemberTier.bronze), isFalse);
      expect(Membership.tierOf(m), MemberTier.gold);
    });

    test('new members start on Blue', () {
      expect(
        Membership.tierOf(Membership.newMember(name: 'Bo', phone: '0770')),
        MemberTier.blue,
      );
    });

    testWidgets('no member on the sale: link an existing member', (
      tester,
    ) async {
      final _FakeSender sender = _FakeSender();
      MemberCodes.sender = sender;
      addTearDown(() => MemberCodes.sender = const DeviceAppCodeSender());
      Members.members.add(member(MemberTier.blue));
      bool? linked;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (c) => ElevatedButton(
                onPressed: () async =>
                    linked = await linkMemberForCard(c, MemberTier.gold),
                child: const Text('checkout'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('checkout'));
      await tester.pumpAndSettle();
      expect(find.text('Who is the Gold card for?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('link-existing-member')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('link-card-number')),
        'm-000000000001',
      );
      await tester.tap(find.byKey(const Key('link-card-confirm')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('channel-phone')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('member-code-field')),
        sender.codes.single,
      );
      await tester.tap(find.byKey(const Key('member-code-confirm')));
      await tester.pumpAndSettle();
      expect(linked, isTrue);
      expect(Cart.member?['name'], 'Ann');
    });

    testWidgets('policy dialog: Gold is locked until Bronze is on', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Membership.policy.value = const MembershipPolicy(
        membershipOn: true,
        minSpend: 0,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (c) => ElevatedButton(
                onPressed: () => showMembershipPolicyDialog(c),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('gold-needs-bronze')), findsOneWidget);
      expect(
        tester
            .widget<SwitchListTile>(find.byKey(const Key('gold-toggle')))
            .onChanged,
        isNull,
      );

      await tester.tap(find.byKey(const Key('bronze-toggle')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('policy-save')));
      await tester.pump();
      expect(find.byKey(const Key('policy-error')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('bronze-price')), '10');
      await tester.enterText(find.byKey(const Key('bronze-extra')), '5');
      await tester.tap(find.byKey(const Key('gold-toggle')));
      await tester.pump();
      await tester.enterText(find.byKey(const Key('gold-price')), '25');
      await tester.enterText(find.byKey(const Key('gold-extra')), '5');
      await tester.tap(find.byKey(const Key('policy-save')));
      await tester.pumpAndSettle();
      final MembershipPolicy p = Membership.policy.value;
      expect(p.bronzeOn && p.goldOn, isTrue);
      expect(p.extraPercentOf(MemberTier.gold), 10);
      expect(p.purchasableTiers, [MemberTier.bronze, MemberTier.gold]);
    });
  });
}
