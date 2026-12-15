// Expenses on the main Reports screen: the same cash book records, beside
// the sales figures and never mixed into them; and the screen's layout on
// every width.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/eod_report.dart';
import 'package:shopkeeper/cashbook/expenses.dart';
import 'package:shopkeeper/cashbook/expenses_screen.dart';
import 'package:shopkeeper/reports/reports_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/stock/stock_value.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/time_format.dart';

final CashBook book = CashBook.instance;
final DateTime now = DateTime(2026, 12, 15, 16, 17);

Finder k(String key) => find.byKey(Key(key));
String textOf(WidgetTester tester, String key) =>
    tester.widget<Text>(k(key)).data!;

Map<String, dynamic> sale(String id, double price, DateTime at) => {
  'id': id,
  'receiptNumber': id,
  'completedAt': at,
  'items': [
    {
      'name': 'Nine Piece Dinner Set With A Long Name',
      'barcode': 'D1',
      'price': price,
      'ogPrice': price / 2,
      'quantity': 1,
    },
  ],
  'subtotal': price,
  'tax': 0.0,
  'grandTotal': price,
  'paymentMethod': 'Cash',
};

Future<void> pumpAt(
  WidgetTester tester, {
  Size size = const Size(800, 3000),
  bool dark = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.dark() : AppTheme.light(),
      home: ReportsScreen(now: now),
    ),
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
    History.historyNotifier.value = [
      sale('S1', 1000, now.subtract(const Duration(hours: 1))),
    ];
    Products.products
      ..clear()
      ..add({
        'name': 'Mug',
        'barcode': 'M1',
        'price': 300.0,
        'ogPrice': 200.0,
        'stock': 12,
      });
  });

  tearDown(() {
    book.load(const []);
    History.historyNotifier.value = [];
    Products.products.clear();
    StoreProfileState.notifier.value = const StoreProfile();
    Currencies.selectByCode('GBP');
  });

  /// Today, 5, 20, 60 and 200 days ago.
  void record() {
    for (final (int days, double amount, String category) in const [
      (0, 10, 'Bill'),
      (5, 100, 'Rent'),
      (20, 1000, 'Staff salary'),
      (60, 10000, 'Rent'),
      (200, 100000, 'Other'),
    ]) {
      book.recordExpense(
        amount: amount,
        category: category,
        at: now.subtract(Duration(days: days)),
      );
    }
  }

  test('between includes both ends', () {
    final DateTime from = DateTime(2026, 12, 1);
    final DateTime to = DateTime(2026, 12, 2);
    for (final DateTime at in [
      from.subtract(const Duration(milliseconds: 1)),
      from,
      to,
      to.add(const Duration(milliseconds: 1)),
    ]) {
      book.recordExpense(amount: 1, category: 'Bill', at: at);
    }
    expect(Expenses.between(from, to).map((e) => e.at), [to, from]);
  });

  testWidgets('follows the report period, with a total per category', (
    tester,
  ) async {
    record();
    await pumpAt(tester);
    for (final (String period, String total, List<String> categories) in const [
      ('week', '৳110.00', ['Rent', 'Bill']),
      ('today', '৳10.00', ['Bill']),
      ('month', '৳1110.00', ['Staff salary', 'Rent', 'Bill']),
      ('quarter', '৳11110.00', ['Rent', 'Staff salary', 'Bill']),
    ]) {
      await tap(tester, 'report-period-$period');
      expect(textOf(tester, 'report-expenses-total'), total, reason: period);
      for (final String c in CashBook.expenseCategories) {
        expect(
          k('expenses-category-$c'),
          categories.contains(c) ? findsOneWidget : findsNothing,
          reason: '$period: $c',
        );
      }
      expect(textOf(tester, 'report-expenses-all'), '৳111110.00');
    }
  });

  testWidgets('no expenses: ৳0.00; a new one shows at once', (tester) async {
    await pumpAt(tester);
    expect(textOf(tester, 'report-expenses-total'), '৳0.00');
    expect(find.text('No expenses in this period.'), findsOneWidget);
    final e = book.recordExpense(amount: 75, category: 'Bill', at: now);
    await tester.pumpAndSettle();
    expect(textOf(tester, 'report-expenses-total'), '৳75.00');
    book.removeExpense(e.id);
    await tester.pumpAndSettle();
    expect(textOf(tester, 'report-expenses-total'), '৳0.00');
  });

  testWidgets('never part of revenue, profit or the stock cost', (
    tester,
  ) async {
    String tile(String key) => tester
        .widgetList<Text>(
          find.descendant(of: k(key), matching: find.byType(Text)),
        )
        .last
        .data!;
    await pumpAt(tester);
    final List<String> before = [
      for (final t in ['report-sales', 'report-revenue', 'report-profit-total'])
        tile(t),
    ];
    expect(before, ['1', '৳1000.00', '৳500.00']);
    record();
    await tester.pumpAndSettle();
    expect([
      for (final t in ['report-sales', 'report-revenue', 'report-profit-total'])
        tile(t),
    ], before);
    expect(StockValue.of(Products.products).cost, 2400);
  });

  test('End of Day (Z): only drawer expenses, the report has both', () {
    book.openShift(100);
    book
      ..recordExpense(amount: 60, category: 'Rent')
      ..recordExpense(amount: 10, category: 'Bill', fromDrawer: true);
    final DateTime t = DateTime.now();
    final DateTime from = t.subtract(const Duration(hours: 1));
    final DateTime to = t.add(const Duration(hours: 1));
    final EodSummary z = summarizeDay(
      sales: const [],
      entries: book.entries.value,
      from: from,
      to: to,
    );
    expect(z.expenses, 10);
    expect(z.expectedCash, 90);
    expect(Expenses.total(Expenses.between(from, to)), 70);
  });

  for (final (TimeFormat f, String shown) in const [
    (TimeFormat.h12, '15/12/2026 4:17 PM'),
    (TimeFormat.h24, '15/12/2026 16:17'),
  ]) {
    testWidgets('opens the full report; ${f.code} dates; changes come back', (
      tester,
    ) async {
      StoreProfileState.notifier.value = StoreProfileState.current.copyWith(
        timeFormat: f,
      );
      record();
      await pumpAt(tester);
      await tap(tester, 'report-expenses-open');
      expect(find.byType(ExpensesScreen), findsOneWidget);
      expect(textOf(tester, 'expenses-total'), '৳111110.00');
      expect(find.text(shown), findsOneWidget);
      for (final (String period, String total) in const [
        ('today', '৳10.00'),
        ('month', '৳110.00'),
        ('lastMonth', '৳1000.00'),
        ('all', '৳111110.00'),
      ]) {
        await tap(tester, 'expenses-period-$period');
        expect(textOf(tester, 'expenses-total'), total, reason: period);
      }

      final String id = Expenses.of().first.id; // today's bill
      await tap(tester, 'expense-menu-$id');
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      await tap(tester, 'expense-remove-confirm');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(textOf(tester, 'report-expenses-total'), '৳100.00');
      expect(textOf(tester, 'report-expenses-all'), '৳111100.00');
    });
  }

  group('layout', () {
    for (final double width in const [320, 360, 390, 412, 600, 768, 1280]) {
      for (final bool dark in const [false, true]) {
        testWidgets('${width.toInt()} px (${dark ? 'dark' : 'light'})', (
          tester,
        ) async {
          StoreProfileState.notifier.value = StoreProfileState.current.copyWith(
            timeFormat: TimeFormat.h12,
          );
          record();
          book.recordExpense(
            amount: 98765432109.5,
            category: 'Staff salary',
            at: now,
          );
          History.historyNotifier.value = [
            sale('S1', 1234567.89, now.subtract(const Duration(hours: 1))),
            sale('S2', 2599, now.subtract(const Duration(hours: 4))),
          ];
          // Tall enough to build and lay out every section.
          await pumpAt(tester, size: Size(width, 4000), dark: dark);
          expect(tester.takeException(), isNull);
          expect(k('report-slow'), findsOneWidget);
          for (final String key in [
            'report-sales',
            'report-profit-total',
            'report-expenses-total',
            'report-expenses-open',
            'report-expenses-all',
            'best-by-qty',
            'best-by-revenue',
          ]) {
            final Rect r = tester.getRect(k(key));
            expect(r.left, greaterThanOrEqualTo(0), reason: key);
            expect(r.right, lessThanOrEqualTo(width), reason: key);
          }
          // At least two figures share a row, on the narrowest phone too.
          expect(
            tester.getRect(k('report-sales')).top,
            tester.getRect(k('report-revenue')).top,
          );
          await tap(tester, 'best-by-revenue');
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
