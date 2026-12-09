// Receipt barcodes: yyMMdd + 4-character device code + today's sale number
// (3+ digits), e.g. 261209UORB015. Short enough for wide bars on a 58 mm
// roll; History still finds older 18-character barcodes.
import 'package:barcode/barcode.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/screens/history_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

import 'product_barcode_format_test.dart' show modules;

const String legacy = '0912261405K7Q20003';

/// The narrowest bar, in mm, when [data] is drawn [widthMm] wide (as the
/// PDF and web receipts draw it).
double narrowestBarMm(String data, double widthMm) => Barcode.code128()
    .make(data, width: widthMm, height: 14, drawText: false)
    .whereType<BarcodeBar>()
    .map((b) => b.width)
    .reduce((a, b) => a < b ? a : b);

void main() {
  group('format', () {
    test('yyMMdd + device + 3-digit sale number', () {
      final ids = SyncLogic.receiptIdentifiers(
        at: DateTime(2026, 12, 9, 14, 5),
        prefix: 'SK',
        deviceId: 'uorb7k2m9q',
        sequence: 15,
      );
      expect(ids.receiptBarcode, '261209UORB015');
      expect(ids.receiptBarcode, hasLength(13));
      expect(ids.receiptBarcode, matches(RegExp(r'^\d{6}[A-Z0-9]{4}\d{3,}$')));
      // The receipt number people read is unchanged.
      expect(ids.receiptNumber, 'SK091226-UORB-0015');
    });

    test('padding and more than 999 sales in a day', () {
      String code(int n) => SyncLogic.receiptBarcode(
        at: DateTime(2027, 1, 2),
        deviceCode: 'UORB',
        sequence: n,
      );
      expect(code(1), '270102UORB001');
      expect(code(999), '270102UORB999');
      expect(code(1000), '270102UORB1000');
      expect(code(12345), '270102UORB12345');
    });

    test('unique across devices, days and sale numbers', () {
      final Set<String> seen = {};
      int made = 0;
      for (final String device in ['uorb11', 'k7q2zz', 'demo00', 'a']) {
        for (int day = 1; day <= 3; day++) {
          for (int seq = 1; seq <= 1200; seq++) {
            seen.add(
              SyncLogic.receiptIdentifiers(
                at: DateTime(2026, 12, day, 10),
                prefix: 'SK',
                deviceId: device,
                sequence: seq,
              ).receiptBarcode,
            );
            made++;
          }
        }
      }
      expect(seen, hasLength(made));
    });
  });

  group('58 mm printing', () {
    final List<String> samples = [
      '261209UORB015', // letters in the device code
      '2612091234015', // an all-digit device code
      '261209UO12015', // device code ending in digits
      '261209UORB1000', // a 1000th sale
    ];

    test('ESC/POS: well inside the PT-210 head (384 dots) at 2 dots a '
        'module, and narrower than the old barcode', () {
      final int old = modules(EscPosBuilder.code128Payload(legacy)) * 2;
      for (final String c in samples) {
        final int dots = modules(EscPosBuilder.code128Payload(c)) * 2;
        expect(dots, lessThanOrEqualTo(312), reason: c);
        expect(dots, lessThan(old), reason: c);
      }
    });

    test('PDF / web: wider bars than the old barcode at the same size', () {
      // 58 mm receipts draw the barcode 38 mm (PDF) / 36 mm (web) wide.
      for (final double w in [38.0, 36.0]) {
        final double old = narrowestBarMm(legacy, w);
        for (final String c in samples) {
          final double bar = narrowestBarMm(c, w);
          expect(bar, greaterThan(old), reason: '$c at $w mm');
          // About 2 dots of a 203 dpi head (0.125 mm a dot).
          expect(bar, greaterThanOrEqualTo(0.23), reason: '$c at $w mm');
        }
      }
    });
  });

  testWidgets('History search finds new and older receipt barcodes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    Currencies.selectByCode('GBP');
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => History.historyNotifier.value = []);
    Map<String, dynamic> sale(String id, String no, String code) => {
      'id': id,
      'receiptNumber': no,
      'receiptBarcode': code,
      'completedAt': DateTime(2026, 12, 9, 14),
      'items': [
        {'name': 'Soap', 'price': 2.0, 'quantity': 1},
      ],
      'subtotal': 2.0,
      'tax': 0.0,
      'grandTotal': 2.0,
      'paymentMethod': 'Cash',
    };
    History.historyNotifier.value = [
      sale('new', 'SK091226-UORB-0015', '261209UORB015'),
      sale('old', 'SK091226-K7Q2-0003', legacy),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(body: HistoryScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final Finder search = find.byWidgetPredicate(
      (w) =>
          w is TextField &&
          (w.decoration?.hintText ?? '').startsWith('Search receipt'),
    );

    Future<void> query(String q) async {
      await tester.enterText(search, q);
      await tester.pumpAndSettle();
    }

    await query('261209UORB015');
    expect(find.text('SK091226-UORB-0015'), findsOneWidget);
    expect(find.text('SK091226-K7Q2-0003'), findsNothing);

    await query(legacy);
    expect(find.text('SK091226-K7Q2-0003'), findsOneWidget);
    expect(find.text('SK091226-UORB-0015'), findsNothing);

    // Any case, and part of a code.
    await query('uorb015');
    expect(find.text('SK091226-UORB-0015'), findsOneWidget);
    await query('k7q20003');
    expect(find.text('SK091226-K7Q2-0003'), findsOneWidget);
  });
}
