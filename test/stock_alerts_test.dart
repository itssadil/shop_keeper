import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/stock_alerts.dart';
import 'package:shopkeeper/widgets/stock_alerts_button.dart';

/// The app bar bell for out-of-stock and low-stock products.
void main() {
  Map<String, dynamic> product(String name, dynamic stock) => {
    'type': 'product',
    'name': name,
    'barcode': name.toLowerCase(),
    'price': 1.0,
    'stock': stock,
  };

  setUp(() => Products.products.clear());
  tearDown(() => Products.products.clear());

  group('StockAlerts', () {
    test('out of stock is 0 or less; low stock is 1 to 5 left', () {
      Products.products.addAll([
        product('Milk', 0),
        product('Eggs', -2),
        product('Bread', 3),
        product('Jam', 5),
        product('Tea', 6),
        product('Gift card', null), // doesn't track stock
      ]);
      expect(StockAlerts.outOfStock().map((p) => p['name']), ['Eggs', 'Milk']);
      expect(StockAlerts.lowStock().map((p) => p['name']), ['Bread', 'Jam']);
      expect(StockAlerts.count(), 4);
    });

    test('well stocked: nothing to report', () {
      Products.products.addAll([product('Tea', 6), product('Rice', 40)]);
      expect(StockAlerts.count(), 0);
    });
  });

  Future<int> pumpBar(WidgetTester tester) async {
    int opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          appBar: AppBar(
            actions: [StockAlertsButton(onOpenProducts: () => opened++)],
          ),
        ),
      ),
    );
    return opened;
  }

  Badge badge(WidgetTester tester) =>
      tester.widget<Badge>(find.byKey(const Key('stock-alerts-badge')));

  testWidgets('badge count, then out of stock listed before low stock', (
    tester,
  ) async {
    Products.products.addAll([
      product('Bread', 3),
      product('Milk', 0),
      product('Tea', 20),
    ]);
    int opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          appBar: AppBar(
            actions: [StockAlertsButton(onOpenProducts: () => opened++)],
          ),
        ),
      ),
    );
    expect(badge(tester).isLabelVisible, isTrue);
    expect((badge(tester).label! as Text).data, '2');
    expect(find.byIcon(Icons.notifications), findsOneWidget);

    await tester.tap(find.byKey(const Key('stock-alerts-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('stock-alerts-dialog')), findsOneWidget);
    expect(find.text('Out of stock'), findsOneWidget);
    expect(find.text('3 left'), findsOneWidget);
    expect(find.text('Tea'), findsNothing);
    // Out of stock comes first.
    expect(
      tester.getTopLeft(find.byKey(const Key('stock-alert-milk'))).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const Key('stock-alert-bread'))).dy,
      ),
    );

    await tester.tap(find.byKey(const Key('stock-alerts-open-products')));
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(find.byKey(const Key('stock-alerts-dialog')), findsNothing);
  });

  testWidgets('badge follows stock changes', (tester) async {
    Products.products.add(product('Tea', 20));
    await pumpBar(tester);
    expect(badge(tester).isLabelVisible, isFalse);
    (Products.products.single as Map)['stock'] = 0; // e.g. after a sale
    await tester.pump(const Duration(seconds: 3));
    expect(badge(tester).isLabelVisible, isTrue);
    expect((badge(tester).label! as Text).data, '1');
  });

  testWidgets('all well stocked: no badge and an empty state', (tester) async {
    Products.products.addAll([product('Tea', 20), product('Rice', 9)]);
    await pumpBar(tester);
    expect(badge(tester).isLabelVisible, isFalse);
    expect(find.byIcon(Icons.notifications_outlined), findsOneWidget);
    await tester.tap(find.byKey(const Key('stock-alerts-button')));
    await tester.pumpAndSettle();
    expect(find.text('All products are well stocked'), findsOneWidget);
    expect(find.byKey(const Key('stock-alerts-open-products')), findsNothing);
  });
}
