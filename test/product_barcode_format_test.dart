// New products get `P-` + yyMMddHHmmss + 2 random digits. Every place a
// barcode is drawn, printed or scanned handles the letter and hyphen, and
// the thermal barcode still fits a 58 mm head.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/printing/barcode_label.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/print_html.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/barcode_actions.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/print_barcode_sheet.dart';

import 'receipt_black_copies_test.dart' show contentStreams;

const String code = 'P-26120914053207';
const BarcodeLabel soap = BarcodeLabel(name: 'Soap', barcode: code);

/// CODE128 width in modules for a GS k 73 payload: start, a symbol per
/// set-B byte or set-C pair, a symbol per code-set switch, check, stop.
int modules(List<int> payload) {
  int symbols = 0;
  for (int i = 0; i < payload.length; i++) {
    if (payload[i] == 0x7B && i + 1 < payload.length) {
      i++; // "{B" / "{C": start code first, a switch after that
    }
    symbols++;
  }
  return (symbols + 1) * 11 + 13; // + check symbol, stop (13)
}

void main() {
  group('ESC/POS CODE128', () {
    test('P- code: "P-" in set B, the 14 digits in set C', () {
      expect(EscPosBuilder.code128Payload(code), [
        0x7B, 0x42, 0x50, 0x2D, // {B P -
        0x7B, 0x43, 26, 12, 9, 14, 5, 32, 7, // {C 26 12 09 14 05 32 07
      ]);
    });

    test('fits a 58 mm head (384 dots) at module width 2', () {
      for (final String c in [
        code,
        'P-99123123595999',
        'd-672903877892',
        'm-027828398290',
        '8901000000123',
      ]) {
        expect(
          modules(EscPosBuilder.code128Payload(c)) * 2,
          lessThan(384),
          reason: c,
        );
      }
    });

    test('odd digit runs, short runs and text stay in set B where needed', () {
      expect(EscPosBuilder.code128Payload('8901000000123'), [
        0x7B, 0x42, 0x38, // {B 8
        0x7B, 0x43, 90, 10, 0, 0, 1, 23,
      ]);
      expect(EscPosBuilder.code128Payload('AB-12'), [
        0x7B,
        0x42,
        ...ascii.encode('AB-12'),
      ]);
      expect(EscPosBuilder.code128Payload('1234'), [0x7B, 0x43, 12, 34]);
    });

    test('older 18-character receipt barcode: digits packed in set C', () {
      expect(EscPosBuilder.code128Payload('0912261405K7Q20003'), [
        0x7B, 0x43, 9, 12, 26, 14, 5, // {C 09 12 26 14 05
        0x7B, 0x42, ...ascii.encode('K7Q2'), // {B K7Q2
        0x7B, 0x43, 0, 3, // {C 00 03
      ]);
    });

    test('runs inside text: 6+ digits packed, shorter left as text', () {
      expect(EscPosBuilder.code128Payload('AB1234CD'), [
        0x7B,
        0x42,
        ...ascii.encode('AB1234CD'),
      ]);
      expect(EscPosBuilder.code128Payload('AB123456CD'), [
        0x7B,
        0x42,
        ...ascii.encode('AB'),
        0x7B,
        0x43,
        12,
        34,
        56,
        0x7B,
        0x42,
        ...ascii.encode('CD'),
      ]);
      // An odd leading run keeps its last digit with the text.
      expect(EscPosBuilder.code128Payload('12345AB'), [
        0x7B,
        0x43,
        12,
        34,
        0x7B,
        0x42,
        ...ascii.encode('5AB'),
      ]);
    });

    test('every receipt barcode the till makes fits the PT-210 head', () {
      final Random rng = Random(7);
      const String chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
      for (int k = 0; k < 500; k++) {
        final String device = List.generate(
          10,
          (_) => chars[rng.nextInt(chars.length)],
        ).join();
        final String barcode = SyncLogic.receiptIdentifiers(
          at: DateTime(
            2026,
            1 + rng.nextInt(12),
            1 + rng.nextInt(28),
            rng.nextInt(24),
            rng.nextInt(60),
          ),
          prefix: 'SK',
          deviceId: device,
          sequence: 1 + rng.nextInt(9999),
        ).receiptBarcode;
        final List<int> payload = EscPosBuilder.code128Payload(barcode);
        expect(modules(payload) * 2, lessThanOrEqualTo(360), reason: barcode);
      }
    });

    test('a printed 58 mm receipt carries the packed barcode', () {
      const String code = '0912261405K7Q20003';
      final Uint8List b = buildEscPosReceipt(
        ReceiptData.fromSale({
          'receiptNumber': 'SK091226-K7Q2-0003',
          'receiptBarcode': code,
          'items': const [],
          'subtotal': 1.0,
          'tax': 0.0,
          'grandTotal': 1.0,
          'amountTendered': 1.0,
        }),
        PaperWidth.mm58,
      );
      final List<int> payload = EscPosBuilder.code128Payload(code);
      expect(
        latin1.decode(b),
        contains(latin1.decode([0x1D, 0x6B, 73, payload.length, ...payload])),
      );
    });

    test('a label sends the barcode command with the P- data', () {
      final Uint8List b = buildEscPosLabels(soap, paper: PaperWidth.mm58);
      final List<int> cmd = [
        0x1D,
        0x6B,
        73,
        13,
        ...EscPosBuilder.code128Payload(code),
      ];
      bool found = false;
      for (int i = 0; i + cmd.length <= b.length && !found; i++) {
        found =
            List.generate(cmd.length, (j) => b[i + j]).join(',') ==
            cmd.join(',');
      }
      expect(found, isTrue);
    });
  });

  for (final PaperWidth paper in PaperWidth.values) {
    test(
      'PDF label ${paper.name}: name and the P- number under the bars',
      () async {
        final Uint8List pdf = await buildPdfLabels(soap, paper: paper);
        final String text = contentStreams(pdf).join('\n');
        expect(text, contains('(Soap)'));
        expect(text, contains(code));
      },
    );

    test('HTML label ${paper.name}: an SVG barcode with the P- number', () {
      final String html = PrintHtml.labels(soap, 1, paper);
      expect(html, contains('<svg viewBox='));
      expect(html, contains(code));
      expect(html, isNot(contains("can't be printed")));
    });
  }

  testWidgets('the Print barcode preview draws a P- code', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(body: PrintBarcodeSheet(label: soap)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BarcodeWidget), findsOneWidget);
    expect(find.textContaining("can't be printed"), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('scanning', () {
    setUp(Products.products.clear);
    tearDown(() {
      Products.products.clear();
      Cart.cart.clear();
    });

    test('scanner text with a letter and a hyphen is accepted', () {
      expect(BarcodeActions.isValidCode(code), isTrue);
    });

    test('a scan (any case) finds the product', () {
      Products.products.add({
        'type': 'product',
        'name': 'Soap',
        'barcode': code,
        'price': 10.0,
        'ogPrice': 5.0,
        'stock': 9,
        'quantity': 1,
      });
      expect(BarcodeActions.scanIntoCart(code).result, ScanResult.added);
      expect(
        BarcodeActions.scanIntoCart(code.toLowerCase()).result,
        ScanResult.incremented,
      );
    });
  });
}
