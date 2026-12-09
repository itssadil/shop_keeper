// Print-dialog barcodes (Windows PDF, web HTML) on a 203 dpi thermal
// printer: every bar a whole number of printer dots and the barcode on a
// whole dot, so the driver can't round bars unevenly. A barcode squeezed
// into a fixed 36–38 mm (about 1.9 dots a bar) misread on a PT-210.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:shopkeeper/printing/barcode_label.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/pdf_receipt.dart';
import 'package:shopkeeper/printing/print_html.dart';
import 'package:shopkeeper/printing/print_layout.dart';
import 'package:shopkeeper/printing/receipt_data.dart';

import 'receipt_black_copies_test.dart' show contentStreams;

const double mm = PdfPageFormat.mm;
const double dot = PrintLayout.printerDot;
const String code = '261209XFSQ004';

/// The POS-58 page Windows and Chrome offer: 58 × 210 mm.
final PdfPageFormat pos58 = PdfPageFormat(58 * mm, 210 * mm);

bool wholeDots(double points) {
  final double d = points / dot;
  return (d - d.roundToDouble()).abs() < 0.01;
}

ReceiptData sale(String barcode) => ReceiptData.fromSale({
  'receiptNumber': 'SK091226-XFSQ-0004',
  'receiptBarcode': barcode,
  'items': const [],
  'subtotal': 1.0,
  'tax': 0.0,
  'grandTotal': 1.0,
  'amountTendered': 1.0,
});

/// Bars of the (only) barcode in page coordinates: walks q / Q / cm so
/// nested translations are added and undone as the renderer does.
List<(double, double)> absoluteBars(String stream) {
  final List<String> t = stream.split(RegExp(r'\s+'));
  final List<double> stack = [];
  double x = 0;
  final List<(double, double, double)> rects = [];
  for (int i = 0; i < t.length; i++) {
    switch (t[i]) {
      case 'q':
        stack.add(x);
      case 'Q':
        x = stack.isEmpty ? 0 : stack.removeLast();
      case 'cm' when i >= 6:
        x += double.parse(t[i - 2]);
      case 're' when i >= 4:
        rects.add((
          x + double.parse(t[i - 4]),
          double.parse(t[i - 2]),
          double.parse(t[i - 1]),
        ));
    }
  }
  final double tallest = rects.map((r) => r.$3).reduce((a, b) => a > b ? a : b);
  return [
    for (final r in rects)
      if (r.$3 == tallest) (r.$1, r.$2),
  ];
}

void main() {
  group('sizing rule', () {
    test('2 dots a module when it fits, else 1', () {
      expect(PrintLayout.dotsPerModule(156, 42 * mm), 2); // 39 mm
      expect(PrintLayout.dotsPerModule(178, 42 * mm), 1); // 44.5 mm > 42
      expect(PrintLayout.snap(1.3 * dot), closeTo(dot, 1e-9));
    });

    test('261209XFSQ004: 156 modules, 39 mm on 58 mm paper', () {
      expect(EscPosBuilder.code128Bars(code), hasLength(156));
      expect(
        PrintLayout.barcodeWidthFor(code, 42 * mm),
        closeTo(39 * mm, 1e-6),
      );
    });
  });

  group('Windows / PDF on the POS-58 page', () {
    test(
      'receipt: every bar whole dots, narrowest 2, placed on a dot',
      () async {
        final Uint8List pdf = await buildPdfReceipt(
          sale(code),
          paper: PaperWidth.mm58,
          target: pos58,
        );
        // Bars in page coordinates (from the paper's left edge, which is
        // where the Windows driver puts the page's origin).
        final List<(double, double)> b = absoluteBars(
          contentStreams(pdf).join('\n'),
        );
        expect(b.length, greaterThan(20));
        for (final (double x, double w) in b) {
          expect(wholeDots(x), isTrue, reason: 'x $x');
          expect(wholeDots(w), isTrue, reason: 'w $w');
        }
        final double narrowest = b
            .map((r) => r.$2)
            .reduce((a, c) => a < c ? a : c);
        expect(narrowest / dot, closeTo(2, 0.01));
        // Whole barcode: 156 modules × 2 dots = 39 mm, inside the head.
        final double left = b.first.$1, right = b.last.$1 + b.last.$2;
        expect((right - left) / dot, closeTo(312, 0.01));
        expect(left, greaterThanOrEqualTo(5 * mm - 0.01));
        expect(right, lessThanOrEqualTo(48 * mm + 0.01));
      },
    );

    test('label: the same, inside the 48 mm head', () async {
      final Uint8List pdf = await buildPdfLabels(
        const BarcodeLabel(name: 'Soap', barcode: 'P-26120914053207'),
        paper: PaperWidth.mm58,
        target: pos58,
      );
      final List<(double, double)> b = absoluteBars(
        contentStreams(pdf).join('\n'),
      );
      for (final (double x, double w) in b) {
        expect(wholeDots(x) && wholeDots(w), isTrue, reason: '$x $w');
      }
      expect(b.first.$1, greaterThanOrEqualTo(5 * mm - 0.01));
      expect(b.last.$1 + b.last.$2, lessThanOrEqualTo(48 * mm + 0.01));
    });
  });

  group('web / HTML', () {
    test('58 mm: 312 dots wide, 12 dots in, crisp edges', () {
      final String html = PrintHtml.receipt(sale(code), PaperWidth.mm58);
      expect(
        html,
        contains('style="width: 39mm; height: 17.5mm; margin-left: 1.5mm"'),
      );
      expect(html, contains('viewBox="0.00000 0.00000 312.00000 140.00000"'));
      expect(html, contains('shape-rendering: crispEdges'));
      // Sheets and the screen centre it instead.
      expect(html, contains('margin-left: auto !important'));
      expect(html, contains(code));
    });

    test('too long for 2 dots in the column: 1 dot a module', () {
      final String html = PrintHtml.receipt(
        sale('0912261405K7Q20003'),
        PaperWidth.mm58,
      );
      final int m = EscPosBuilder.code128Bars('0912261405K7Q20003')!.length;
      expect(m * 2 / 8, greaterThan(42));
      expect(html, contains('width: ${m / 8}mm'));
    });
  });
}
