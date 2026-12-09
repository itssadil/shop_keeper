import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/pdf_receipt.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/widgets/receipt_view.dart';

Map<String, dynamic> _sale() => {
  'receiptNumber': 'TCS301126-0001',
  'receiptBarcode': '30112617100001',
  'completedAt': DateTime(2026, 11, 30, 17, 10),
  'items': [
    {
      'name': 'Wireless Headphones with a very long product name',
      'price': 120.0,
      'discountType': 'percentage',
      'discountValue': 15,
      'quantity': 2,
    },
    {
      'type': 'discount',
      'name': 'Discount 20',
      'barcode': 'discount20',
      'discountType': 'amount',
      'discountValue': 20.0,
    },
  ],
  'subtotal': 240.0,
  'discounts': 56.0,
  'tax': 13.8,
  'taxRate': 0.075,
  'grandTotal': 197.8,
  'amountTendered': 200.0,
  'paymentMethod': 'Cash',
};

const StoreProfile _store = StoreProfile(
  name: 'Test Corner Shop',
  address: '1 High St',
  phone: '0123',
  vatNumber: 'GB1',
  returnDays: 0,
);

void main() {
  final ReceiptData data = ReceiptData.fromSale(
    _sale(),
    profile: _store,
    currencySymbol: '£',
  );

  group('ReceiptData', () {
    test('items, totals and payment come from the sale', () {
      expect(data.items, hasLength(1));
      expect(data.items.single.quantity, 2);
      expect(data.items.single.total, '204.00'); // 2 × (120 − 15%)
      expect(data.appliedDiscounts.single.label, 'Discount 20');
      expect(data.grandTotal.value, '£197.80');
      expect(data.totals.last.label, 'VAT (7.5%)');
      expect(data.payment.last.value, '£2.20'); // change
    });

    test('"0 days" is shown as no time limit', () {
      expect(data.footerLines.first, contains('no time limit'));
      final ReceiptData limited = ReceiptData.fromSale(
        _sale(),
        profile: _store.copyWith(returnDays: 14),
      );
      expect(limited.footerLines.first, contains('14 days'));
    });

    test('refunded sales carry a seal', () {
      final ReceiptData refunded = ReceiptData.fromSale({
        ..._sale(),
        'isRefunded': true,
      }, profile: _store);
      expect(refunded.seal, 'REFUNDED');
    });
  });

  group('ESC/POS', () {
    test('every text line fits the paper width', () {
      for (final PaperWidth paper in PaperWidth.values) {
        final ReceiptTextLayout t = ReceiptTextLayout(paper.columns);
        for (final String l in [
          ...t.item(data.items.single.name, '2', '204.00'),
          ...t.row('A very long label that needs wrapping here', '£197.80'),
        ]) {
          expect(
            EscPosBuilder.encode(l).length,
            lessThanOrEqualTo(paper.columns),
            reason: '"$l" on ${paper.name}',
          );
        }
      }
    });

    test('pound and euro use code page 858; others become ASCII', () {
      expect(EscPosBuilder.encode('£'), [0x9C]);
      expect(EscPosBuilder.encode('€'), [0xD5]);
      expect(String.fromCharCodes(EscPosBuilder.encode('৳5')), 'Tk5');
    });

    test('receipt bytes start with init and end with a cut', () {
      final Uint8List bytes = buildEscPosReceipt(data, PaperWidth.mm58);
      expect(bytes.sublist(0, 2), [0x1B, 0x40]);
      expect(bytes.sublist(bytes.length - 4), [0x1D, 0x56, 0x42, 0x00]);
      // The barcode command is included.
      expect(
        String.fromCharCodes(bytes).contains(
          String.fromCharCodes(EscPosBuilder.code128Payload('30112617100001')),
        ),
        isTrue,
      );
    });
  });

  test('PDF receipt is generated', () async {
    final Uint8List pdf = await buildPdfReceipt(data);
    expect(String.fromCharCodes(pdf.sublist(0, 5)), '%PDF-');
    expect(pdf.length, greaterThan(1000));
  });

  group('Screen, PDF and printer show the same receipt', () {
    final ReceiptData full = ReceiptData.fromSale(
      {
        ..._sale(),
        'deviceName': 'Till 2',
        'refundHistory': [
          {
            'date': DateTime(2026, 12, 1, 9),
            'items': [
              {'name': 'Mug', 'price': 4.0, 'quantity': 1},
            ],
            'refundAmount': 4.8,
          },
        ],
        'replacementHistory': [
          {
            'date': DateTime(2026, 12, 1, 10),
            'receiptNumber': 'R-2',
            'oldItems': [
              {'name': 'Cap S', 'price': 10.0, 'quantity': 1},
            ],
            'newItems': [
              {'name': 'Cap L', 'price': 12.0, 'quantity': 1},
            ],
            'oldAmount': 10.0,
            'newAmount': 12.0,
          },
        ],
      },
      profile: _store,
      currencySymbol: '£',
    );

    test('the receipt carries every detail of the sale', () {
      final String all = full.plainLines.join('\n');
      for (final String expected in [
        'Till Till 2',
        '@ 120.00 - 15% (102.00 ea)',
        'Disc (-15%) -36.00',
        'Discount 20 Applied',
        'VAT (7.5%) 13.80',
        'PARTIAL REFUND #1 01/12/2026 09:00',
        'Mug (x1) £4.00',
        'Refunded £4.80',
        'REPLACEMENT #1 - R-2',
        'Returned: Cap S (x1) £10.00',
        'New: Cap L (x1) £12.00',
        'Balance due £2.00',
      ]) {
        expect(all, contains(expected));
      }
    });

    test('the thermal printout contains every line', () {
      // Long names wrap and columns are padded on paper, so compare the
      // printed words in order.
      List<String> words(String s) =>
          s.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
      final List<String> printed = words(
        String.fromCharCodes(buildEscPosReceipt(full, PaperWidth.mm58))
            .replaceAll(RegExp(r'[\x00-\x09\x0B-\x1F]'), ' '),
      );
      // Lines come out in the same order; within a line, an item's quantity
      // and total print before the wrapped rest of its name.
      int lineStart = 0;
      for (final String line in full.plainLines) {
        if (line == full.barcode) continue; // printed as a barcode
        int furthest = lineStart;
        for (final String w in words(line)) {
          final String expected = String.fromCharCodes(EscPosBuilder.encode(w));
          final int found = printed.indexWhere(
            (p) => p.contains(expected),
            lineStart,
          );
          expect(found, greaterThanOrEqualTo(0), reason: '"$w" of "$line"');
          if (found > furthest) furthest = found;
        }
        lineStart = furthest;
      }
    });

    testWidgets('the on-screen receipt shows every line', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: ReceiptView(data: full)),
          ),
        ),
      );
      final String shown = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .join('\n');
      for (final ReceiptRow r in [
        ...full.meta,
        ...full.totals,
        full.grandTotal,
        ...full.payment,
        for (final ReceiptItem i in full.items) ...i.notes,
        for (final ReceiptSection s in full.sections) ...s.rows,
      ]) {
        expect(shown, contains(r.label.trim()));
        expect(shown, contains(r.value));
      }
      for (final ReceiptSection s in full.sections) {
        expect(shown, contains(s.title));
        expect(shown, contains(s.subtitle));
      }
    });

    test('the PDF is built from the same receipt', () async {
      final Uint8List pdf = await buildPdfReceipt(full);
      expect(String.fromCharCodes(pdf.sublist(0, 5)), '%PDF-');
    });
  });
}
