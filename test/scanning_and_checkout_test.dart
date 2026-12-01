import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/barcode_actions.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/add_product_sheet.dart';
import 'package:shopkeeper/widgets/cart_summary_card.dart';

Map<String, dynamic> tea({dynamic stock = 5}) => {
  'type': 'product',
  'name': 'Tea',
  'barcode': 'T1',
  'ogPrice': 1.0,
  'price': 2.5,
  'stock': stock,
  'discountType': 'percentages',
  'discountValue': 0,
};

Future<void> pumpPage(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(600, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(body: child),
    ),
  );
  await tester.pumpAndSettle();
}

/// A text field by the start of its label.
Finder field(String labelStart) => find.byWidgetPredicate(
  (w) =>
      w is TextField && (w.decoration?.labelText ?? '').startsWith(labelStart),
);

void main() {
  setUp(() {
    Products.products.clear();
    Cart.cart.clear();
    Discounts.discounts.clear();
    PaymentMethods.reset();
  });

  group('Checkout payment icons', () {
    testWidgets('each method shows its own icon, not a bank for all', (
      tester,
    ) async {
      PaymentMethods.load([
        for (final String n in [
          'Cash',
          'Card',
          'Mobile Wallet',
          'Contactless',
          'Bank Transfer',
          'Store credit',
        ])
          PaymentMethod.named(n),
      ], DateTime.utc(2026));
      await pumpPage(
        tester,
        SingleChildScrollView(
          child: CartSummaryCard(
            subtotal: 10,
            discounts: 0,
            tax: 0,
            grandTotal: 10,
            onCompleteSale: (_, _) {},
          ),
        ),
      );
      IconData iconOf(String method) => tester
          .widget<Icon>(
            find.descendant(
              of: find.widgetWithText(ChoiceChip, method),
              matching: find.byType(Icon),
            ),
          )
          .icon!;
      final Map<String, IconData> icons = {
        for (final String m in PaymentMethods.methods) m: iconOf(m),
      };
      expect(icons['Cash'], Icons.payments_outlined);
      expect(icons['Card'], Icons.credit_card);
      expect(icons['Mobile Wallet'], Icons.phone_android);
      expect(icons['Contactless'], Icons.contactless_outlined);
      expect(icons['Bank Transfer'], Icons.account_balance_outlined);
      // Store credit has its own icon; unknown names get a general one.
      expect(icons['Store credit'], Icons.account_balance_wallet_outlined);
      expect(icons.values.toSet(), hasLength(icons.length));
      expect(
        icons.values.where((i) => i == Icons.account_balance_outlined),
        hasLength(1),
      );
    });

    test('the same icon mapping is used everywhere, with a fallback', () {
      expect(
        PaymentMethods.iconFor('Gift Voucher'),
        Icons.card_giftcard_outlined,
      );
      expect(PaymentMethods.iconFor('Something new'), Icons.payment_outlined);
    });
  });

  group('Add Product with an existing barcode', () {
    Future<void> openSheet(WidgetTester tester) async {
      await pumpPage(
        tester,
        Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => AddProductSheet(
                  onAddProduct: (p) => Products.products.add(p),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    bool discountLocked(WidgetTester tester) => tester
        .widget<IgnorePointer>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('discount-section')),
                matching: find.byType(IgnorePointer),
              )
              .first,
        )
        .ignoring;

    testWidgets('adds the Initial Stock entered and locks the discount', (
      tester,
    ) async {
      Products.products.add(tea(stock: 5));
      await openSheet(tester);
      expect(discountLocked(tester), isFalse);

      await tester.enterText(field('Barcode'), 'T1');
      await tester.pump();
      expect(discountLocked(tester), isTrue);
      expect(find.byKey(const ValueKey('restock-note')), findsOneWidget);

      await tester.enterText(field('Product Name'), 'Tea');
      await tester.enterText(field('Original Price'), '1');
      await tester.enterText(field('Selling Price'), '2.5');
      await tester.enterText(field('Initial Stock'), '10');
      await tester.tap(find.text('Save Product'));
      await tester.pumpAndSettle();

      expect(Products.products, hasLength(1), reason: 'no duplicate');
      expect((Products.products.single as Map)['stock'], 15);
      expect(find.textContaining('stock +10, now 15'), findsOneWidget);
    });

    testWidgets('a new barcode keeps the discount section active', (
      tester,
    ) async {
      Products.products.add(tea());
      await openSheet(tester);
      await tester.enterText(field('Barcode'), 'T1');
      await tester.pump();
      expect(discountLocked(tester), isTrue);
      await tester.enterText(field('Barcode'), 'NEW-9');
      await tester.pump();
      expect(discountLocked(tester), isFalse);
      expect(find.byKey(const ValueKey('restock-note')), findsNothing);
    });
  });

  group('Scanning into the cart', () {
    test('rules: add, +1 per scan, stop at stock, out of stock, unknown', () {
      Products.products.add(tea(stock: 2));
      expect(BarcodeActions.scanIntoCart('T1').result, ScanResult.added);
      expect(BarcodeActions.scanIntoCart('t1 ').result, ScanResult.incremented);
      expect((Cart.cart.single as Map)['quantity'], 2);

      final ScanOutcome limit = BarcodeActions.scanIntoCart('T1');
      expect(limit.result, ScanResult.stockLimit);
      expect(limit.isWarning, isTrue);
      expect((Cart.cart.single as Map)['quantity'], 2, reason: 'never over');

      expect(BarcodeActions.scanIntoCart('NOPE').result, ScanResult.notFound);
      expect(BarcodeActions.scanIntoCart('   ').result, ScanResult.empty);
    });

    test('stock of 0 (or saved as text) is out of stock', () {
      Products.products.add(tea(stock: '0'));
      final ScanOutcome out = BarcodeActions.scanIntoCart('T1');
      expect(out.result, ScanResult.outOfStock);
      expect(out.message, 'Tea is out of stock.');
      expect(Cart.cart, isEmpty);
    });

    testWidgets('an out-of-stock scan shows a clear warning', (tester) async {
      Products.products.add(tea(stock: 0));
      int updates = 0;
      await pumpPage(
        tester,
        Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => BarcodeActions.addScannedCodeToCart(
              context: context,
              code: 'T1',
              onCartUpdated: () => updates++,
            ),
            child: const Text('scan'),
          ),
        ),
      );
      await tester.tap(find.text('scan'));
      await tester.pump();
      expect(find.text('Tea is out of stock.'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      expect(find.byKey(const ValueKey('scan-outOfStock')), findsOneWidget);
      expect(updates, 0);
      expect(Cart.cart, isEmpty);
    });
  });
}
