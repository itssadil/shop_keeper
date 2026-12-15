// The Sales & Profit Summary (History, Profile) and Reports work profit out
// the same way: what was paid − tax − cost.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/reports/reports_screen.dart';
import 'package:shopkeeper/reports/sales_reports.dart';
import 'package:shopkeeper/services/demo_data.dart';
import 'package:shopkeeper/stock/stock_value.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/total_sales_filter_card.dart';

void main() {
  final DateTime now = DateTime.now();

  Map<String, dynamic> sale({
    required double total,
    double tax = 0,
    double? cost = 0,
    int qty = 1,
    Map<String, dynamic> extra = const {},
  }) => {
    'id': 's-$total-$tax-$cost',
    'completedAt': now,
    'grandTotal': total,
    'tax': tax,
    'items': [
      {
        'type': 'product',
        'name': 'Tea',
        'barcode': '111',
        'price': total / qty,
        'ogPrice': ?cost,
        'quantity': qty,
      },
    ],
    ...extra,
  };

  setUp(() {
    Products.products.clear();
    History.historyNotifier.value = [];
  });
  tearDown(() {
    Products.products.clear();
    History.historyNotifier.value = [];
  });

  double reportProfit() => SalesReport.build(
    sales: History.historyNotifier.value,
    from: DateTime(2000),
    to: DateTime(2100),
  ).profit;

  Future<void> pump(WidgetTester tester, Widget child, {double w = 400}) async {
    tester.view.physicalSize = Size(w, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: child));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Widget card() => const Scaffold(
    body: SingleChildScrollView(child: TotalSalesFilterCard()),
  );
  String text(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(Key(key))).data!;

  test('tax is never profit, whether prices include it or not', () {
    // £100 + 20% added on top, and £120 with 20% inside: the same sale.
    expect(SaleFigures.of(sale(total: 120, tax: 20, cost: 60)).profit, 40);
    expect(SaleFigures.of(sale(total: 100, cost: 60)).profit, 40);
  });

  test('voided and refunded sales earn nothing', () {
    for (final Map<String, dynamic> extra in [
      {'isVoided': true},
      {'isRefunded': true},
      {'status': 'Voided'},
      {'paymentStatus': 'Refunded'},
    ]) {
      final Map s = sale(total: 50, cost: 20, extra: extra);
      expect(SaleFigures.of(s).revenue, 0, reason: '$extra');
      expect(SaleFigures.of(s).profit, 0, reason: '$extra');
    }
    final Map part = sale(
      total: 50,
      cost: 20,
      extra: {'status': 'Partial Refund'},
    );
    expect(SaleFigures.of(part).profit, 30);
  });

  test('no saved cost: the product\'s cost price; a saved 0 stays 0', () {
    Products.products.add({'name': 'Tea', 'barcode': '111', 'ogPrice': 3.0});
    expect(SaleFigures.of(sale(total: 20, cost: null, qty: 2)).profit, 14);
    expect(SaleFigures.of(sale(total: 20, cost: 0, qty: 2)).profit, 20);
  });

  test('bad amounts count as 0', () {
    final SaleFigures f = SaleFigures.of({
      'grandTotal': double.nan,
      'tax': 'x',
      'items': null,
    });
    expect((f.revenue, f.tax, f.cost, f.profit), (0, 0, 0, 0));
  });

  testWidgets('the summary and Reports show the same figures', (tester) async {
    final DemoStore demo = DemoStore.build(
      products: DemoStore.sampleProducts(),
      discounts: [],
      now: now,
    );
    for (final List<Map<String, dynamic>> sales in [
      demo.sales,
      [
        sale(total: 120, tax: 20, cost: 60),
        sale(total: 10, tax: 1, cost: 45),
        sale(total: 999, tax: 99, cost: 1, extra: {'isVoided': true}),
      ],
      [sale(total: 12, tax: 2, cost: 40)],
      [],
    ]) {
      History.historyNotifier.value = sales;
      await pump(tester, card());
      final String revenue = text(tester, 'summary-sales');
      final String profit = text(tester, 'summary-profit');
      expect(profit, StockValue.money(reportProfit()));

      await pump(tester, ReportsScreen(now: now));
      for (final (String tile, String value) in [
        ('report-revenue', revenue),
        ('report-profit-total', profit),
      ]) {
        expect(
          find.descendant(
            of: find.byKey(Key(tile)),
            matching: find.text(value),
          ),
          findsOneWidget,
          reason: tile,
        );
      }
    }
  });

  testWidgets('a loss reads -£28.00; huge amounts fit at 320', (tester) async {
    History.historyNotifier.value = [sale(total: 12, tax: 0, cost: 40)];
    await pump(tester, card(), w: 320);
    expect(text(tester, 'summary-profit'), endsWith('28.00'));
    expect(text(tester, 'summary-profit'), startsWith('-'));
    History.historyNotifier.value = [sale(total: 987654321098.5)];
    await pump(tester, card(), w: 320);
  });

  test('the demo shop makes a profit on every product, tax taken out', () {
    for (final Map p in DemoStore.sampleProducts()) {
      final DemoStore demo = DemoStore.build(
        products: [p],
        discounts: [],
        now: now,
      );
      for (final Map s in demo.sales) {
        expect(
          SaleFigures.of(s).profit,
          greaterThan(0),
          reason: '${p['name']}',
        );
      }
    }
  });
}
