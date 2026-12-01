import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/members/member_card_view.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/barcode_label.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';

Map<String, dynamic> ann({String tier = 'gold'}) => {
  'memberId': 'id-1',
  'barcode': 'm-84920878320947',
  'name': 'Ann Lee',
  'phone': '+880 1712-345667',
  // With a phone, the card shows the phone, not the email.
  'email': 'ann@example.com',
  'tier': tier,
};

void main() {
  setUp(() {
    StoreProfileState.notifier.value = const StoreProfile(name: 'Sonia Store');
  });

  test('card details: shop, tier, member, masked phone, number', () {
    final MemberCardInfo card = memberCardInfo(ann());
    expect(card.storeName, 'Sonia Store');
    expect(card.tier, MemberTier.gold);
    expect(card.tierTitle, 'GOLD CARD');
    expect(card.memberName, 'Ann Lee');
    expect(card.contact, '+880********67');
    expect(card.cardNumber, 'm-84920878320947');
    expect(MemberCardInfo.maskPhone('07700 900123'), '0770*****23');
    expect(MemberCardInfo.maskPhone(''), '');
    // Without a phone: the masked email.
    expect(
      memberCardInfo({...ann()}..remove('phone')).contact,
      'a***@example.com',
    );
    expect(
      memberCardInfo(
        {...ann()}
          ..remove('phone')
          ..remove('email'),
      ).contact,
      '',
    );
    expect(MemberCardInfo.maskEmail('ann@mail.com'), 'a***@mail.com');
    expect(memberCardInfo(ann(tier: 'bronze')).tierTitle, 'BRONZE CARD');
    expect(memberCardInfo({...ann()}..remove('tier')).tierTitle, 'BLUE CARD');
  });

  test('each tier has its own colours', () {
    final Set<int> tops = {
      for (final MemberTier t in MemberTier.values) CardColours.of(t).top,
    };
    expect(tops, hasLength(3));
  });

  test('thermal card follows the layout line by line', () {
    final MemberCardInfo card = memberCardInfo(ann());
    final List<String> lines = memberCardTicketLines(card, PaperWidth.mm58);
    expect(lines, [
      '=' * 32,
      'SONIA STORE            GOLD CARD',
      '-' * 32,
      'Shopkeeper',
      '-' * 32,
      'Ann Lee',
      '+880********67',
      '-' * 32,
    ]);
    final String ticket = String.fromCharCodes(
      buildEscPosLabels(
        BarcodeLabel(name: 'Ann Lee', barcode: card.cardNumber, card: card),
        paper: PaperWidth.mm58,
      ),
    );
    for (final String l in lines) {
      expect(ticket, contains(l));
    }
    expect(ticket, contains('m-84920878320947'));
  });

  test('PDF card: one credit-card-size page per copy', () async {
    final MemberCardInfo card = memberCardInfo(ann());
    final bytes = await buildPdfLabels(
      BarcodeLabel(name: 'Ann Lee', barcode: card.cardNumber, card: card),
      copies: 2,
    );
    final String pdf = String.fromCharCodes(bytes);
    expect(pdf, startsWith('%PDF-'));
    expect(
      RegExp(r'/MediaBox ?\[0 0 242\.6\d* 153\.0\d*').allMatches(pdf).length,
      2,
    );
  });

  for (final MemberTier tier in MemberTier.values) {
    testWidgets('${tier.label} card on screen', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () =>
                    showMemberCardSheet(context, ann(tier: tier.name)),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Membership card'), findsOneWidget);
      expect(find.byKey(Key('member-card-${tier.name}')), findsOneWidget);
      expect(find.text('SONIA STORE'), findsOneWidget);
      expect(find.text('${tier.label.toUpperCase()} CARD'), findsOneWidget);
      expect(find.text('Shopkeeper'), findsOneWidget);
      expect(find.text('Ann Lee'), findsOneWidget);
      expect(find.text('+880********67'), findsOneWidget);
      expect(
        find.textContaining('@'),
        findsNothing,
        reason: 'phone shown, not the email',
      );
      expect(find.text('m-84920878320947'), findsOneWidget);
      expect(find.text('Print 1'), findsOneWidget);
    });
  }
}
