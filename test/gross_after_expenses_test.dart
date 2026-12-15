// Total revenue, total expenses and gross after expenses, in the Reports
// screen's Expenses section and on the full Expenses report.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/cashbook/expenses.dart';
import 'package:shopkeeper/cashbook/expenses_screen.dart';
import 'package:shopkeeper/reports/reports_screen.dart';
import 'package:shopkeeper/reports/sales_reports.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/stock/stock_value.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

final CashBook book = CashBook.instance;
final DateTime now = DateTime(2026, 12, 15, 16, 17);
DateTime daysAgo(int days) => DateTime(2026, 12, 15 - days, 12);

Finder k(String key) => find.byKey(Key(key));
String textOf(WidgetTester tester, String key) =>
    tester.widget<Text>(k(key)).data!;

/// Costs half its price; [tax] is inside the price.
Map<String, dynamic> sale(
  String id,
  double price,
  DateTime at, {
  double tax = 0,
  Map<String, dynamic> extra = const {},
}) => {
  'id': id,
  'receiptNumber': id,
  'completedAt': at,
  'items': [
    {
      'name': 'Dinner Set',
      'barcode': 'D1',
      'price': price,
      'ogPrice': price / 2,
      'quantity': 1,
    },
  ],
  'subtotal': price,
  'tax': tax,
  'taxIncluded': true,
  'grandTotal': price,
  'paymentMethod': 'Cash',
  ...extra,
};

Future<void> pumpAt(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(800, 4000),
  bool dark = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(theme: dark ? AppTheme.dark() : AppTheme.light(), home: home),
  );
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(k(key));
  await tester.pump();
  await tester.tap(k(key));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
      name: 'Corner Shop',
      currencyCode: 'BDT',
      setupComplete: true,
    );
    Currencies.selectByCode('BDT');
    book.load(const []);
    Products.products.clear();
    // Gross profit is half of each: 500, 1000, 2000, 4000, 8000.
    History.historyNotifier.value = [
      sale('today', 1000, daysAgo(0)),
      sale('5 days', 2000, daysAgo(5)),
      sale('20 days', 4000, daysAgo(20)), // 25 November
      sale('60 days', 8000, daysAgo(60)),
      sale('200 days', 16000, daysAgo(200)),
      sale('void', 99999, daysAgo(0), extra: {'isVoided': true}),
      sale('refunded', 99999, daysAgo(0), extra: {'isRefunded': true}),
    ];
    for (final (int days, double amount, String category) in const [
      (0, 1000, 'Rent'),
      (5, 200, 'Bill'),
      (20, 300, 'Staff salary'),
      (60, 400, 'Other'),
      (200, 500, 'Rent'),
    ]) {
      book.recordExpense(amount: amount, category: category, at: daysAgo(days));
    }
  });

  tearDown(() {
    book.load(const []);
    History.historyNotifier.value = [];
    StoreProfileState.notifier.value = const StoreProfile();
    Currencies.selectByCode('GBP');
  });

  group('the figures', () {
    ExpenseResult of(ExpensePeriod p) {
      final w = p.window(now);
      return ExpenseResult.between(w.from, w.to);
    }

    test('same revenue and gross profit as the sales report', () {
      for (final ExpensePeriod p in ExpensePeriod.values) {
        final w = p.window(now);
        final SalesReport r = SalesReport.build(
          sales: History.historyNotifier.value,
          from: w.from,
          to: w.to,
        );
        expect(of(p).revenue, r.revenue);
        expect(of(p).grossProfit, r.profit);
        expect(of(p).grossAfterExpenses, r.profit - of(p).expenses);
      }
    });

    test('tax comes out of the gross profit, not the revenue', () {
      History.historyNotifier.value = [
        sale('taxed', 1200, daysAgo(0), tax: 200),
      ];
      final ExpenseResult r = of(ExpensePeriod.today);
      expect(r.revenue, 1200);
      expect(r.grossProfit, 400); // 1200 − 200 tax − 600 cost
      expect(r.grossAfterExpenses, -600);
    });

    test('stock purchases stay in the total but are not deducted', () {
      final ExpenseResult before = of(ExpensePeriod.today);
      expect(before.stockPurchases, 0);
      final CashEntry stock = book.recordExpense(
        amount: 700,
        category: 'Stock purchase',
        at: daysAgo(0),
      );
      final ExpenseResult after = of(ExpensePeriod.today);
      expect(after.expenses, before.expenses + 700);
      expect(after.stockPurchases, 700);
      expect(after.grossAfterExpenses, before.grossAfterExpenses);
      book.removeExpense(stock.id);
      expect(of(ExpensePeriod.today).stockPurchases, 0);
    });

    test('both ends of a period count, the next moment does not', () {
      final w = ExpensePeriod.lastMonth.window(DateTime(2026, 1, 31));
      expect(w.from, DateTime(2025, 12));
      expect(w.to.isBefore(DateTime(2026)), isTrue);
      History.historyNotifier.value = [
        sale('a', 100, w.from),
        sale('b', 100, DateTime(2025, 12, 31, 23, 59, 59, 999)),
        sale('c', 100, DateTime(2026)),
      ];
      expect(ExpenseResult.between(w.from, w.to).revenue, 200);
    });

    test('NaN and blanks count as 0, the rest still adds up', () {
      History.historyNotifier.value = [
        sale('ok', 100, daysAgo(0)),
        sale('nan', 100, daysAgo(0), extra: {'grandTotal': double.nan}),
        sale('blank', 0, daysAgo(0), extra: {'grandTotal': '', 'tax': null}),
      ];
      final ExpenseResult r = of(ExpensePeriod.today);
      expect(r.revenue, 100);
      expect(r.grossProfit.isFinite, isTrue);
      expect(r.grossAfterExpenses.isFinite, isTrue);
      History.historyNotifier.value = [];
      book.load(const []);
      expect(of(ExpensePeriod.all).grossAfterExpenses, 0);
    });

    test('negative money', () {
      expect(StockValue.money(-500), '-৳500.00');
      expect(StockValue.money(-0.001), '৳0.00');
      expect(StockValue.money(-0.0), '৳0.00');
      expect(StockValue.money(double.nan), '৳0.00');
      expect(StockValue.money(double.negativeInfinity), '৳0.00');
    });
  });

  testWidgets('Reports: follows each period; the cards stay before expenses', (
    tester,
  ) async {
    await pumpAt(tester, ReportsScreen(now: now));
    for (final (
          String period,
          String revenue,
          String gross,
          String expenses,
          String net,
        )
        in const [
          ('today', '৳1000.00', '৳500.00', '৳1000.00', '-৳500.00'),
          ('week', '৳3000.00', '৳1500.00', '৳1200.00', '৳300.00'),
          ('month', '৳7000.00', '৳3500.00', '৳1500.00', '৳2000.00'),
          ('quarter', '৳15000.00', '৳7500.00', '৳1900.00', '৳5600.00'),
        ]) {
      await tap(tester, 'report-period-$period');
      expect(textOf(tester, 'report-expenses-revenue'), revenue);
      expect(textOf(tester, 'report-expenses-total'), expenses);
      expect(textOf(tester, 'report-expenses-net'), net);
      expect(textOf(tester, 'report-expenses-note'), contains(gross));
      for (final (String card, String value) in [
        ('report-revenue', revenue),
        ('report-profit-total', gross),
      ]) {
        expect(
          find.descendant(of: k(card), matching: find.text(value)),
          findsOneWidget,
          reason: '$period: $card',
        );
      }
    }
    expect(find.text('Gross after expenses'), findsOneWidget);
    expect(find.textContaining('Not taken off'), findsNothing);
  });

  testWidgets('Expenses report: follows each filter, and new sales', (
    tester,
  ) async {
    await pumpAt(tester, ExpensesScreen(now: () => now));
    for (final (String period, String revenue, String expenses, String net)
        in const [
          ('all', '৳31000.00', '৳2400.00', '৳13100.00'),
          ('today', '৳1000.00', '৳1000.00', '-৳500.00'),
          ('lastMonth', '৳4000.00', '৳300.00', '৳1700.00'),
          ('month', '৳3000.00', '৳1200.00', '৳300.00'),
        ]) {
      await tap(tester, 'expenses-period-$period');
      expect(textOf(tester, 'expenses-revenue'), revenue, reason: period);
      expect(textOf(tester, 'expenses-total'), expenses, reason: period);
      expect(textOf(tester, 'expenses-net'), net, reason: period);
    }
    History.historyNotifier.value = [
      ...History.historyNotifier.value,
      sale('new', 600, now),
    ];
    await tester.pumpAndSettle();
    expect(textOf(tester, 'expenses-revenue'), '৳3600.00');
    expect(textOf(tester, 'expenses-net'), '৳600.00');
  });

  testWidgets('stock purchases: listed, not deducted, and the note says so', (
    tester,
  ) async {
    for (final (Widget screen, String prefix) in [
      (ReportsScreen(now: now), 'report-expenses-'),
      (ExpensesScreen(now: () => now), 'expenses-'),
    ]) {
      await pumpAt(tester, screen);
      final String net = textOf(tester, '${prefix}net');
      expect(textOf(tester, '${prefix}note'), isNot(contains('Stock')));
      final CashEntry stock = book.recordExpense(
        amount: 700,
        category: 'Stock purchase',
        at: daysAgo(0),
      );
      await tester.pumpAndSettle();
      expect(textOf(tester, '${prefix}net'), net);
      expect(
        textOf(tester, '${prefix}note'),
        contains('Stock purchases of ৳700.00 are not taken off'),
      );
      expect(k('expenses-category-Stock purchase'), findsOneWidget);
      book.removeExpense(stock.id);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a loss is red, a gain is not', (tester) async {
    await pumpAt(tester, ExpensesScreen(now: () => now));
    Color? color() => tester.widget<Text>(k('expenses-net')).style!.color;
    final Color? gain = color();
    await tap(tester, 'expenses-period-today');
    expect(color(), isNot(gain));
  });

  group('layout', () {
    for (final double width in const [320, 360, 390, 412, 600, 768, 1280]) {
      for (final bool dark in const [false, true]) {
        testWidgets('${width.toInt()} px (${dark ? 'dark' : 'light'})', (
          tester,
        ) async {
          History.historyNotifier.value = [sale('big', 123456789012.5, now)];
          book.recordExpense(
            amount: 987654321098.5,
            category: 'Staff salary',
            at: now,
          );
          book.recordExpense(
            amount: 987654321098.5,
            category: 'Stock purchase', // the longest note
            at: now,
          );
          for (final (Widget screen, String prefix) in [
            (ReportsScreen(now: now), 'report-expenses-'),
            (ExpensesScreen(now: () => now), 'expenses-'),
          ]) {
            await pumpAt(tester, screen, size: Size(width, 4000), dark: dark);
            expect(tester.takeException(), isNull, reason: prefix);
            expect(textOf(tester, '${prefix}net'), startsWith('-৳'));
            for (final String key in ['revenue', 'total', 'net', 'note']) {
              final Rect r = tester.getRect(k('$prefix$key'));
              expect(r.left, greaterThanOrEqualTo(0), reason: key);
              expect(r.right, lessThanOrEqualTo(width), reason: key);
            }
            await tester.pumpWidget(const SizedBox());
          }
        });
      }
    }
  });
}
