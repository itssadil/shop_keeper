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

/// The 58 mm head: 48 mm at 203 dpi.
const int head58 = 384;

/// Where [needle] starts in [hay], or -1.
int indexOfBytes(List<int> hay, List<int> needle) {
  for (int i = 0; i + needle.length <= hay.length; i++) {
    bool ok = true;
    for (int j = 0; j < needle.length && ok; j++) {
      ok = hay[i + j] == needle[j];
    }
    if (ok) return i;
  }
  return -1;
}

/// Runs of equal modules, e.g. [true,true,false] → [2,1].
List<int> runs(List<bool> bits) {
  final List<int> out = [];
  for (int i = 0; i < bits.length;) {
    int j = i;
    while (j < bits.length && bits[j] == bits[i]) {
      j++;
    }
    out.add(j - i);
    i = j;
  }
  return out;
}

/// A receipt with [barcode], printed for [paper].
Uint8List escPosReceipt(String barcode, PaperWidth paper) => buildEscPosReceipt(
  ReceiptData.fromSale({
    'receiptNumber': 'SK091226-XFSQ-0004',
    'receiptBarcode': barcode,
    'items': const [],
    'subtotal': 1.0,
    'tax': 0.0,
    'grandTotal': 1.0,
    'amountTendered': 1.0,
  }),
  paper,
);

void main() {
  group('ESC/POS CODE128: one code set, never switched mid-barcode', () {
    test('261209XFSQ004: exact GS k bytes, set B only', () {
      const String r = '261209XFSQ004';
      final List<int> payload = EscPosBuilder.code128Payload(r);
      expect(payload, [0x7B, 0x42, ...ascii.encode(r)]);
      // The only "{" is the opening code-set selector: no "{C" / "{B" switch
      // that the PT-210 would drop (it read this as 26120956382149161620).
      expect(payload.where((b) => b == 0x7B), hasLength(1));
      final Uint8List b = escPosReceipt(r, PaperWidth.mm58);
      expect(
        indexOfBytes(b, [
          0x1D, 0x68, 60, // GS h: 60 dots tall
          0x1D, 0x77, 2, // GS w: 2 dots a module
          0x1D, 0x48, 2, // GS H: number below
          0x1D, 0x6B, 73, 15, 0x7B, 0x42, ...ascii.encode(r), // GS k CODE128
          0x0A,
        ]),
        greaterThan(0),
      );
    });

    test('261209XFSQ004 fits the 384-dot head: 178 modules, 356 dots', () {
      final List<int> payload = EscPosBuilder.code128Payload('261209XFSQ004');
      expect(EscPosBuilder.code128PayloadModules(payload), 178);
      final plan = EscPosBuilder.barcodePlan('261209XFSQ004', head58);
      expect(plan.native, isTrue);
      expect(plan.dots, 356);
      expect(plan.dots, lessThanOrEqualTo(head58));
    });

    test('set C only for an even number of digits; "{" is escaped', () {
      expect(EscPosBuilder.code128Payload('30112617100001'), [
        0x7B,
        0x43,
        30,
        11,
        26,
        17,
        10,
        0,
        1,
      ]);
      expect(EscPosBuilder.code128Payload('8901000000123'), [
        0x7B,
        0x42,
        ...ascii.encode('8901000000123'),
      ]);
      expect(EscPosBuilder.code128Payload('A{1'), [
        0x7B,
        0x42,
        0x41,
        0x7B,
        0x7B,
        0x31,
      ]);
      expect(
        EscPosBuilder.code128PayloadModules(
          EscPosBuilder.code128Payload('A{1'),
        ),
        (3 + 2) * 11 + 13,
      );
    });

    test('no barcode the app makes switches code set', () {
      for (final String c in [
        '261209XFSQ004',
        '261209UORB1000',
        '0912261405K7Q20003',
        code,
        'd-672903877892',
        'm-027828398290',
        '8901000000123',
        '30112617100001',
      ]) {
        final List<int> p = EscPosBuilder.code128Payload(c);
        int selectors = 0;
        for (int i = 0; i < p.length; i++) {
          if (p[i] == 0x7B) {
            if (i > 0 && i + 1 < p.length && p[i + 1] == 0x7B) {
              i++; // an escaped "{"
            } else {
              selectors++;
            }
          }
        }
        expect(selectors, 1, reason: c);
      }
    });

    test('bars from the shared encoder: 1234 is start C, 2 pairs, check, '
        'stop', () {
      expect(EscPosBuilder.code128Bars('1234'), hasLength(4 * 11 + 13));
      expect(EscPosBuilder.code128Bars('ü€'), isNull);
    });
  });

  group('too wide for the printer\'s own CODE128: printed as an image', () {
    test('P- code on 58 mm: GS v 0 image of the exact bars, centred, then '
        'the number', () {
      final plan = EscPosBuilder.barcodePlan(code, head58);
      expect(plan.native, isFalse); // set B would be 422 dots
      expect(plan.dots, lessThanOrEqualTo(head58));
      final Uint8List b = buildEscPosLabels(soap, paper: PaperWidth.mm58);
      // 48 bytes (384 dots) wide, 60 rows.
      final int at = indexOfBytes(b, [0x1D, 0x76, 0x30, 0, 48, 0, 60, 0]);
      expect(at, greaterThan(0));
      expect(indexOfBytes(b, [0x1D, 0x6B]), -1, reason: 'no GS k');
      final List<int> row = b.sublist(at + 8, at + 8 + 48);
      for (int y = 1; y < 60; y++) {
        expect(b.sublist(at + 8 + y * 48, at + 8 + (y + 1) * 48), row);
      }
      final List<bool> dots = [
        for (int x = 0; x < 384; x++) row[x >> 3] & (0x80 >> (x & 7)) != 0,
      ];
      final int first = dots.indexOf(true), last = dots.lastIndexOf(true);
      final List<bool> bars = EscPosBuilder.code128Bars(code)!;
      // Same bars as the preview, each module 2 dots, centred.
      expect(runs(dots.sublist(first, last + 1)), [
        for (final int r in runs(bars)) r * 2,
      ]);
      expect(last - first + 1, bars.length * 2);
      expect((first - (384 - 1 - last)).abs(), lessThanOrEqualTo(1));
      // The number is printed under it.
      expect(latin1.decode(b.sublist(at)), contains('$code\n'));
    });

    test('the same P- code on 80 mm fits the printer\'s own CODE128', () {
      final plan = EscPosBuilder.barcodePlan(code, PaperWidth.mm80.dots);
      expect(plan.native, isTrue);
      final Uint8List b = buildEscPosLabels(soap, paper: PaperWidth.mm80);
      expect(
        indexOfBytes(b, [
          0x1D,
          0x6B,
          73,
          18,
          0x7B,
          0x42,
          ...ascii.encode(code),
        ]),
        greaterThan(0),
      );
    });

    test('older 18-character receipt barcodes print as an image on 58 mm', () {
      final Uint8List b = escPosReceipt('0912261405K7Q20003', PaperWidth.mm58);
      expect(indexOfBytes(b, [0x1D, 0x76, 0x30, 0]), greaterThan(0));
      expect(
        EscPosBuilder.barcodePlan('0912261405K7Q20003', head58).dots,
        lessThanOrEqualTo(head58),
      );
    });
  });

  test('every receipt barcode the till makes prints natively in 384 dots', () {
    final Random rng = Random(7);
    const String chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    for (int k = 0; k < 500; k++) {
      final String device = List.generate(
        10,
        (_) => chars[rng.nextInt(chars.length)],
      ).join();
      final String barcode = SyncLogic.receiptIdentifiers(
        at: DateTime(2026, 1 + rng.nextInt(12), 1 + rng.nextInt(28)),
        prefix: 'SK',
        deviceId: device,
        sequence: 1 + rng.nextInt(999),
      ).receiptBarcode;
      final plan = EscPosBuilder.barcodePlan(barcode, head58);
      expect(plan.native, isTrue, reason: barcode);
      expect(plan.dots, lessThanOrEqualTo(head58), reason: barcode);
    }
  });

  test('every product, discount and member code fits 58 mm one way or '
      'the other', () {
    for (final String c in [
      code,
      'P-99123123595999',
      'd-672903877892',
      'm-027828398290',
      '8901000000123',
      '261209UORB12345',
    ]) {
      final plan = EscPosBuilder.barcodePlan(c, head58);
      expect(plan.dots, inInclusiveRange(1, head58), reason: c);
    }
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
