// Receipt and barcode label printing: nothing past the print head's right
// edge (Windows thermal drivers), labels upright and real size on A4/Letter
// (the web's print dialog), clean ESC/POS lines, and one job at a time.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:shopkeeper/printing/barcode_label.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/pdf_receipt.dart';
import 'package:shopkeeper/printing/print_html.dart';
import 'package:shopkeeper/printing/print_layout.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/printing/receipt_printer.dart';
import 'package:shopkeeper/printing/web_print.dart';

const double mm = PdfPageFormat.mm;

/// A receipt like the demo shop's, with the long lines that used to fall
/// off the right edge.
ReceiptData receipt({int items = 3}) => ReceiptData(
  storeName: 'Demo Corner Shop',
  headerLines: const [
    '12 High Street, Anytown AB1 2CD',
    'Tel 01234 567890 · hello@democornershop.example',
    'VAT GB123456789',
  ],
  seal: null,
  meta: const [
    ReceiptRow('Receipt', 'DM-000123'),
    ReceiptRow('Date', '09/12/2026 14:05'),
    ReceiptRow('Till', 'Front counter till'),
  ],
  items: [
    for (int i = 0; i < items; i++)
      ReceiptItem(
        name: 'Wireless Headphones with a long name $i',
        quantity: 2,
        total: '£2540.00',
      ),
  ],
  appliedDiscounts: const [],
  totals: const [
    ReceiptRow('Subtotal', '£7620.00'),
    ReceiptRow('VAT (20% incl.)', '£1270.00'),
  ],
  grandTotal: const ReceiptRow('TOTAL', '£7620.00', bold: true),
  payment: const [
    ReceiptRow('Payment', 'Cash'),
    ReceiptRow('Tendered', '£8000.00'),
    ReceiptRow('Change due', '£380.00'),
  ],
  sections: const [],
  footerLines: const [
    'Returns within 30 days with this receipt',
    'Thank you for shopping with us!',
  ],
  barcode: 'DM-000123',
);

const BarcodeLabel banana = BarcodeLabel(
  name: 'Banana',
  barcode: '8901000000123',
);

/// Each page's MediaBox [width, height] in points, in order.
List<List<double>> mediaBoxes(Uint8List pdf) {
  final String s = latin1.decode(pdf);
  return [
    for (final Match m in RegExp(
      r'/MediaBox\s*\[\s*0\s+0\s+([\d.]+)\s+([\d.]+)\s*\]',
    ).allMatches(s))
      [double.parse(m[1]!), double.parse(m[2]!)],
  ];
}

bool rotated(Uint8List pdf) => latin1.decode(pdf).contains('/Rotate');

/// A 72 mm × 297 mm page: what Windows thermal drivers commonly report.
final PdfPageFormat driver72 = PdfPageFormat(72 * mm, 297 * mm);

void main() {
  group('PrintLayout', () {
    test('saved PDF: the paper width, content inside the head', () {
      final PrintLayout l80 = PrintLayout.of(PaperWidth.mm80);
      expect(l80.sheet, isFalse);
      expect(l80.page.width, closeTo(80 * mm, 0.01));
      expect(l80.contentWidth, closeTo(72 * mm, 0.01));
      expect(l80.page.marginLeft, closeTo(4 * mm, 0.01));
      expect(l80.page.marginRight, closeTo(4 * mm, 0.01));
      expect(l80.page.height, double.infinity);

      final PrintLayout l58 = PrintLayout.of(PaperWidth.mm58);
      expect(l58.page.width, closeTo(58 * mm, 0.01));
      expect(l58.contentWidth, closeTo(48 * mm, 0.01));
    });

    test('a driver page as wide as the head: content fits inside it '
        '(the old 80 mm layout ran 4 mm off the right edge)', () {
      for (final PaperWidth paper in PaperWidth.values) {
        for (final PdfPageFormat target in [
          driver72,
          PdfPageFormat(48 * mm, 200 * mm),
          PdfPageFormat.roll80,
          PdfPageFormat.roll57,
        ]) {
          final PrintLayout l = PrintLayout.of(paper, target: target);
          expect(l.sheet, isFalse);
          expect(l.page.width, target.width);
          final double right = l.page.marginLeft + l.contentWidth;
          expect(
            right,
            lessThanOrEqualTo(target.width - PrintLayout.minSide + 0.01),
          );
          expect(
            l.page.marginLeft,
            greaterThanOrEqualTo(PrintLayout.minSide - 0.01),
          );
          expect(
            l.contentWidth,
            lessThanOrEqualTo(PrintLayout.printableWidth(paper) + 0.01),
          );
        }
      }
    });

    test('A4/Letter (the web dialog): portrait, real size, centred', () {
      for (final PdfPageFormat target in [
        PdfPageFormat.a4,
        PdfPageFormat.letter,
        PdfPageFormat.a4.landscape,
      ]) {
        final PrintLayout l = PrintLayout.of(PaperWidth.mm80, target: target);
        expect(l.sheet, isTrue);
        expect(l.page.width, lessThan(l.page.height), reason: 'upright');
        expect(l.contentWidth, closeTo(72 * mm, 0.01), reason: 'real size');
        expect(l.page.marginLeft, closeTo(l.page.marginRight, 0.01));
      }
    });

    test('the barcode always fits the column', () {
      for (final PaperWidth paper in PaperWidth.values) {
        for (final PdfPageFormat? target in [
          null,
          driver72,
          PdfPageFormat(44 * mm, 100 * mm),
          PdfPageFormat.a4,
        ]) {
          final PrintLayout l = PrintLayout.of(paper, target: target);
          final double w = PrintLayout.barcodeWidthFor(
            '261209XFSQ004',
            l.contentWidth,
          )!;
          expect(w, lessThanOrEqualTo(l.contentWidth));
          expect(w, greaterThan(15 * mm));
        }
      }
    });
  });

  group('receipt PDF', () {
    test('on the driver\'s page: its width, one page, not rotated', () async {
      final Uint8List pdf = await buildPdfReceipt(receipt(), target: driver72);
      final List<List<double>> boxes = mediaBoxes(pdf);
      expect(boxes, hasLength(1));
      expect(boxes.single[0], closeTo(72 * mm, 0.1));
      expect(rotated(pdf), isFalse);
    });

    test('a saved PDF keeps the paper width', () async {
      for (final PaperWidth paper in PaperWidth.values) {
        final Uint8List pdf = await buildPdfReceipt(receipt(), paper: paper);
        expect(
          mediaBoxes(pdf).single[0],
          closeTo(PrintLayout.paperWidth(paper), 0.1),
        );
      }
    });

    test('on A4: portrait pages, a long receipt runs on', () async {
      final Uint8List pdf = await buildPdfReceipt(
        receipt(items: 120),
        target: PdfPageFormat.a4,
      );
      final List<List<double>> boxes = mediaBoxes(pdf);
      expect(boxes.length, greaterThan(1));
      for (final List<double> b in boxes) {
        expect(b[0], closeTo(PdfPageFormat.a4.width, 0.1));
        expect(b[0], lessThan(b[1]));
      }
      expect(rotated(pdf), isFalse);
    });
  });

  group('barcode label PDF', () {
    test('on a roll: one label per copy, the driver\'s width', () async {
      final Uint8List pdf = await buildPdfLabels(
        banana,
        copies: 3,
        target: driver72,
      );
      final List<List<double>> boxes = mediaBoxes(pdf);
      expect(boxes, hasLength(3));
      for (final List<double> b in boxes) {
        expect(b[0], closeTo(72 * mm, 0.1));
      }
    });

    test('on A4 (the web): upright, real size, several to a page — '
        'not one huge sideways barcode', () async {
      final Uint8List pdf = await buildPdfLabels(
        banana,
        copies: 6,
        target: PdfPageFormat.a4,
      );
      final List<List<double>> boxes = mediaBoxes(pdf);
      expect(boxes, hasLength(1), reason: 'six labels share one sheet');
      expect(boxes.single[0], lessThan(boxes.single[1]));
      expect(rotated(pdf), isFalse);
      // Real size: the bars are a few centimetres, not the sheet.
      final PrintLayout l = PrintLayout.of(
        PaperWidth.mm80,
        target: PdfPageFormat.a4,
      );
      expect(
        PrintLayout.barcodeWidthFor(banana.barcode, l.contentWidth),
        lessThan(60 * mm),
      );
      expect(labelBarcodeHeight, lessThan(20 * mm));
    });

    test('a 58 mm roll: the barcode fits a 48 mm head', () async {
      final PrintLayout l = PrintLayout.of(
        PaperWidth.mm58,
        target: PdfPageFormat(48 * mm, 100 * mm),
      );
      expect(
        PrintLayout.barcodeWidthFor(banana.barcode, l.contentWidth),
        lessThanOrEqualTo(l.contentWidth),
      );
      final Uint8List pdf = await buildPdfLabels(
        banana,
        paper: PaperWidth.mm58,
        target: PdfPageFormat(48 * mm, 100 * mm),
      );
      expect(mediaBoxes(pdf).single[0], closeTo(48 * mm, 0.1));
    });
  });

  group('ESC/POS receipt', () {
    /// The printed text lines, with their width in characters (double for
    /// lines in large print).
    List<(String, int)> lines(Uint8List bytes) {
      final List<(String, int)> out = [];
      final StringBuffer line = StringBuffer();
      bool large = false;
      int i = 0;
      while (i < bytes.length) {
        final int b = bytes[i];
        if (b == 0x1B) {
          final int c = bytes[i + 1];
          i += c == 0x40 ? 2 : 3; // ESC @ / ESC x n
        } else if (b == 0x1C) {
          i += 2; // FS .
        } else if (b == 0x1D) {
          final int c = bytes[i + 1];
          if (c == 0x21) large = bytes[i + 2] != 0;
          if (c == 0x56) {
            i += 4;
          } else if (c == 0x6B) {
            i += 4 + bytes[i + 3];
          } else {
            i += 3;
          }
        } else if (b == 0x0A) {
          final String s = line.toString();
          out.add((s, s.length * (large ? 2 : 1)));
          line.clear();
          i++;
        } else {
          line.writeCharCode(b);
          i++;
        }
      }
      return out;
    }

    test('starts by turning Chinese double-byte mode off', () {
      final Uint8List bytes = buildEscPosReceipt(receipt(), PaperWidth.mm80);
      expect(bytes.sublist(0, 4), [0x1B, 0x40, 0x1C, 0x2E]);
      expect(EscPosBuilder.init, containsAllInOrder([0x1B, 0x4D, 0]));
    });

    for (final PaperWidth paper in PaperWidth.values) {
      test('${paper.name}: no line wider than the paper, amounts flush '
          'right', () {
        final List<(String, int)> ls = lines(
          buildEscPosReceipt(receipt(), paper),
        );
        for (final (String s, int w) in ls) {
          expect(w, lessThanOrEqualTo(paper.columns), reason: '"$s"');
        }
        String lineFor(String label) =>
            ls.firstWhere((l) => l.$1.startsWith(label)).$1;
        for (final String label in [
          'Receipt',
          'Date',
          'Till',
          'Subtotal',
          'TOTAL',
          'Payment',
          'Tendered',
          'Change due',
        ]) {
          final String l = lineFor(label);
          expect(l.length, paper.columns, reason: label);
          expect(l.trimRight(), l, reason: '$label: value at the right edge');
          expect(l, isNot(contains('[')));
        }
        // "£" is one byte (0x9C) in its column, not a stray bracket.
        expect(
          lineFor('TOTAL'),
          endsWith('${String.fromCharCode(0x9C)}7620.00'),
        );
      });
    }
  });

  group('one print job at a time', () {
    test('a second print while one is running is turned away', () async {
      final ReceiptPrinter p = ReceiptPrinter.instance;
      final Completer<PrintResult> first = Completer<PrintResult>();
      int jobs = 0;
      final Future<PrintResult> a = p.exclusive(() {
        jobs++;
        return first.future;
      });
      expect(p.busy, isTrue);
      final PrintResult b = await p.exclusive(() async {
        jobs++;
        return const PrintResult.ok('printed twice');
      });
      expect(b.success, isFalse);
      expect(b.message, contains('Already printing'));
      first.complete(const PrintResult.ok('done'));
      expect((await a).success, isTrue);
      expect(p.busy, isFalse);
      expect(jobs, 1);
      // Afterwards printing works again.
      final PrintResult c = await p.exclusive(
        () async => const PrintResult.ok('next'),
      );
      expect(c.success, isTrue);
    });

    test('a failing job frees the printer', () async {
      final ReceiptPrinter p = ReceiptPrinter.instance;
      await expectLater(
        p.exclusive(() async => throw StateError('boom')),
        throwsStateError,
      );
      expect(p.busy, isFalse);
    });
  });

  group('Goojprt PT-210 / POS-58 (58 mm, 48 mm head)', () {
    /// The paper Chrome and Windows show for it: 58 × 210 mm.
    final PdfPageFormat pos58 = PdfPageFormat(58 * mm, 210 * mm);

    test('no margins reported: the column fits a head at the left edge '
        '(0–48 mm) and a centred one (5–53 mm)', () {
      final (double lo, double hi) = PrintLayout.rollColumn(
        PaperWidth.mm58,
        58 * mm,
        pos58,
      );
      expect(lo, greaterThanOrEqualTo(5 * mm));
      expect(hi, lessThanOrEqualTo(48 * mm));
      expect(hi - lo, greaterThan(40 * mm), reason: 'still readable');
      final PrintLayout l = PrintLayout.of(PaperWidth.mm58, target: pos58);
      expect(l.page.marginLeft, closeTo(lo, 0.01));
      expect(l.page.marginLeft + l.contentWidth, closeTo(hi, 0.01));
      expect(
        PrintLayout.barcodeWidthFor(banana.barcode, l.contentWidth),
        lessThanOrEqualTo(l.contentWidth),
      );
    });

    test('margins reported by the driver are honoured', () {
      // Printable 0–48 mm (left-anchored head).
      final (double a, double b) = PrintLayout.rollColumn(
        PaperWidth.mm58,
        58 * mm,
        PdfPageFormat(58 * mm, 210 * mm, marginLeft: 0, marginRight: 10 * mm),
      );
      expect(a, greaterThanOrEqualTo(0));
      expect(b, lessThanOrEqualTo(48 * mm));
      // Printable 5–53 mm (centred head).
      final (double c, double d) = PrintLayout.rollColumn(
        PaperWidth.mm58,
        58 * mm,
        PdfPageFormat(58 * mm, 210 * mm, marginAll: 5 * mm),
      );
      expect(c, greaterThanOrEqualTo(5 * mm));
      expect(d, lessThanOrEqualTo(53 * mm));
      expect(d - c, lessThanOrEqualTo(48 * mm));
    });

    test('an 80 mm driver without margins: 4–72 mm', () {
      final (double lo, double hi) = PrintLayout.rollColumn(
        PaperWidth.mm80,
        80 * mm,
        PdfPageFormat(80 * mm, 297 * mm),
      );
      expect(lo, greaterThanOrEqualTo(4 * mm));
      expect(hi, lessThanOrEqualTo(72 * mm));
    });

    test('receipt and label PDFs on the POS-58 page', () async {
      final Uint8List r = await buildPdfReceipt(
        receipt(),
        paper: PaperWidth.mm58,
        target: pos58,
      );
      expect(mediaBoxes(r).single[0], closeTo(58 * mm, 0.1));
      final Uint8List l = await buildPdfLabels(
        banana,
        copies: 2,
        paper: PaperWidth.mm58,
        target: pos58,
      );
      expect(mediaBoxes(l), hasLength(2));
      expect(rotated(l), isFalse);
    });
  });

  group('web printing (HTML)', () {
    test('not on the VM: the stub declines', () async {
      expect(webPrintSupported, isFalse);
      expect(await printHtmlPage('<p>x</p>'), isFalse);
    });

    for (final PaperWidth paper in PaperWidth.values) {
      test('${paper.name} receipt: every line and amount, a real barcode, '
          'a column inside the head', () {
        final String html = PrintHtml.receipt(receipt(), paper);
        expect(html, startsWith('<!DOCTYPE html>'));
        expect(html, contains('<meta charset="utf-8">'));
        for (final String s in [
          'DEMO CORNER SHOP',
          '12 High Street, Anytown AB1 2CD',
          'VAT GB123456789',
          'DM-000123',
          '09/12/2026 14:05',
          'Front counter till',
          'Subtotal',
          '£7620.00',
          'TOTAL',
          'Tendered',
          '£8000.00',
          'Change due',
          '£380.00',
          'Returns within 30 days with this receipt',
          'Thank you for shopping with us!',
        ]) {
          expect(html, contains(s), reason: s);
        }
        expect(html, contains('<svg viewBox='));
        // The bars: one path of many filled boxes.
        expect(RegExp(r' z').allMatches(html).length, greaterThan(10));
        final (double lo, double hi) = PrintHtml.rollColumnMm(paper);
        expect(
          html,
          contains('margin: 3mm 0 6mm ${lo}mm; width: ${hi - lo}mm'),
        );
        expect(lo, greaterThanOrEqualTo(paper == PaperWidth.mm58 ? 5 : 4));
        expect(hi, lessThanOrEqualTo(paper == PaperWidth.mm58 ? 48 : 72));
        // The barcode: whole printer dots, inside the column, crisp edges.
        final Match svg = RegExp(
          r'<svg viewBox="[^"]*" style="width: ([\d.]+)mm; height: [\d.]+mm; margin-left: ([\d.]+)mm"',
        ).firstMatch(html)!;
        final double w = double.parse(svg[1]!), left = double.parse(svg[2]!);
        expect(w + left, lessThanOrEqualTo(hi - lo));
        expect((w * 8) % 1, 0);
        expect((left * 8) % 1, 0);
        expect(html, contains('shape-rendering: crispEdges'));
        // A4/Letter: real size, centred.
        expect(html, contains('@media print and (min-width: 100mm)'));
        // Amounts never wrap away from the right edge.
        expect(html, contains('white-space: nowrap'));
      });
    }

    test('text is escaped', () {
      final String html = PrintHtml.labels(
        const BarcodeLabel(name: 'Fish & <Chips>', barcode: '123'),
        1,
        PaperWidth.mm58,
      );
      expect(html, contains('Fish &amp; &lt;Chips&gt;'));
      expect(html, isNot(contains('<Chips>')));
    });

    test('labels: one block per copy, upright, barcode with its number', () {
      final String html = PrintHtml.labels(banana, 3, PaperWidth.mm58);
      expect(RegExp('class="label"').allMatches(html), hasLength(3));
      expect(RegExp('<svg viewBox=').allMatches(html), hasLength(3));
      expect(html, contains('Banana'));
      expect(html, isNot(contains('£')));
      expect(html, contains('8901000000123'));
      expect(html, isNot(contains('rotate')));
      expect(html, contains('break-inside: avoid'));
    });

    test('membership cards print as images of their pages', () {
      final String html = PrintHtml.images('Card', [
        'data:image/png;base64,AAAA',
        'data:image/png;base64,AAAA',
      ], PaperWidth.mm80);
      expect(RegExp('<img ').allMatches(html), hasLength(2));
      expect(html, contains('max-width: 100%'));
    });
  });
}
