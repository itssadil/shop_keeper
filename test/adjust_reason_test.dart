import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/history/adjust_reason.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/screens/history_screen.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Refund / partial refund / replace / void reasons and audit notes: saved
/// on the record, shown in History details and on receipts.
void main() {
  Map<String, dynamic> product(String name, String code, double price) => {
    'type': 'product',
    'name': name,
    'barcode': code,
    'ogPrice': price / 2,
    'price': price,
    'discountType': 'amount',
    'discountValue': 0,
    'stock': 10,
    'isSelected': false,
  };

  Map onlySale() => History.historyNotifier.value.single as Map;

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpScreen(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(body: screen),
      ),
    );
    await settle(tester);
  }

  Future<void> checkout(WidgetTester tester, {int qty = 2}) async {
    Cart.cart
      ..clear()
      ..add({
        ...product('Shoes', 'SH1', 50),
        'quantity': qty,
        'isSelected': true,
      });
    await pumpScreen(tester, const HomeScreen());
    final Finder pay = find.text('Print Receipt & Complete Sale');
    await tester.ensureVisible(pay);
    await tester.tap(pay);
    await settle(tester);
    await tester.tap(find.text('Done'));
    await settle(tester);
  }

  Future<void> openSale(WidgetTester tester) async {
    await pumpScreen(tester, const HistoryScreen());
    await tester.tap(find.text(onlySale()['receiptNumber'] as String).first);
    await settle(tester);
  }

  Future<void> pickReason(WidgetTester tester, String reason) async {
    final Finder chip = find.byKey(Key('reason-$reason'));
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await settle(tester);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
      receiptPrefix: 'TS',
      taxPercent: 10,
      taxIncluded: false,
      returnDays: 30,
      setupComplete: true,
    );
    Currencies.selectByCode('GBP');
    Products.products
      ..clear()
      ..add(product('Shoes', 'SH1', 50));
    Discounts.discounts.clear();
    History.historyNotifier.value = [];
    Cart.cart.clear();
    Cart.defaultDiscountApplied = false;
  });

  group('model', () {
    test('stamp keeps only what was given, trims and caps the note', () {
      final Map r = {};
      AdjustReason.stamp(r, reason: 'Damaged', note: '  box   crushed ');
      expect(r[AdjustReason.reasonKey], 'Damaged');
      expect(r[AdjustReason.noteKey], 'box crushed');
      final Map empty = {};
      AdjustReason.stamp(empty, reason: null, note: '   ');
      expect(empty, isEmpty);
      final Map long = {};
      AdjustReason.stamp(long, note: 'x' * 500);
      expect(
        (long[AdjustReason.noteKey] as String).length,
        AdjustReason.maxNoteLength,
      );
    });

    test('a void reason goes on the sale, the header and History', () {
      final Map sale = {'receiptChain': []};
      AdjustReason.stampSale(
        sale,
        kind: 'void',
        reason: 'Pricing error',
        note: 'rang 2x',
      );
      expect(sale['voidReason'], 'Pricing error');
      expect(sale['voidReasonNote'], 'rang 2x');
      expect(sale['lastAdjustReason'], 'Pricing error');
      final List<ReceiptRow> rows = AdjustReason.saleRows(sale);
      expect(rows.map((r) => '${r.label}: ${r.value}'), [
        'Void reason: Pricing error',
        'Void note: rang 2x',
      ]);
      expect(AdjustReason.historyLines(sale), [
        'Void: Pricing error — rang 2x',
      ]);
    });

    test('nothing chosen: nothing saved', () {
      final Map sale = {};
      AdjustReason.stampSale(sale, kind: 'void');
      expect(sale, isEmpty);
    });

    test('partial refund and replacement sections carry their reason', () {
      final Map<String, dynamic> refund = {
        'stage': 'PARTIAL REFUND #1',
        'date': DateTime(2026, 1, 2).toIso8601String(),
        'refundAmount': 10.0,
        'items': [],
        AdjustReason.reasonKey: 'Customer changed mind',
      };
      final Map<String, dynamic> swap = {
        'stage': 'REPLACEMENT #1',
        'date': DateTime(2026, 1, 3).toIso8601String(),
        'oldAmount': 10.0,
        'newAmount': 10.0,
        'oldItems': [],
        'newItems': [],
        AdjustReason.reasonKey: 'Wrong item',
        AdjustReason.noteKey: 'size 9 not 8',
      };
      final ReceiptData r = ReceiptData.fromSale({
        'receiptNumber': 'TS1',
        'items': [],
        'grandTotal': 0.0,
        'status': 'Replaced',
        'refundHistory': [refund],
        'replacementHistory': [swap],
        'receiptChain': [refund, swap],
      });
      final String all = r.plainLines.join('\n');
      expect(all, contains('Reason Customer changed mind'));
      expect(all, contains('Reason Wrong item'));
      expect(all, contains('Note size 9 not 8'));
      for (final PaperWidth w in PaperWidth.values) {
        final String text = String.fromCharCodes(buildEscPosReceipt(r, w));
        expect(text, contains('Wrong item'));
        expect(text, contains('size 9 not 8'));
      }
    });
  });

  testWidgets('void asks for a reason; cancel changes nothing', (tester) async {
    await checkout(tester);
    await openSale(tester);
    await tester.tap(find.text('Void'));
    await settle(tester);
    expect(find.byKey(const Key('adjust-reason')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(onlySale()['isVoided'], isNot(isTrue));

    await openSale(tester);
    await tester.tap(find.text('Void'));
    await settle(tester);
    await pickReason(tester, 'Pricing error');
    await tester.enterText(
      find.byKey(const Key('adjust-reason-note')),
      'scanned twice',
    );
    await tester.tap(find.byKey(const Key('confirm-void')));
    await settle(tester);

    expect(onlySale()['isVoided'], isTrue);
    expect(onlySale()['voidReason'], 'Pricing error');
    expect(onlySale()['voidReasonNote'], 'scanned twice');
    final String receipt = ReceiptData.fromSale(onlySale()).plainLines
        .join('\n');
    expect(receipt, contains('Void reason Pricing error'));
    expect(receipt, contains('Void note scanned twice'));

    // History details show it.
    await openSale(tester);
    expect(find.byKey(const Key('history-adjust-reasons')), findsOneWidget);
    expect(find.text('Void: Pricing error — scanned twice'), findsOneWidget);
  });

  testWidgets('full refund saves the reason on the record and the sale', (
    tester,
  ) async {
    await checkout(tester);
    await openSale(tester);
    await tester.tap(find.text('Refund/Replace'));
    await settle(tester);
    await pickReason(tester, 'Damaged');
    await tester.enterText(
      find.byKey(const Key('adjust-reason-note')),
      'sole split',
    );
    await tester.tap(find.text('Confirm Refund'));
    await settle(tester);

    expect(onlySale()['isRefunded'], isTrue);
    expect(onlySale()['refundReason'], 'Damaged');
    final Map record = (onlySale()['receiptChain'] as List).lastWhere(
      (e) => e is Map && e['stage'] == 'REFUNDED',
    );
    expect(record[AdjustReason.reasonKey], 'Damaged');
    expect(record[AdjustReason.noteKey], 'sole split');
    expect(
      ReceiptData.fromSale(onlySale()).plainLines,
      contains('Refund reason Damaged'),
    );
    await openSale(tester);
    expect(find.text('Refund: Damaged — sole split'), findsOneWidget);
  });

  testWidgets('replacement saves the reason on its record and receipt', (
    tester,
  ) async {
    await checkout(tester);
    await openSale(tester);
    await tester.tap(find.text('Refund/Replace'));
    await settle(tester);
    await tester.tap(find.text('Replace'));
    await settle(tester);
    await pickReason(tester, 'Wrong item');
    await tester.tap(find.text('Confirm Replace'));
    await settle(tester);

    expect(onlySale()['isReplaced'], isTrue);
    final Map record = (onlySale()['replacementHistory'] as List).single;
    expect(record[AdjustReason.reasonKey], 'Wrong item');
    expect(onlySale()['lastAdjustKind'], 'replace');
    expect(
      ReceiptData.fromSale(onlySale()).plainLines,
      contains('Reason Wrong item'),
    );
    await openSale(tester);
    expect(find.text('Replacement #1: Wrong item'), findsOneWidget);
  });

  testWidgets('a refund without a reason still works', (tester) async {
    await checkout(tester);
    await openSale(tester);
    await tester.tap(find.text('Refund/Replace'));
    await settle(tester);
    await tester.tap(find.text('Confirm Refund'));
    await settle(tester);
    expect(onlySale()['isRefunded'], isTrue);
    expect(onlySale().containsKey('refundReason'), isFalse);
    expect(AdjustReason.historyLines(onlySale()), isEmpty);
  });
}
