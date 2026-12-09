// Barcode labels carry the product name and the barcode (with its digits)
// only, on every print path: no price.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:shopkeeper/printing/barcode_label.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/print_html.dart';

import 'receipt_black_copies_test.dart' show contentStreams;

const BarcodeLabel banana = BarcodeLabel(
  name: 'Banana',
  barcode: '8901000000123',
);

/// Price-looking text: a currency sign or a money amount.
final RegExp price = RegExp(r'[£$€৳]|\b\d+\.\d{2}\b');

/// The ESC/POS bytes as text with every GS k barcode command cut out (its
/// data is binary and may look like anything).
String withoutBarcodes(Uint8List b) {
  final List<int> out = [];
  for (int i = 0; i < b.length; i++) {
    if (i + 3 < b.length &&
        b[i] == 0x1D &&
        b[i + 1] == 0x6B &&
        b[i + 2] == 73) {
      i += 3 + b[i + 3];
      continue;
    }
    out.add(b[i]);
  }
  return latin1.decode(out);
}

void main() {
  for (final PaperWidth paper in PaperWidth.values) {
    for (final PdfPageFormat? target in [null, PdfPageFormat.a4]) {
      final String where = '${paper.name} ${target == null ? 'roll' : 'A4'}';

      test('PDF $where: name and barcode digits, no price', () async {
        final Uint8List pdf = await buildPdfLabels(
          banana,
          copies: 2,
          paper: paper,
          target: target,
        );
        final String text = contentStreams(pdf).join('\n');
        expect(text, contains('(Banana)'));
        // The digits are drawn under the bars, one string per label.
        expect(text, contains('8901000000123'));
        final String shown = [
          for (final Match m in RegExp(r'\(([^)]*)\)\s*Tj').allMatches(text))
            m[1]!,
        ].join(' ');
        expect(shown, isNot(matches(price)), reason: shown);
      });
    }

    test('HTML ${paper.name}: name and barcode digits, no price', () {
      final String html = PrintHtml.labels(banana, 2, paper);
      expect(RegExp('class="name">Banana<').allMatches(html), hasLength(2));
      expect(RegExp('<svg viewBox=').allMatches(html), hasLength(2));
      expect(html, contains('8901000000123'));
      final String body = html.substring(html.indexOf('<body>'));
      expect(
        body.replaceAll(RegExp(r'<svg.*?</svg>'), ''),
        isNot(matches(price)),
      );
      expect(html, isNot(contains('caption')));
    });

    test('ESC/POS ${paper.name}: name and CODE128, no price', () {
      final Uint8List b = buildEscPosLabels(banana, copies: 2, paper: paper);
      final String s = latin1.decode(b, allowInvalid: true);
      expect(RegExp('Banana').allMatches(s), hasLength(2));
      // GS k 73 (CODE128) with the number printed below (GS H 2).
      expect(RegExp('\x1Dk\x49').allMatches(s), hasLength(2));
      // The barcode's data (its digits are printed below it by the printer).
      expect(
        s,
        contains(latin1.decode(EscPosBuilder.code128Payload('8901000000123'))),
      );
      expect(withoutBarcodes(b), isNot(matches(price)));
    });
  }

  test('a label has no price field to fill', () {
    // name, barcode and the optional membership card: nothing else.
    const BarcodeLabel l = BarcodeLabel(name: 'Soap', barcode: '501');
    expect(l.card, isNull);
    expect(
      File('lib/printing/barcode_label.dart').readAsStringSync(),
      isNot(contains('caption')),
    );
  });
}
