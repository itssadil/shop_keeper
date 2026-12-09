// Thermal heads print one shade: receipts use solid black only (red or
// grey text came out as faint dots on a Goojprt PT-210). And the Copies
// setting from Printer settings prints that many receipts per Print.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/pdf_receipt.dart';
import 'package:shopkeeper/printing/print_html.dart';
import 'package:shopkeeper/printing/printer_settings.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/printing/receipt_printer.dart';

import 'print_layout_test.dart' show mediaBoxes, receipt;

/// A receipt using every tone that used to print in colour or grey.
ReceiptData colourful() => const ReceiptData(
  storeName: 'Demo Corner Shop',
  headerLines: ['12 High Street'],
  seal: 'REFUNDED',
  meta: [
    ReceiptRow('Receipt', 'DM-000124'),
    ReceiptRow('Till', 'Front counter', tone: ReceiptTone.muted),
  ],
  items: [
    ReceiptItem(
      name: 'Rice Cooker',
      quantity: 1,
      total: '£120.00',
      notes: [
        ReceiptRow('  @ 120.00 - 10%', '', tone: ReceiptTone.muted),
        ReceiptRow('  FREE: Spoon (x1)', 'FREE', tone: ReceiptTone.free),
      ],
    ),
  ],
  appliedDiscounts: [
    ReceiptRow('Summer sale', 'Applied', tone: ReceiptTone.discount),
  ],
  totals: [
    ReceiptRow('Subtotal', '£120.00'),
    ReceiptRow('Refunded', '-£120.00', tone: ReceiptTone.refund),
  ],
  grandTotal: ReceiptRow('BALANCE DUE', '£0.00', bold: true),
  payment: [ReceiptRow('Payment', 'Cash')],
  sections: [
    ReceiptSection(
      'Refund',
      [ReceiptRow('Rice Cooker (x1)', '£120.00', tone: ReceiptTone.refund)],
      subtitle: '09/12/2026',
      tone: ReceiptTone.refund,
    ),
  ],
  footerLines: ['Thank you!'],
  barcode: 'DM-000124',
);

/// Every content stream of [pdf], inflated.
List<String> contentStreams(Uint8List pdf) {
  final String s = latin1.decode(pdf);
  final List<String> out = [];
  for (final Match m in RegExp(r'stream\r?\n').allMatches(s)) {
    final int end = s.indexOf('endstream', m.end);
    if (end < 0) continue;
    final List<int> raw = pdf.sublist(m.end, end);
    try {
      out.add(latin1.decode(zlib.decode(raw)));
    } catch (_) {
      out.add(latin1.decode(raw));
    }
  }
  return out;
}

/// Colours the PDF draws with: (operator, components).
List<(String, List<double>)> pdfColours(Uint8List pdf) => [
  for (final String c in contentStreams(pdf))
    for (final Match m in RegExp(
      r'((?:-?[\d.]+\s+){1,4})(rg|RG|g|G|k|K)(?=\s)',
    ).allMatches(c))
      (m[2]!, m[1]!.trim().split(RegExp(r'\s+')).map(double.parse).toList()),
];

void main() {
  group('pure black receipts', () {
    for (final PaperWidth paper in PaperWidth.values) {
      for (final PdfPageFormat? target in [null, PdfPageFormat.a4]) {
        test('PDF ${paper.name} ${target == null ? 'roll' : 'A4'}: '
            'every fill and stroke is black', () async {
          final Uint8List pdf = await buildPdfReceipt(
            colourful(),
            paper: paper,
            target: target,
          );
          final List<(String, List<double>)> colours = pdfColours(pdf);
          expect(colours, isNotEmpty, reason: 'the check found colours');
          for (final (String op, List<double> v) in colours) {
            final bool black = op.toLowerCase() == 'k'
                ? v.length == 4 && v[3] == 1 && v.take(3).every((x) => x == 0)
                : v.every((x) => x == 0);
            expect(black, isTrue, reason: '$op $v is not black');
          }
        });
      }

      test('HTML ${paper.name}: no colour but black (and white paper)', () {
        final String html = PrintHtml.receipt(colourful(), paper);
        final Iterable<String> hexes = RegExp(r'#[0-9a-fA-F]{3,8}\b')
            .allMatches(html)
            .map((m) => m[0]!.toLowerCase());
        expect(hexes, isNotEmpty);
        for (final String h in hexes) {
          expect(['#000', '#000000', '#fff', '#ffffff'], contains(h));
        }
        expect(html, isNot(contains('rgb(')));
        expect(html, isNot(contains('hsl(')));
        expect(html, isNot(matches(RegExp(r'color:\s*(red|grey|gray)'))));
        // The barcode draws in black too.
        expect(html, isNot(matches(RegExp(r'fill="(?!#000|black)'))));
        // Every tone's text is still there.
        for (final String s in [
          'REFUNDED',
          'Summer sale',
          'FREE',
          '-£120.00',
        ]) {
          expect(html, contains(s));
        }
      });
    }

    test('ESC/POS has no red-ribbon or grey commands', () {
      final Uint8List b = buildEscPosReceipt(colourful(), PaperWidth.mm58);
      for (int i = 0; i + 2 < b.length; i++) {
        // ESC r n selects the second (red) colour on two-colour heads.
        expect(b[i] == 0x1B && b[i + 1] == 0x72 && b[i + 2] != 0, isFalse);
      }
    });
  });

  group('receipt copies from Printer settings', () {
    test('PDF: N copies, each on its own roll page', () async {
      for (final int n in [1, 2, 3]) {
        final Uint8List pdf = await buildPdfReceipt(
          receipt(),
          paper: PaperWidth.mm58,
          copies: n,
        );
        expect(mediaBoxes(pdf), hasLength(n));
      }
    });

    test('PDF on A4: a short receipt per page, N pages', () async {
      final Uint8List pdf = await buildPdfReceipt(
        receipt(items: 1),
        target: PdfPageFormat.a4,
        copies: 2,
      );
      expect(mediaBoxes(pdf), hasLength(2));
    });

    test('web HTML: N copies, each from a new page', () {
      final String html = PrintHtml.receipt(
        receipt(),
        PaperWidth.mm58,
        copies: 2,
      );
      expect(RegExp('class="col copy"').allMatches(html), hasLength(2));
      expect(RegExp('DM-000123').allMatches(html).length, greaterThan(2));
      expect(html, contains('.copy + .copy { break-before: page;'));
      expect(
        RegExp('class="col copy"')
            .allMatches(PrintHtml.receipt(receipt(), PaperWidth.mm58)),
        hasLength(1),
      );
    });

    test('network ESC/POS: one Print sends N receipts', () async {
      final ServerSocket server = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      final List<int> got = [];
      int connections = 0;
      server.listen((s) {
        connections++;
        s.listen(got.addAll);
      });
      final PrinterSettings s = PrinterSettings(
        mode: PrinterMode.network,
        paper: PaperWidth.mm58,
        host: '127.0.0.1',
        port: server.port,
        copies: 2,
      );
      final PrintResult r = await ReceiptPrinter.instance.printReceipt(
        receipt(),
        settings: s,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await server.close();
      expect(r.success, isTrue, reason: r.message);
      expect(connections, 2);
      expect(
        got.length,
        buildEscPosReceipt(receipt(), PaperWidth.mm58).length * 2,
      );
    });

    test('stored copies round-trip and clamp to 1–5', () {
      expect(
        PrinterSettings.fromJson(const PrinterSettings(copies: 2).toJson())
            .copies,
        2,
      );
      expect(PrinterSettings.fromJson({'copies': 9}).copies, 5);
      expect(PrinterSettings.fromJson({'copies': 0}).copies, 1);
    });
  });
}
