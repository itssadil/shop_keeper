import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/product_list_tile_card.dart';
import 'package:shopkeeper/widgets/receipt_view.dart';

Map<String, dynamic> mango({
  bool membersOnly = false,
  double discount = 5,
  int qty = 1,
}) => {
  'type': 'product',
  'name': 'Mango',
  'barcode': '2026',
  'price': 25.0,
  'ogPrice': 15.0,
  'stock': 9,
  'quantity': qty,
  'isSelected': true,
  'discountType': 'percentages',
  'discountValue': discount,
  'membersOnly': membersOnly,
};

Future<void> pumpTile(
  WidgetTester tester,
  Map<String, dynamic> item, {
  required bool cart,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(
        body: ProductListTileCard(
          item: item,
          isForCart: cart,
          onTap: () {},
          onCartAction: () {},
        ),
      ),
    ),
  );
}

/// The struck-through price under the main price, if any.
Finder struck() => find.byKey(const ValueKey('struck-price'));

void main() {
  setUp(() {
    Cart.cart.clear();
    Cart.member = null;
    Membership.policy.value = const MembershipPolicy(membershipOn: true);
    Currencies.selectByCode('GBP');
  });

  group('Product tiles', () {
    testWidgets('catalogue shows a members-only discount as a member price', (
      tester,
    ) async {
      await pumpTile(tester, mango(membersOnly: true), cart: false);
      expect(find.text('Membership Discount: 5% OFF'), findsOneWidget);
      expect(find.text('£23.75'), findsOneWidget);
      expect(find.text('£25.00'), findsOneWidget);
      expect(
        tester.widget<Text>(struck()).style!.decoration,
        TextDecoration.lineThrough,
      );
    });

    testWidgets('an ordinary discount keeps the "Discount" wording', (
      tester,
    ) async {
      await pumpTile(tester, mango(), cart: false);
      expect(find.text('Discount: 5% OFF'), findsOneWidget);
      expect(find.textContaining('Membership'), findsNothing);
    });
  });

  group('Cart line prices', () {
    testWidgets('discounted: new price on top, old price struck through', (
      tester,
    ) async {
      await pumpTile(tester, mango(), cart: true);
      expect(find.text('£23.75'), findsOneWidget);
      expect(tester.widget<Text>(struck()).data, '£25.00');
      expect(
        tester.widget<Text>(struck()).style!.decoration,
        TextDecoration.lineThrough,
      );
    });

    testWidgets('no discount: only the selling price', (tester) async {
      await pumpTile(tester, mango(discount: 0, qty: 2), cart: true);
      expect(find.text('£50.00'), findsOneWidget);
      expect(struck(), findsNothing);
    });

    testWidgets('locked member discount: only the selling price', (
      tester,
    ) async {
      await pumpTile(tester, mango(membersOnly: true), cart: true);
      expect(find.text('£25.00'), findsOneWidget);
      expect(find.text('£23.75'), findsNothing);
      expect(struck(), findsNothing);
      expect(
        find.text('Membership Discount: 5% OFF with a member card'),
        findsOneWidget,
      );
    });

    testWidgets('verified member: member price stacked over the old price', (
      tester,
    ) async {
      Membership.attachToCart({'memberId': 'm1', 'name': 'Ann'});
      await pumpTile(tester, mango(membersOnly: true), cart: true);
      expect(find.text('£23.75'), findsOneWidget);
      expect(tester.widget<Text>(struck()).data, '£25.00');
      expect(find.text('Blue Discount: 5% OFF'), findsOneWidget);
    });
  });

  group('Receipt wording', () {
    ReceiptData receipt({required bool membersOnly, bool member = true}) {
      final Map<String, dynamic> line = mango(membersOnly: membersOnly)
        ..['memberUnlocked'] = membersOnly ? member : null;
      if (!membersOnly) line.remove('memberUnlocked');
      return ReceiptData.fromSale(
        {
          'receiptNumber': 'R-1',
          'completedAt': DateTime(2026, 12, 1, 9),
          'items': [line],
          'subtotal': 25.0,
          'discounts': member ? 1.25 : 0.0,
          'tax': 0.0,
          'grandTotal': member ? 23.75 : 25.0,
          'amountTendered': 25.0,
          if (membersOnly && member) ...{
            'memberId': 'm1',
            'memberName': 'Ann Lee',
            'memberCard': 'm-027828398290',
          },
        },
        profile: const StoreProfile(name: 'Sonia Store'),
        currencySymbol: '£',
      );
    }

    test('a member discount reads "Membership Discount" on every output', () {
      final ReceiptData r = receipt(membersOnly: true);
      final String text = r.plainLines.join('\n');
      expect(text, contains('Blue Discount (-5%) -1.25'));
      expect(text, contains('Member Ann Lee (m-027828398290)'));
      expect(text, isNot(contains('Disc (-5%)')));
      final String ticket = String.fromCharCodes(
        buildEscPosReceipt(r, PaperWidth.mm80),
      );
      expect(ticket, contains('Blue Discount (-5%)'));
    });

    test('an ordinary discount still reads "Disc"', () {
      final String text = receipt(membersOnly: false).plainLines.join('\n');
      expect(text, contains('Disc (-5%) -1.25'));
      expect(text, isNot(contains('Membership Discount')));
    });

    test('a member offer sold without a member shows no discount', () {
      final String text = receipt(
        membersOnly: true,
        member: false,
      ).plainLines.join('\n');
      expect(text, isNot(contains('Discount')));
      expect(text, isNot(contains('Disc (')));
    });

    testWidgets('the on-screen receipt shows "Membership Discount"', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ReceiptView(data: receipt(membersOnly: true)),
            ),
          ),
        ),
      );
      expect(find.textContaining('Blue Discount (-5%)'), findsOneWidget);
    });
  });
}
