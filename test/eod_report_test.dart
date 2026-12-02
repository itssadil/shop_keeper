import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/cashbook/eod_report.dart';
import 'package:shopkeeper/cashbook/eod_report_screen.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

/// End-of-Day (Z) report: per-till numbers, tax, adjustments, cash drawer,
/// variance and the printed layout.
void main() {
  final DateTime day = DateTime(2026, 11, 20);
  DateTime at(int h, [int m = 0]) =>
      DateTime(day.year, day.month, day.day, h, m);

  Map<String, dynamic> sale(
    String receipt, {
    required String till,
    required String tillId,
    required double total,
    required double tax,
    String method = 'Cash',
    bool included = true,
    double rate = 0.2,
    DateTime? when,
    String device = 'dev-1',
  }) => {
    'receiptNumber': receipt,
    'completedAt': (when ?? at(10)).toIso8601String(),
    'paymentMethod': method,
    'grandTotal': total,
    'tax': tax,
    'taxRate': rate,
    'taxIncluded': included,
    'discounts': 0.0,
    'tillName': till,
    'tillId': tillId,
    'deviceId': device,
    'items': const [],
  };

  CashEntry entry(CashEntryType type, double amount, DateTime when) =>
      CashEntry(
        id: 'c${when.millisecondsSinceEpoch}${type.name}',
        type: type,
        at: when,
        deviceId: 'dev-1',
        deviceName: 'Front',
        shiftId: 'shift-1',
        amount: amount,
        note: type == CashEntryType.expense ? 'Milk' : '',
        category: type == CashEntryType.expense ? 'Supplies' : '',
      );

  // Till A (dev-1): two cash sales, one card sale; till B (dev-2): one.
  List<Map<String, dynamic>> history() {
    final Map<String, dynamic> partly = {
      ...sale('A1', till: 'Front', tillId: 'A', total: 120, tax: 20),
      'originalGrandTotal': 120.0,
      'originalTax': 20.0,
      'grandTotal': 90.0,
      'receiptChain': [
        {'stage': 'ORIGINAL RECEIPT', 'date': at(10).toIso8601String()},
        {
          'stage': 'PARTIAL REFUND #1',
          'date': at(15).toIso8601String(),
          'refundAmount': 30.0,
          'tillName': 'Back',
          'tillId': 'B',
          'deviceId': 'dev-2',
          'reason': 'Damaged',
        },
      ],
    };
    final Map<String, dynamic> swapped = {
      ...sale('A2', till: 'Front', tillId: 'A', total: 50, tax: 0, rate: 0),
      'receiptChain': [
        {
          'stage': 'REPLACEMENT #1',
          'date': at(16).toIso8601String(),
          'oldAmount': 20.0,
          'newAmount': 25.0,
          'tillName': 'Front',
          'tillId': 'A',
          'reason': 'Wrong item',
        },
      ],
    };
    final Map<String, dynamic> card = sale(
      'A3',
      till: 'Front',
      tillId: 'A',
      total: 33,
      tax: 3,
      method: 'Card',
      included: false,
      rate: 0.1,
    );
    final Map<String, dynamic> voided = {
      ...sale('A4', till: 'Front', tillId: 'A', total: 10, tax: 0, rate: 0),
      'isVoided': true,
      'voidedAt': at(17).toIso8601String(),
      'voidedTillName': 'Front',
      'voidedTillId': 'A',
      'voidReason': 'Pricing error',
    };
    final Map<String, dynamic> refunded = {
      ...sale('B1', till: 'Back', tillId: 'B', total: 40, tax: 0, rate: 0),
      'deviceId': 'dev-2',
      'isRefunded': true,
      'receiptChain': [
        {
          'stage': 'REFUNDED',
          'date': at(18).toIso8601String(),
          'refundAmount': 40.0,
          'tillName': 'Back',
          'tillId': 'B',
        },
      ],
    };
    final Map<String, dynamic> yesterday = sale(
      'A0',
      till: 'Front',
      tillId: 'A',
      total: 999,
      tax: 0,
      when: day.subtract(const Duration(hours: 2)),
    );
    // Before tills were tracked: counts on till A through its device.
    final Map<String, dynamic> legacy = {
      ...sale('L1', till: '', tillId: '', total: 5, tax: 0, rate: 0),
      'tillName': null,
      'tillId': null,
    };
    return [partly, swapped, card, voided, refunded, yesterday, legacy];
  }

  final List<CashEntry> cash = [
    entry(CashEntryType.shiftOpen, 100, at(8)),
    entry(CashEntryType.cashIn, 20, at(9)),
    entry(CashEntryType.cashOut, 50, at(12)),
    entry(CashEntryType.expense, 5, at(13)),
  ];

  EodSummary tillA({double? counted}) {
    final w = dayWindow(day);
    return summarizeDay(
      sales: history(),
      entries: cash,
      from: w.from,
      to: w.to,
      tillId: 'A',
      tillName: 'Front',
      deviceIds: {'dev-1'},
      countedCash: counted,
    );
  }

  group('summary', () {
    test('till A: sales, tax, adjustments and methods', () {
      final EodSummary s = tillA();
      // A1, A2, A3, A4 and the legacy sale; yesterday's is outside.
      expect(s.saleCount, 5);
      expect(s.grossSales, closeTo(120 + 50 + 33 + 10 + 5, 1e-9));
      expect(s.taxIncluded, closeTo(20, 1e-9));
      expect(s.taxAdded, closeTo(3, 1e-9));
      expect(s.taxByLabel['VAT (20%) included'], closeTo(20, 1e-9));
      expect(s.taxByLabel['VAT (10%)'], closeTo(3, 1e-9));
      expect(s.netSalesExTax, closeTo(218 - 23, 1e-9));
      // The partial refund was processed on till B: not on A's report.
      expect(s.countOf(EodKind.partialRefund), 0);
      expect(s.countOf(EodKind.replacement), 1);
      expect(s.totalOf(EodKind.replacement), closeTo(5, 1e-9));
      expect(s.countOf(EodKind.voided), 1);
      expect(s.totalOf(EodKind.voided), closeTo(10, 1e-9));
      expect(s.byMethod['Card'], closeTo(33, 1e-9));
      expect(s.cashTakings, closeTo(120 + 50 + 5 + 10 - 10 + 5, 1e-9));
      expect(s.nonCashTakings, closeTo(33, 1e-9));
      expect(s.netTakings, closeTo(s.cashTakings + 33, 1e-9));
    });

    test('till B: the refunds it processed, with the original till', () {
      final w = dayWindow(day);
      final EodSummary s = summarizeDay(
        sales: history(),
        entries: cash,
        from: w.from,
        to: w.to,
        tillId: 'B',
        tillName: 'Back',
        deviceIds: {'dev-2'},
      );
      expect(s.saleCount, 1);
      expect(s.countOf(EodKind.partialRefund), 1);
      expect(s.totalOf(EodKind.partialRefund), closeTo(30, 1e-9));
      expect(s.countOf(EodKind.refund), 1);
      expect(s.moneyBack, closeTo(70, 1e-9));
      final EodEvent partial = s.events.firstWhere(
        (e) => e.kind == EodKind.partialRefund,
      );
      expect(partial.originalTill, 'Front');
      expect(partial.processedTill, 'Back');
      expect(partial.reason, 'Damaged');
      // No cash book entries from dev-2.
      expect(s.openingFloat, 0);
      expect(s.netTakings, closeTo(40 - 30 - 40, 1e-9));
    });

    test('all tills add up', () {
      final w = dayWindow(day);
      final EodSummary all = summarizeDay(
        sales: history(),
        entries: cash,
        from: w.from,
        to: w.to,
      );
      expect(all.saleCount, 6);
      expect(all.tillName, 'All tills');
      expect(all.moneyBack, closeTo(30 + 40 + 10, 1e-9));
    });

    test('expected cash and variance: balanced, over, short', () {
      final EodSummary s = tillA();
      // float 100 + cash 180 + in 20 - out 50 - expenses 5
      expect(s.expectedCash, closeTo(100 + s.cashTakings + 20 - 50 - 5, 1e-9));
      expect(s.variance, isNull);
      expect(s.varianceStatus, isNull);
      final double e = s.expectedCash;
      expect(tillA(counted: e).varianceStatus, CashVariance.balanced);
      expect(tillA(counted: e + 2.5).varianceStatus, CashVariance.over);
      expect(tillA(counted: e + 2.5).variance, closeTo(2.5, 1e-9));
      expect(tillA(counted: e - 1).varianceStatus, CashVariance.short);
      expect(tillA(counted: e - 1).variance, closeTo(-1, 1e-9));
    });
  });

  group('printed report', () {
    final StoreProfile store = const StoreProfile(name: 'Corner Shop');
    ReceiptData report({double? counted}) => buildEodReport(
      tillA(counted: counted),
      profile: store,
      currencySymbol: '£',
      printedAt: at(22),
    );

    test('on screen: every section and the variance', () {
      final List<String> lines = report(counted: tillA().expectedCash - 1)
          .plainLines;
      final String all = lines.join('\n');
      expect(all, contains('END OF DAY REPORT (Z)'));
      expect(all, contains('Front'));
      expect(all, contains('Gross sales £218.00'));
      expect(all, contains('VAT (20%) included £20.00'));
      expect(all, contains('VAT (10%) £3.00'));
      expect(all, contains('Voids (1) -£10.00'));
      expect(all, contains('Replacements (1) £5.00'));
      expect(all, contains('Card £33.00'));
      expect(all, contains('Non-cash total £33.00'));
      expect(all, contains('Opening float £100.00'));
      expect(all, contains('Expenses -£5.00'));
      expect(all, contains('Short -£1.00'));
      expect(all, contains('Reason: Pricing error'));
      expect(all, contains('Expense (Supplies) - Milk'));
      // Zero amounts never print as "-0.00".
      final String quiet = buildEodReport(
        summarizeDay(
          sales: const [],
          entries: const [],
          from: dayWindow(day).from,
          to: dayWindow(day).to,
        ),
        profile: store,
        currencySymbol: '£',
      ).plainLines.join('\n');
      expect(quiet, contains('Cash out £0.00'));
      expect(quiet, isNot(contains('-0.00')));
    });

    for (final PaperWidth paper in PaperWidth.values) {
      test('${paper.name}: fits the paper and prints the key lines', () {
        final ReceiptData r = report(counted: 300);
        final String text = String.fromCharCodes(buildEscPosReceipt(r, paper));
        expect(text, contains('END OF DAY REPORT (Z)'));
        expect(text, contains('NET TAKINGS'));
        expect(text, contains('EXPECTED CASH'));
        expect(text, contains('Counted cash'));
        final ReceiptTextLayout t = ReceiptTextLayout(paper.columns);
        final List<ReceiptRow> rows = [
          ...r.meta,
          ...r.totals,
          r.grandTotal,
          ...r.payment,
          for (final ReceiptSection s in r.sections) ...s.rows,
        ];
        for (final ReceiptRow row in rows) {
          final List<String> out = row.value.isEmpty
              ? t.wrap(row.label)
              : t.row(row.label, row.value);
          for (final String l in out) {
            expect(
              l.length,
              lessThanOrEqualTo(paper.columns),
              reason: '"$l" on ${paper.name}',
            );
          }
        }
      });
    }
  });

  testWidgets('screen: counted cash shows the variance', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
      name: 'Corner Shop',
      setupComplete: true,
      tills: [
        Till(id: 'A', name: 'Front'),
        Till(id: 'B', name: 'Back'),
      ],
    );
    Currencies.selectByCode('GBP');
    TillStamp.debugTillId = 'A';
    TillStamp.debugTillName = 'Front';
    addTearDown(() {
      TillStamp.debugTillId = null;
      TillStamp.debugTillName = null;
    });
    History.historyNotifier.value = [
      sale('S1', till: 'Front', tillId: 'A', total: 30, tax: 0, when: at(11)),
      sale('S2', till: 'Back', tillId: 'B', total: 70, tax: 0, when: at(11)),
    ];
    CashBook.instance.load(const []);
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: EodReportScreen(day: day),
      ),
    );
    await tester.pumpAndSettle();
    // This device's till is picked: only S1 counts.
    expect(find.text('Expected cash in the drawer: £30.00'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('eod-counted')), '28');
    await tester.pumpAndSettle();
    expect(find.text('Short by £2.00 (expected £30.00)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('eod-till')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All tills').last);
    await tester.pumpAndSettle();
    expect(find.text('Over by £0.00 (expected £100.00)'), findsNothing);
    expect(find.text('Short by £72.00 (expected £100.00)'), findsOneWidget);
    expect(find.text('END OF DAY REPORT (Z)'), findsOneWidget);
  });
}
