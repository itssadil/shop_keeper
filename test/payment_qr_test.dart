// A payment method's QR code: saved and synced with the method, set in
// Profile, and reported to the customer display when chosen at checkout.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/customer_display/customer_display_service.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/payments/payment_methods_bar.dart';
import 'package:shopkeeper/payments/payment_qr.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/cart_summary_card.dart';

void main() {
  setUp(() {
    PaymentMethods.load([
      PaymentMethod.named('Cash'),
      PaymentMethod.named('Card'),
      PaymentMethod.named('bKash'),
    ], DateTime.utc(2026));
  });
  tearDown(PaymentMethods.reset);

  PaymentMethod method(String name) => PaymentMethods.byName(name)!;

  group('Saving', () {
    test('kept with the method, through save and sync', () {
      PaymentMethods.setQr('bkash', '  https://pay.example/shop-1 ');
      expect(method('bKash').qr, 'https://pay.example/shop-1');
      expect(method('bKash').hasQr, isTrue);
      final (List<PaymentMethod>, DateTime)? back = PaymentMethods.decode(
        PaymentMethods.encode(),
      );
      expect(
        back!.$1.firstWhere((m) => m.id == 'bkash').qr,
        'https://pay.example/shop-1',
      );
      // Methods without one save as before.
      expect(method('Card').toJson().containsKey('qr'), isFalse);
    });

    test('an empty value removes it', () {
      PaymentMethods.setQr('bkash', 'x');
      PaymentMethods.setQr('bkash', '');
      expect(method('bKash').hasQr, isFalse);
    });

    test('not for Cash; not too long', () {
      expect(PaymentMethods.canHaveQr('Cash'), isFalse);
      expect(PaymentMethods.canHaveQr('Due Payment'), isFalse);
      expect(PaymentMethods.canHaveQr('bKash'), isTrue);
      expect(
        () => PaymentMethods.setQr('cash', 'x'),
        throwsA(isA<PaymentMethodException>()),
      );
      expect(
        () => PaymentMethods.setQr(
          'bkash',
          'x' * (PaymentMethod.maxQrLength + 1),
        ),
        throwsA(isA<PaymentMethodException>()),
      );
      expect(method('bKash').hasQr, isFalse);
    });

    test('renaming or turning a method off keeps its QR code', () {
      PaymentMethods.setQr('bkash', 'bkash:0171');
      PaymentMethods.rename('bkash', 'bKash Merchant');
      PaymentMethods.setEnabled('bkash', false);
      expect(method('bKash Merchant').qr, 'bkash:0171');
    });
  });

  group('Profile', () {
    Future<void> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: PaymentMethodsBar()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a method\'s menu adds, shows and removes its QR code', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('method-cash')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('method-qr')), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('method-bkash')));
      await tester.pumpAndSettle();
      expect(find.text('Add payment QR code'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('method-qr')));
      await tester.pumpAndSettle();

      // Nothing typed: asks for it.
      await tester.tap(find.byKey(const ValueKey('payment-qr-save')));
      await tester.pump();
      expect(find.text('Paste the QR code\'s text or link.'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('payment-qr-text')),
        'bkash:01700000000',
      );
      await tester.pump();
      expect(find.byType(PaymentQrCode), findsOneWidget); // preview
      await tester.tap(find.byKey(const ValueKey('payment-qr-save')));
      await tester.pumpAndSettle();
      expect(method('bKash').qr, 'bkash:01700000000');

      await tester.tap(find.byKey(const ValueKey('method-bkash')));
      await tester.pumpAndSettle();
      expect(find.text('Change payment QR code'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('method-qr')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('payment-qr-remove')));
      await tester.pumpAndSettle();
      expect(method('bKash').hasQr, isFalse);
    });
  });

  testWidgets('checkout reports the chosen method to the customer display', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Cart.cart
      ..clear()
      ..add({'name': 'Tea', 'price': 5.0, 'quantity': 1, 'isSelected': true});
    addTearDown(Cart.cart.clear);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: CartSummaryCard(
              subtotal: 5,
              discounts: 0,
              tax: 0,
              grandTotal: 5,
              onCompleteSale: (_, _) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final CustomerDisplay hub = CustomerDisplay.instance;
    expect(hub.payMethod, 'Cash');
    await tester.tap(find.text('bKash'));
    await tester.pump();
    expect(hub.payMethod, 'bKash');
    // The checkout panel closes (the sale is done): nothing chosen.
    await tester.pumpWidget(const SizedBox());
    expect(hub.payMethod, isEmpty);
  });
}
