import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/pdf_receipt.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/store_profile.dart';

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
        String.fromCharCodes(bytes).contains('{B30112617100001'),
        isTrue,
      );
    });
  });

  test('PDF receipt is generated', () async {
    final Uint8List pdf = await buildPdfReceipt(data);
    expect(String.fromCharCodes(pdf.sublist(0, 5)), '%PDF-');
    expect(pdf.length, greaterThan(1000));
  });
}
