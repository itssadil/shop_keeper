import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/cashbook/cashbook_math.dart';
import 'package:shopkeeper/cashbook/shift_report.dart';
import 'package:shopkeeper/screens/cashbook_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

final DateTime t0 = DateTime(2026, 11, 30, 9);
DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

Map<String, dynamic> sale({
  required int minute,
  required double total,
  String method = 'Cash',
  String device = 'till1',
  List chain = const [],
}) => {
  'id': 's$minute',
  'receiptNumber': 'R$minute',
  'completedAt': at(minute),
  'grandTotal': total,
  'tax': 0.0,
  'paymentMethod': method,
  'deviceId': device,
  'receiptChain': chain,
};

CashEntry entry(
  CashEntryType type,
  double amount,
  int minute, {
  String shift = 'shift1',
  String category = '',
}) => CashEntry(
  id: type == CashEntryType.shiftOpen ? shift : '$type$minute',
  type: type,
  at: at(minute),
  deviceId: 'till1',
  shiftId: shift,
  amount: amount,
  category: category,
);

void main() {
  group('saleMoneyEvents', () {
    test('sale, partial refund, exchange and void', () {
      final events = saleMoneyEvents({
        ...sale(minute: 10, total: 100),
        'originalGrandTotal': 100.0,
        'grandTotal': 60.0,
        'isVoided': true,
        'voidedAt': at(40).toIso8601String(),
        'receiptChain': [
          {'stage': 'ORIGINAL RECEIPT', 'date': at(10).toIso8601String()},
          {
            'stage': 'PARTIAL REFUND #1',
            'date': at(20).toIso8601String(),
            'refundAmount': 30.0,
          },
          {
            'stage': 'REPLACEMENT #1',
            'date': at(30).toIso8601String(),
            'oldAmount': 20.0,
            'newAmount': 30.0,
          },
        ],
      });
      expect(events.map((e) => e.kind), [
        SaleMoneyKind.sale,
        SaleMoneyKind.refund,
        SaleMoneyKind.exchange,
        SaleMoneyKind.voided,
      ]);
      expect(events.map((e) => e.amount), [100.0, -30.0, 10.0, -60.0]);
    });
  });

  group('summarizeShift', () {
    final entries = [
      entry(CashEntryType.shiftOpen, 50, 0),
      entry(CashEntryType.cashIn, 5, 5),
      entry(CashEntryType.expense, 10, 15, category: 'Supplies'),
      entry(CashEntryType.cashOut, 20, 50),
      entry(CashEntryType.shiftClose, 38, 60),
    ];
    final shift = shiftsFrom(entries).single;
    final sales = [
      sale(minute: -30, total: 99), // before the shift
      sale(minute: 10, total: 20),
      sale(minute: 12, total: 30, method: 'Card'),
      sale(minute: 14, total: 40, device: 'till2'), // other till
      sale(
        minute: 20,
        total: 8,
        chain: [
          {
            'stage': 'PARTIAL REFUND #1',
            'date': at(25).toIso8601String(),
            'refundAmount': 3.0,
          },
        ],
      ),
    ];

    final s = summarizeShift(shift: shift, entries: entries, sales: sales);

    test('takings by payment method for this till and shift only', () {
      expect(s.salesByMethod, {'Cash': 28.0, 'Card': 30.0});
      expect(s.refundsByMethod, {'Cash': 3.0});
      expect(s.netFor('Cash'), 25.0);
      expect(s.saleCount, 3);
      expect(s.refundCount, 1);
    });

    test('expected cash and over/short', () {
      // 50 float + 25 cash + 5 in − 20 out − 10 expense
      expect(s.expectedCash, 50.0);
      expect(s.countedCash, 38.0);
      expect(s.overShort, -12.0);
      expect(s.expensesByCategory, {'Supplies': 10.0});
    });

    test('Z report shows the figures', () {
      final report = buildShiftReport(s, currencySymbol: '£');
      expect(report.grandTotal.value, '£50.00');
      expect(report.payment.last.label, 'Short');
      expect(report.payment.last.value, '-£12.00');
      expect(report.headerLines.first, contains('(Z)'));
    });

    test('a quiet shift never shows "-0.00"', () {
      final quiet = summarizeShift(
        shift: shift,
        entries: entries
            .where(
              (e) =>
                  e.type == CashEntryType.shiftOpen ||
                  e.type == CashEntryType.shiftClose,
            )
            .toList(),
        sales: const [],
      );
      final report = buildShiftReport(quiet, currencySymbol: '£');
      final lines = [
        for (final section in report.sections)
          for (final row in section.rows) row.label,
      ];
      expect(lines, contains('Refunded / voided: £0.00'));
      expect(lines, contains('Cash out: £0.00'));
      expect(lines, contains('Expenses: £0.00'));
      expect(lines.where((l) => l.contains('-£0.00')), isEmpty);
    });
  });

  group('CashBook store', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await LocalStore.instance.init();
      CashBook.instance.load(const []);
      History.historyNotifier.value = [];
    });

    test('open, record, close', () {
      final book = CashBook.instance;
      expect(book.currentShift, isNull);
      expect(() => book.record(CashEntryType.cashIn, 5), throwsStateError);

      book.openShift(100);
      expect(book.currentShift, isNotNull);
      expect(() => book.openShift(10), throwsStateError);

      book.record(CashEntryType.expense, 15, category: 'Rent');
      final summary = book.closeShift(85);
      expect(summary.expectedCash, 85);
      expect(summary.overShort, 0);
      expect(book.currentShift, isNull);
    });

    test('entries round-trip and remote merge keeps existing ids', () {
      final book = CashBook.instance;
      book.openShift(10);
      final saved = book.toJsonList();
      book.load(saved);
      expect(book.entries.value, hasLength(1));
      book.mergeRemote([
        book.entries.value.single, // already known
        entry(CashEntryType.shiftOpen, 20, 0, shift: 'other'),
      ]);
      expect(book.entries.value, hasLength(2));
    });
  });

  testWidgets('cash book screen: open shift, expense, close', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    CashBook.instance.load(const []);
    History.historyNotifier.value = [];
    Currencies.selectByCode('GBP');

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(body: CashbookScreen()),
      ),
    );
    expect(find.text('No open shift'), findsOneWidget);

    await tester.tap(find.widgetWithText(ElevatedButton, 'Open shift'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '50');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Open shift').last);
    await tester.pumpAndSettle();
    expect(find.text('Expected in drawer'), findsOneWidget);
    expect(find.text('£50.00'), findsWidgets);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Expense'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '12.5');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('£37.50'), findsOneWidget);

    await tester.ensureVisible(
      find.widgetWithText(ElevatedButton, 'Close shift & count cash'),
    );
    await tester.tap(
      find.widgetWithText(ElevatedButton, 'Close shift & count cash'),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '37.50');
    await tester.pumpAndSettle();
    expect(find.text('Balanced'), findsOneWidget);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Close shift'));
    await tester.pumpAndSettle();
    // The Z report opens.
    expect(find.text('END OF DAY REPORT (Z)'), findsOneWidget);
  });
}
