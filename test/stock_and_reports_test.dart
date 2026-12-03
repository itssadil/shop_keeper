import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/reports/reports_screen.dart';
import 'package:shopkeeper/reports/sales_reports.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/stock/stock_control.dart';
import 'package:shopkeeper/stock/stock_screen.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/stock_alerts.dart';
import 'package:shopkeeper/utils/stock_helper.dart';

/// Stock receiving, adjustments with reasons, the reorder list, and the
/// sales reports.
void main() {
  Map<String, dynamic> product(
    String name,
    String code, {
    int? stock = 20,
    double price = 12,
    double cost = 5,
  }) => {
    'type': 'product',
    'name': name,
    'barcode': code,
    'price': price,
    'ogPrice': cost,
    'stock': ?stock,
    'discountType': 'amount',
    'discountValue': 0,
  };

  Map productAt(String code) =>
      Products.products.firstWhere((p) => p['barcode'] == code) as Map;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    Currencies.selectByCode('GBP');
    StoreProfileState.notifier.value = const StoreProfile(
      name: 'Corner Shop',
      setupComplete: true,
    );
    TillStamp.debugTillName = 'Front';
    TillStamp.debugTillId = 'A';
    Products.products
      ..clear()
      ..addAll([
        product('Tea', 'T1'),
        product('Jam', 'J1', stock: 3),
        product('Milk', 'M1', stock: 0),
        {
          ...product('Apples', 'A1', stock: null),
          'unit': 'kg',
          'trackStock': false,
        },
      ]);
    History.historyNotifier.value = [];
  });

  tearDown(() {
    TillStamp.debugTillName = null;
    TillStamp.debugTillId = null;
  });

  group('receive', () {
    test('adds stock, updates the cost price and logs it', () {
      final StockLogEntry e = StockControl.receive(
        productAt('T1'),
        qty: 12,
        supplier: ' Acme ',
        reference: 'INV-7',
        unitCost: 4.5,
        now: DateTime(2026, 12, 1, 9),
      );
      final Map p = productAt('T1');
      expect(p['stock'], 32);
      expect(p['ogPrice'], 4.5);
      expect(e.previousUnitCost, 5);
      expect(e.summary, 'Received +12 from Acme (INV-7)');
      expect(e.till, 'Front');
      expect(StockControl.logOf(p).single.stockAfter, 32);
      expect(p[TillStamp.updatedOnTillKey], 'Front');
    });

    test('keeps the cost when none is given; refuses bad input', () {
      StockControl.receive(productAt('J1'), qty: 2);
      expect(productAt('J1')['ogPrice'], 5);
      expect(productAt('J1')['stock'], 5);
      expect(
        () => StockControl.receive(productAt('J1'), qty: 0),
        throwsArgumentError,
      );
      expect(
        () => StockControl.receive(productAt('J1'), qty: 1, unitCost: -1),
        throwsArgumentError,
      );
      expect(
        () => StockControl.receive(productAt('A1'), qty: 1),
        throwsArgumentError,
        reason: 'weighed items have no unit stock',
      );
    });

    test('the log keeps the newest entries only', () {
      for (int i = 0; i < StockControl.maxLog + 5; i++) {
        StockControl.receive(productAt('T1'), qty: 1);
      }
      expect(
        StockControl.logOf(productAt('T1')),
        hasLength(StockControl.maxLog),
      );
    });
  });

  group('adjust', () {
    test('damaged / theft / expired remove stock with a reason', () {
      final StockLogEntry e = StockControl.adjust(
        productAt('T1'),
        reason: 'Damaged',
        qty: 2,
        note: 'dropped',
      );
      expect(productAt('T1')['stock'], 18);
      expect(e.delta, -2);
      expect(e.summary, 'Damaged -2: dropped');
      StockControl.adjust(productAt('T1'), reason: 'Theft', qty: 1);
      StockControl.adjust(productAt('T1'), reason: 'Expired', qty: 1);
      expect(productAt('T1')['stock'], 16);
      expect(StockControl.logOf(productAt('T1')).map((x) => x.reason), [
        'Damaged',
        'Theft',
        'Expired',
      ]);
    });

    test('miscount sets the counted stock (up or down)', () {
      StockControl.adjust(productAt('J1'), reason: 'Miscount', qty: 7);
      expect(productAt('J1')['stock'], 7);
      expect(StockControl.logOf(productAt('J1')).last.delta, 4);
      StockControl.adjust(productAt('J1'), reason: 'Miscount', qty: 0);
      expect(productAt('J1')['stock'], 0);
    });

    test('validation messages', () {
      String? check(String reason, int? qty, [String code = 'J1']) =>
          StockControl.validateAdjust(
            productAt(code),
            reason: reason,
            qty: qty,
          );
      expect(check('Lost', 1), 'Pick a reason.');
      expect(check('Damaged', null), 'Enter how many units to remove.');
      expect(check('Damaged', 0), 'Enter how many units to remove.');
      expect(check('Damaged', 4), 'Only 3 in stock.');
      expect(check('Miscount', null), 'Enter the stock you counted.');
      expect(check('Miscount', 3), 'The count matches the stock already.');
      expect(check('Damaged', 1, 'A1'), 'This product does not track stock.');
      expect(check('Theft', 3), isNull);
      expect(
        () => StockControl.adjust(productAt('J1'), reason: 'Damaged', qty: 9),
        throwsArgumentError,
      );
      expect(productAt('J1')['stock'], 3, reason: 'nothing changed');
    });
  });

  group('reorder list', () {
    test('out of stock first, then low; untracked never listed', () {
      final List<ReorderLine> list = StockControl.reorderList();
      expect(list.map((l) => l.name), ['Milk', 'Jam']);
      expect(list.first.isOut, isTrue);
      // Default target: twice the low-stock limit.
      expect(list.first.suggested, StockAlerts.lowStockLimit * 2);
      expect(list.last.suggested, StockAlerts.lowStockLimit * 2 - 3);
    });

    test('suggests enough for the last 30 days of sales', () {
      final DateTime now = DateTime(2026, 12, 1);
      History.historyNotifier.value = [
        {
          'completedAt': now
              .subtract(const Duration(days: 3))
              .toIso8601String(),
          'items': [
            {'name': 'Jam', 'barcode': 'J1', 'quantity': 25},
          ],
        },
        {
          // Voided and too old: ignored.
          'completedAt': now
              .subtract(const Duration(days: 2))
              .toIso8601String(),
          'isVoided': true,
          'items': [
            {'name': 'Jam', 'barcode': 'J1', 'quantity': 50},
          ],
        },
        {
          'completedAt': now
              .subtract(const Duration(days: 40))
              .toIso8601String(),
          'items': [
            {'name': 'Jam', 'barcode': 'J1', 'quantity': 50},
          ],
        },
      ];
      final ReorderLine jam = StockControl.reorderList(now: now).last;
      expect(jam.soldLast30Days, 25);
      expect(jam.suggested, 22);
    });

    test('checkout never takes unit stock from weighed items', () {
      StockHelper.apply([
        StockMove({'name': 'Apples', 'barcode': 'A1'}, -1),
      ]);
      expect(productAt('A1').containsKey('stock'), isFalse);
      expect(
        StockHelper.shortages([
          StockMove({'name': 'Apples', 'barcode': 'A1'}, -5),
        ]),
        isEmpty,
      );
    });
  });

  group('stock screen', () {
    Future<void> pump(WidgetTester tester, Widget screen) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light(), home: screen),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('receive from the reorder list', (tester) async {
      await pump(tester, const StockScreen());
      expect(find.text('Reorder (2)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('receive-M1')));
      await tester.pumpAndSettle();
      // The suggestion is filled in.
      expect(find.widgetWithText(TextField, '10'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('receive-supplier')),
        'Dairy Co',
      );
      await tester.enterText(find.byKey(const Key('receive-cost')), '0.80');
      await tester.tap(find.byKey(const Key('receive-confirm')));
      await tester.pumpAndSettle();
      expect(productAt('M1')['stock'], 10);
      expect(productAt('M1')['ogPrice'], 0.8);
      expect(find.text('Reorder (1)'), findsOneWidget);
    });

    testWidgets('adjust with a reason, errors in the dialog, history', (
      tester,
    ) async {
      await pump(tester, const StockScreen(reorderFirst: false));
      await tester.tap(find.byKey(const Key('adjust-J1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('adjust-qty')), '9');
      await tester.tap(find.byKey(const Key('adjust-confirm')));
      await tester.pump();
      expect(find.text('Only 3 in stock.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('stock-reason-Theft')));
      await tester.enterText(find.byKey(const Key('adjust-qty')), '1');
      await tester.enterText(find.byKey(const Key('adjust-note')), 'shelf');
      await tester.tap(find.byKey(const Key('adjust-confirm')));
      await tester.pumpAndSettle();
      expect(productAt('J1')['stock'], 2);

      await tester.tap(find.byKey(const Key('stock-row-J1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('stock-history')), findsOneWidget);
      expect(find.text('Theft -1: shelf'), findsOneWidget);
    });
  });

  group('reports', () {
    // Monday 30 Nov 2026.
    final DateTime mon = DateTime(2026, 11, 30);
    Map<String, dynamic> line(
      String name,
      String code,
      int qty,
      double paid,
      double tax,
      double cost,
    ) => {
      'name': name,
      'barcode': code,
      'quantity': qty,
      'price': paid,
      'ogPrice': cost,
      ProductPricingHelper.paidUnitPriceKey: paid,
      ProductPricingHelper.paidUnitTaxKey: tax,
    };

    List<Map<String, dynamic>> sales() => [
      // VAT included: £12 paid incl £2 VAT per Tea.
      {
        'completedAt': DateTime(2026, 11, 30, 10, 15).toIso8601String(),
        'grandTotal': 36.0,
        'tax': 6.0,
        'taxIncluded': true,
        'items': [line('Tea', 'T1', 3, 12, 2, 5)],
      },
      // VAT added: Jam £10 + £2 = £12 paid.
      {
        'completedAt': DateTime(2026, 12, 1, 10, 40).toIso8601String(),
        'grandTotal': 24.0,
        'tax': 4.0,
        'taxIncluded': false,
        'items': [line('Jam', 'J1', 2, 12, 2, 4)],
      },
      // Saturday afternoon: one more Tea.
      {
        'completedAt': DateTime(2026, 12, 5, 15).toIso8601String(),
        'grandTotal': 12.0,
        'tax': 2.0,
        'items': [line('Tea', 'T1', 1, 12, 2, 5)],
      },
      // Voided and fully refunded: left out.
      {
        'completedAt': DateTime(2026, 12, 5, 16).toIso8601String(),
        'grandTotal': 120.0,
        'tax': 20.0,
        'isVoided': true,
        'items': [line('Jam', 'J1', 10, 12, 2, 4)],
      },
      {
        'completedAt': DateTime(2026, 12, 5, 17).toIso8601String(),
        'grandTotal': 120.0,
        'tax': 20.0,
        'isRefunded': true,
        'items': [line('Tea', 'T1', 10, 12, 2, 5)],
      },
      // Older than the period: only counts for "last sold".
      {
        'completedAt': DateTime(2026, 10, 1).toIso8601String(),
        'grandTotal': 12.0,
        'tax': 2.0,
        'items': [line('Milk', 'M1', 1, 12, 2, 1)],
      },
    ];

    SalesReport report() => SalesReport.build(
      sales: sales(),
      from: mon,
      to: DateTime(2026, 12, 6, 23, 59),
    );

    test('totals ex tax and profit, refunds and voids left out', () {
      final SalesReport r = report();
      expect(r.saleCount, 3);
      expect(r.revenue, 72);
      expect(r.tax, 12);
      expect(r.revenueExTax, 60);
      expect(r.cost, 4 * 5 + 2 * 4);
      expect(r.profit, 60 - 28);
      expect(r.averageSale, 24);
    });

    test('best sellers by quantity and by revenue; profit per product', () {
      final SalesReport r = report();
      expect(r.bestByQty().map((s) => '${s.name} ${s.qty}'), [
        'Tea 4',
        'Jam 2',
      ]);
      expect(r.bestByRevenue().first.revenue, 48);
      final ProductStats tea = r.profitByProduct().first;
      expect(tea.name, 'Tea');
      expect(tea.revenueExTax, 40);
      expect(tea.profit, 20);
      expect(tea.marginPercent, closeTo(50, 1e-9));
      final ProductStats jam = r.products.firstWhere((s) => s.name == 'Jam');
      expect(jam.revenueExTax, 20, reason: 'VAT added on top is taken out');
      expect(jam.profit, 12);
    });

    test('sales by hour and weekday', () {
      final SalesReport r = report();
      expect(r.salesByHour[10], 2);
      expect(r.revenueByHour[10], 60);
      expect(r.salesByHour[15], 1);
      expect(r.peakHour, 10);
      expect(r.salesByWeekday[0], 1, reason: 'Monday');
      expect(r.salesByWeekday[1], 1, reason: 'Tuesday');
      expect(r.salesByWeekday[5], 1, reason: 'Saturday');
      expect(r.peakWeekday, 0);
    });

    test('slow movers: little or nothing sold, with stock and last sale', () {
      final List<SlowMover> slow = report().slowMovers(Products.products);
      expect(slow.map((m) => m.name), containsAll(['Milk', 'Apples']));
      expect(slow.map((m) => m.name), isNot(contains('Tea')));
      final SlowMover milk = slow.firstWhere((m) => m.name == 'Milk');
      expect(milk.qty, 0);
      expect(milk.lastSoldAt, DateTime(2026, 10, 1));
      expect(slow.firstWhere((m) => m.name == 'Apples').stock, isNull);
    });

    testWidgets('Reports screen shows each report', (tester) async {
      History.historyNotifier.value = sales();
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: ReportsScreen(now: DateTime(2026, 12, 6, 12)),
        ),
      );
      await tester.pumpAndSettle();
      for (final String k in [
        'report-sales',
        'report-revenue',
        'report-profit-total',
        'report-best',
        'report-profit',
        'report-hours',
        'report-weekdays',
        'report-slow',
      ]) {
        expect(find.byKey(Key(k)), findsOneWidget, reason: k);
      }
      expect(find.text('£72.00'), findsOneWidget);
      expect(find.text('4 sold'), findsOneWidget);
      await tester.tap(find.byKey(const Key('best-by-revenue')));
      await tester.pumpAndSettle();
      expect(find.text('£48.00'), findsWidgets);
      await tester.tap(find.byKey(const Key('report-period-today')));
      await tester.pumpAndSettle();
      expect(find.text('No sales in this period.'), findsWidgets);
    });
  });
}
