// Members → Print barcode: a plain label with the member's name and `m-`
// card barcode (no price, not the card artwork), next to the card button,
// printed through the same label pipeline as products.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:shopkeeper/members/member_card_view.dart';
import 'package:shopkeeper/members/members_screen.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/barcode_label.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/print_html.dart';
import 'package:shopkeeper/printing/receipt_printer.dart';
import 'package:shopkeeper/utils/lists.dart';

import 'barcode_label_no_price_test.dart' show price, withoutBarcodes;
import 'membership_test.dart' show member, pumpHost;
import 'receipt_black_copies_test.dart' show contentStreams;

const String code = 'm-027828398290';

void main() {
  setUp(() {
    Members.members.clear();
    History.historyNotifier.value = [];
    Membership.policy.value = const MembershipPolicy(
      membershipOn: true,
      minSpend: 0,
    );
  });
  tearDown(Members.members.clear);

  Future<void> openMembers(WidgetTester tester) async {
    await pumpHost(
      tester,
      (context) => ElevatedButton(
        onPressed: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const MembersScreen())),
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('Print barcode sits next to the card button and opens a '
      'plain label', (tester) async {
    Members.members.add(member(name: 'Ann Lee', barcode: code));
    await openMembers(tester);

    final Finder cardButton = find.byKey(const Key('card-$code'));
    final Finder barcodeButton = find.byKey(const Key('member-barcode-$code'));
    expect(cardButton, findsOneWidget);
    expect(barcodeButton, findsOneWidget);
    expect(tester.widget<IconButton>(barcodeButton).tooltip, 'Print barcode');
    // Right after the card button, on the same row.
    final Offset card = tester.getCenter(cardButton);
    final Offset bar = tester.getCenter(barcodeButton);
    expect(bar.dy, closeTo(card.dy, 1));
    expect(bar.dx, greaterThan(card.dx));
    expect(bar.dx - card.dx, lessThan(60));

    await tester.tap(barcodeButton);
    await tester.pumpAndSettle();
    final Finder sheet = find.byKey(const Key('print-barcode-sheet'));
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text('Ann Lee')),
      findsOneWidget,
    );
    expect(find.text('Membership card'), findsNothing, reason: 'a label');
    expect(find.text('Print 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the card button still opens the membership card', (
    tester,
  ) async {
    Members.members.add(member(name: 'Ann Lee', barcode: code));
    await openMembers(tester);
    await tester.tap(find.byKey(const Key('card-$code')));
    await tester.pumpAndSettle();
    expect(find.text('Membership card'), findsOneWidget);
  });

  testWidgets('fits a 360 px phone row', (tester) async {
    Members.members.add(member(name: 'Ann Lee', barcode: code));
    await openMembers(tester);
    tester.view.physicalSize = const Size(360, 780);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('member-barcode-$code')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Print sends the member name and m- code, no card', (
    tester,
  ) async {
    final List<(BarcodeLabel, int)> printed = [];
    final Map<String, dynamic> ann = member(name: 'Ann Lee', barcode: code);
    await pumpHost(
      tester,
      (context) => ElevatedButton(
        onPressed: () => showMemberBarcodeSheet(
          context,
          ann,
          printer: (label, copies) async {
            printed.add((label, copies));
            return const PrintResult.ok('ok');
          },
        ),
        child: const Text('open'),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('print-count-plus')));
    await tester.pump();
    await tester.tap(find.text('Print 2'));
    await tester.pumpAndSettle();
    expect(printed, hasLength(1));
    final (BarcodeLabel label, int copies) = printed.single;
    expect(label.name, 'Ann Lee');
    expect(label.barcode, code);
    expect(label.card, isNull);
    expect(copies, 2);
  });

  group('the label on every print path', () {
    const BarcodeLabel label = BarcodeLabel(name: 'Ann Lee', barcode: code);
    final PdfPageFormat pos58 = PdfPageFormat(
      58 * PdfPageFormat.mm,
      210 * PdfPageFormat.mm,
    );

    for (final PaperWidth paper in PaperWidth.values) {
      test('PDF ${paper.name}: name and code, no price', () async {
        final Uint8List pdf = await buildPdfLabels(
          label,
          paper: paper,
          target: paper == PaperWidth.mm58 ? pos58 : null,
        );
        final String text = contentStreams(pdf).join('\n');
        expect(text, contains('(Ann)'));
        expect(text, contains('(Lee)'));
        expect(text, contains(code));
        final String shown = [
          for (final Match m in RegExp(
            r'\(([^)]*)\)\s*\]?\s*TJ?',
          ).allMatches(text))
            m[1]!,
        ].join(' ');
        expect(shown, isNot(matches(price)), reason: shown);
        // A label page on the roll, not the credit-card page.
        expect(text, isNot(contains('CARD')));
      });

      test('web ${paper.name}: name and code, no price', () {
        final String html = PrintHtml.labels(label, 1, paper);
        expect(html, contains('class="name">Ann Lee<'));
        expect(html, contains('<svg viewBox='));
        expect(html, contains(code));
        expect(
          html
              .substring(html.indexOf('<body>'))
              .replaceAll(RegExp(r'<svg.*?</svg>'), ''),
          isNot(matches(price)),
        );
        expect(html, isNot(contains('<img')), reason: 'not the card image');
      });

      test('Bluetooth / network ${paper.name}: name, barcode inside the '
          'head, no price', () {
        final Uint8List b = buildEscPosLabels(label, paper: paper);
        final String s = latin1.decode(b);
        expect(s, contains('Ann Lee'));
        // 14 characters: the printer's own CODE128 fits even 58 mm.
        final ({bool native, int dots}) plan = EscPosBuilder.barcodePlan(
          code,
          paper.dots,
        );
        expect(plan.native, isTrue);
        expect(plan.dots, lessThanOrEqualTo(paper.dots));
        expect(s, contains(latin1.decode(EscPosBuilder.code128Payload(code))));
        expect(withoutBarcodes(b), isNot(matches(price)));
        expect(s, isNot(contains('====')), reason: 'not the card ticket');
      });
    }
  });
}
