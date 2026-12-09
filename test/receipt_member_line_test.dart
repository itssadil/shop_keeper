// Receipts show the member as "Sami · Gold (m-945432610519)" on its own
// line, without a "Member" label, on the preview, PDF, web HTML and
// Bluetooth / network ESC/POS, on 58 mm, 80 mm and A4.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/pdf_receipt.dart';
import 'package:shopkeeper/printing/print_html.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/widgets/receipt_view.dart';

import 'receipt_black_copies_test.dart' show contentStreams;

const String card = 'm-945432610519';
const String line = 'Sami · Gold ($card)';

ReceiptData sale({String? tier = 'gold'}) => ReceiptData.fromSale({
  'receiptNumber': 'SK091226-XFSQ-0004',
  'completedAt': DateTime(2026, 12, 9, 14, 5),
  'items': [
    {'name': 'Soap', 'price': 2.0, 'quantity': 1},
  ],
  'subtotal': 2.0,
  'tax': 0.0,
  'grandTotal': 2.0,
  'amountTendered': 2.0,
  'memberId': 'id-sami',
  'memberName': 'Sami',
  'memberTier': ?tier,
  'memberCard': card,
}, currencySymbol: '£');

void main() {
  test('the row: details only, no label', () {
    final ReceiptData r = sale();
    expect(r.meta.where((m) => m.label == 'Member'), isEmpty);
    final ReceiptRow m = r.meta.singleWhere((m) => m.label.contains(card));
    expect(m.label, line);
    expect(m.value, isEmpty);
    expect(r.plainLines, contains(line));
    expect(r.plainLines.join('\n'), isNot(contains('Member')));
    // Without a tier: name and card only.
    expect(sale(tier: null).plainLines, contains('Sami ($card)'));
  });

  test('no member, no line', () {
    final ReceiptData r = ReceiptData.fromSale({
      'receiptNumber': 'R-1',
      'items': const [],
      'subtotal': 1.0,
      'tax': 0.0,
      'grandTotal': 1.0,
    });
    expect(r.plainLines.where((l) => l.contains('m-')), isEmpty);
  });

  for (final (String name, Size size) in [
    ('58 mm phone', const Size(260, 1200)),
    ('80 mm / wide', const Size(420, 1200)),
    ('A4 / desktop', const Size(900, 1200)),
  ]) {
    testWidgets('preview $name: the member line, no label, left-aligned', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: SingleChildScrollView(child: ReceiptView(data: sale())),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text(line), findsOneWidget);
      expect(find.text('Member'), findsNothing);
      expect(find.textContaining('Member'), findsNothing);
      // Starts where the other labels start ("Receipt", "Date").
      expect(
        tester.getTopLeft(find.text(line)).dx,
        closeTo(tester.getTopLeft(find.text('Date')).dx, 1),
      );
    });
  }

  for (final PaperWidth paper in PaperWidth.values) {
    test('PDF ${paper.name}: the member, no label', () async {
      final Uint8List pdf = await buildPdfReceipt(
        sale(),
        paper: paper,
        target: paper == PaperWidth.mm58
            ? PdfPageFormat(58 * PdfPageFormat.mm, 210 * PdfPageFormat.mm)
            : null,
      );
      final String s = contentStreams(pdf).join('\n');
      expect(s, contains('(Sami)'));
      expect(s, contains('(Gold)'));
      expect(s, contains(card));
      expect(s, isNot(contains('Member')));
    });

    test('web ${paper.name}: the member, no label', () {
      final String html = PrintHtml.receipt(sale(), paper);
      expect(html, contains('<div class="row"><span>$line</span></div>'));
      expect(html, isNot(contains('>Member<')));
      expect(html, isNot(contains('Member')));
    });

    test('Bluetooth / network ${paper.name}: one left-aligned line', () {
      final String s = String.fromCharCodes(buildEscPosReceipt(sale(), paper));
      expect(s, isNot(contains('Member')));
      final List<String> lines = s.split('\n');
      final String member = lines.singleWhere((l) => l.contains(card));
      expect(member, contains('Sami'));
      expect(member, contains('Gold'));
      // Flush left (after any ESC/POS codes), not pushed right.
      expect(
        member.replaceAll(RegExp(r'[\x00-\x1f]..?'), ''),
        startsWith('Sami'),
      );
    });
  }

  test('58 mm ESC/POS: fits the 32 columns', () {
    final String s = String.fromCharCodes(
      buildEscPosReceipt(sale(), PaperWidth.mm58),
    );
    final String member = s.split('\n').singleWhere((l) => l.contains(card));
    expect(member.length, lessThanOrEqualTo(32 + 8)); // codes + 32 columns
  });
}
