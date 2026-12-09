import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/branding/brand.dart';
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
    // Its barcode: 16 characters are too wide for the printer's own CODE128
    // on 58 mm, so the bars print as an image with the number below.
    expect(
      ticket,
      contains(String.fromCharCodes([0x1D, 0x76, 0x30, 0, 48, 0])),
    );
    expect(ticket, contains('m-84920878320947\n'));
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

  group('Brand name', () {
    tearDown(Brand.reset);

    test('one built-in name, used by the card', () {
      expect(Brand.defaultName, 'Shopkeeper');
      expect(memberCardInfo(ann()).brand, Brand.defaultName);
    });

    test('the database can override it (config/brand.name)', () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      await db.collection('config').doc('brand').set({'name': 'ShopKeep'});
      await Brand.load(db);
      expect(Brand.name, 'ShopKeep');
      expect(memberCardInfo(ann()).brand, 'ShopKeep');
      final List<String> ticket = memberCardTicketLines(
        memberCardInfo(ann()),
        PaperWidth.mm58,
      );
      expect(ticket, contains('ShopKeep'));
    });

    test('missing, empty or unreachable: the built-in name', () async {
      await Brand.load(FakeFirebaseFirestore());
      expect(Brand.name, Brand.defaultName);
      Brand.apply('   ');
      expect(Brand.name, Brand.defaultName);
      await Brand.load(null);
      expect(Brand.name, Brand.defaultName);
    });
  });

  group('Card design', () {
    Future<void> pumpCard(
      WidgetTester tester,
      double width, {
      MemberTier tier = MemberTier.gold,
    }) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  MemberCardView(card: memberCardInfo(ann(tier: tier.name))),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final double width in [360.0, 1280.0]) {
      testWidgets('credit-card proportions at ${width.toInt()} px', (
        tester,
      ) async {
        await pumpCard(tester, width);
        expect(tester.takeException(), isNull, reason: 'no overflow');
        final Size frame = tester.getSize(
          find.byKey(const Key('member-card-frame')),
        );
        expect(frame.width / frame.height, closeTo(85.6 / 54, 0.01));
        expect(frame.width, lessThanOrEqualTo(380));
        expect(frame.width, lessThanOrEqualTo(width - 32));
        if (width > 1000) {
          // Centred on a wide screen.
          final Offset centre = tester.getCenter(
            find.byKey(const Key('member-card-frame')),
          );
          expect(centre.dx, closeTo(width / 2, 1));
        }
      });
    }

    testWidgets('the brand sits in the exact centre, in the brand font', (
      tester,
    ) async {
      await pumpCard(tester, 1280);
      final Finder face = find.byKey(const Key('member-card-gold'));
      final Finder brand = find.byKey(const Key('member-card-brand'));
      expect(
        tester.getCenter(brand).dx,
        closeTo(tester.getCenter(face).dx, 0.5),
      );
      expect(
        tester.getCenter(brand).dy,
        closeTo(tester.getCenter(face).dy, 0.5),
      );
      final Text text = tester.widget<Text>(brand);
      expect(text.data, Brand.defaultName);
      expect(text.style?.fontFamily, Brand.fontFamily);
      expect(text.textAlign, isNot(TextAlign.right));
    });

    testWidgets('no divider lines; rings, wave and sheen instead', (
      tester,
    ) async {
      await pumpCard(tester, 360);
      final Finder face = find.byKey(const Key('member-card-gold'));
      expect(
        find.descendant(of: face, matching: find.byType(Divider)),
        findsNothing,
      );
      // No thin full-width rule containers either.
      final Iterable<Container> rules = tester
          .widgetList<Container>(
            find.descendant(of: face, matching: find.byType(Container)),
          )
          .where((c) => c.constraints?.maxHeight == 1 || c.color != null);
      expect(rules, isEmpty);
      expect(find.byKey(const Key('member-card-accents')), findsOneWidget);
      expect(find.byKey(const Key('member-card-sheen')), findsOneWidget);
    });

    testWidgets('each tier gets its own metallic gradient', (tester) async {
      final Set<String> gradients = {};
      for (final MemberTier tier in MemberTier.values) {
        await pumpCard(tester, 360, tier: tier);
        final Container face = tester.widget<Container>(
          find.byKey(Key('member-card-${tier.name}')),
        );
        final LinearGradient g =
            (face.decoration! as BoxDecoration).gradient! as LinearGradient;
        expect(g.colors, hasLength(3));
        gradients.add(g.colors.toString());
      }
      expect(gradients, hasLength(3));
    });
  });

  test('PDF card embeds the brand font', () async {
    final MemberCardInfo card = memberCardInfo(ann());
    final bytes = await buildPdfLabels(
      BarcodeLabel(name: 'Ann Lee', barcode: card.cardNumber, card: card),
    );
    expect(String.fromCharCodes(bytes), contains('Pacifico'));
  });
}
