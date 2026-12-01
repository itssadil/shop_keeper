import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/members/member_card_view.dart';
import 'package:shopkeeper/printing/barcode_label.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';

Map<String, dynamic> ann() => {
  'memberId': 'id-1',
  'barcode': 'm-027828398290',
  'name': 'Ann Lee',
  'phone': '07700 900123',
  'email': 'ann@example.com',
};

void main() {
  setUp(() {
    StoreProfileState.notifier.value = const StoreProfile(name: 'Sonia Store');
  });

  test('card details use the shop name, member and grouped number', () {
    final MemberCardInfo card = memberCardInfo(ann());
    expect(card.storeName, 'Sonia Store');
    expect(card.memberName, 'Ann Lee');
    expect(card.cardNumber, 'm-027828398290');
    expect(card.formattedNumber, 'm-0278 2839 8290');
    expect(card.contact, '•••• 0123');
  });

  test(
    'a card prints as a card-size PDF and a branded thermal ticket',
    () async {
      final BarcodeLabel label = BarcodeLabel(
        name: 'Ann Lee',
        barcode: 'm-027828398290',
        card: memberCardInfo(ann()),
      );
      final bytes = await buildPdfLabels(label, copies: 2);
      final String pdf = String.fromCharCodes(bytes);
      expect(pdf, startsWith('%PDF-'));
      // Two credit-card-size pages (85.6 x 54 mm = 242.6 x 153.1 pt).
      expect(
        RegExp(r'/MediaBox ?\[0 0 242\.6\d* 153\.0\d*').allMatches(pdf).length,
        2,
      );

      final String ticket = String.fromCharCodes(buildEscPosLabels(label));
      expect(ticket, contains('SONIA STORE'));
      expect(ticket, contains(MemberCardInfo.badge));
      expect(ticket, contains('Ann Lee'));
      expect(ticket, contains('m-027828398290'));
      expect(ticket, contains('**** 0123'));
    },
  );

  testWidgets('member card sheet shows the branded card', (tester) async {
    tester.view.physicalSize = const Size(700, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showMemberCardSheet(context, ann()),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Membership card'), findsOneWidget);
    expect(find.byKey(const Key('member-card')), findsOneWidget);
    expect(find.text('SONIA STORE'), findsOneWidget);
    expect(find.text(MemberCardInfo.badge), findsOneWidget);
    expect(find.text('Ann Lee'), findsOneWidget);
    expect(find.text('m-0278 2839 8290'), findsOneWidget);
    expect(find.text('Number of cards'), findsOneWidget);
    expect(find.text('Print 1'), findsOneWidget);
  });
}
