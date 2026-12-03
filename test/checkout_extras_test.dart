import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cart/quick_keys.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/payments/split_payment.dart';
import 'package:shopkeeper/screens/history_screen.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/barcode_actions.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Split payments, receipts, quick keys, scan messages, and the refund
/// dialog on a small phone.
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

  Future<void> pumpScreen(
    WidgetTester tester,
    Widget screen, {
    Size size = const Size(800, 1600),
  }) async {
    tester.view.physicalSize = size;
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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
      name: 'Corner Shop',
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
    Members.members.clear();
    History.historyNotifier.value = [];
    Cart.cart.clear();
    Cart.defaultDiscountApplied = false;
  });

  tearDown(PaymentMethods.reset);

  group('split payments', () {
    test('validate: amounts above zero that add up to the total', () {
      expect(SalePayments.validate(const [], 10), 'Add at least one payment.');
      expect(
        SalePayments.validate(const [TenderPart('Cash', 0)], 10),
        'Every payment needs an amount above zero.',
      );
      expect(
        SalePayments.validate(const [TenderPart('Cash', 4)], 10),
        'Still to pay: 6.00',
      );
      expect(
        SalePayments.validate(const [
          TenderPart('Cash', 6),
          TenderPart('Card', 5),
        ], 10),
        'Payments are 1.00 over the total.',
      );
      expect(
        SalePayments.validate(const [
          TenderPart('Cash', 6.1),
          TenderPart('Card', 3.9),
        ], 10),
        isNull,
      );
    });

    test('write / of / label; one tender keeps no list', () {
      final Map<String, dynamic> sale = {'grandTotal': 10.0};
      SalePayments.write(sale, const [TenderPart('Card', 10)]);
      expect(sale.containsKey(SalePayments.key), isFalse);
      expect(sale['paymentMethod'], 'Card');
      expect(SalePayments.of(sale).single.amount, 10);

      SalePayments.write(sale, const [
        TenderPart('Cash', 4),
        TenderPart('Card', 6),
      ]);
      expect(sale['paymentMethod'], 'Cash + Card');
      expect(SalePayments.isSplit(sale), isTrue);
      expect(sale[SalePayments.key], [
        {'method': 'Cash', 'amount': 4.0},
        {'method': 'Card', 'amount': 6.0},
      ]);
    });

    test('shares add up exactly, in proportion', () {
      final Map<String, dynamic> sale = {'grandTotal': 30.0};
      SalePayments.write(sale, const [
        TenderPart('Cash', 10),
        TenderPart('Card', 20),
      ]);
      final List<TenderPart> s = SalePayments.share(sale, 10);
      expect(s.map((p) => p.amount), [3.33, 6.67]);
      expect(s.map((p) => p.method), ['Cash', 'Card']);
    });

    test('older sales paid with a voucher still read as plain tenders', () {
      final Map<String, dynamic> sale = {
        'grandTotal': 30.0,
        'paymentMethod': 'Cash + Gift voucher',
        SalePayments.key: [
          {'method': 'Cash', 'amount': 10.0},
          {'method': 'Gift voucher', 'amount': 20.0, 'voucherCode': 'GV-A'},
        ],
      };
      expect(SalePayments.of(sale).map((p) => '${p.method} ${p.amount}'), [
        'Cash 10.0',
        'Gift voucher 20.0',
      ]);
      expect(SalePayments.of(sale).last.toJson().keys, ['method', 'amount']);
    });
  });

  test('no gift voucher method is offered any more', () {
    expect(PaymentMethods.presets, isNot(contains('Gift Voucher')));
  });

  testWidgets('receipts are printed or viewed only: no send buttons', (
    tester,
  ) async {
    Cart.cart.add({
      ...product('Shoes', 'SH1', 50),
      'quantity': 1,
      'isSelected': true,
    });
    await pumpScreen(tester, const HomeScreen());
    final Finder pay = find.text('Print Receipt & Complete Sale');
    await tester.ensureVisible(pay);
    await tester.tap(pay);
    await settle(tester);
    expect(find.text('Done'), findsOneWidget);
    expect(find.byKey(const Key('send-receipt-button')), findsNothing);
    expect(find.text('Send'), findsNothing);
    await tester.tap(find.text('Done'));
    await settle(tester);

    await pumpScreen(tester, const HistoryScreen());
    await tester.tap(find.text(onlySale()['receiptNumber'] as String).first);
    await settle(tester);
    expect(find.text('Reprint Receipt'), findsOneWidget);
    expect(find.byKey(const Key('history-send-receipt')), findsNothing);
    expect(find.text('Send'), findsNothing);
  });

  group('scans', () {
    test('invalid, unknown and out of stock scans say why', () {
      expect(BarcodeActions.isValidCode('ABC-123'), isTrue);
      expect(BarcodeActions.isValidCode('has space'), isFalse);
      expect(BarcodeActions.isValidCode('x' * 65), isFalse);

      final ScanOutcome bad = BarcodeActions.scanIntoCart('£££');
      expect(bad.result, ScanResult.invalid);
      expect(bad.message, contains('not a valid barcode'));
      expect(bad.isWarning, isTrue);

      final ScanOutcome unknown = BarcodeActions.scanIntoCart('999');
      expect(unknown.result, ScanResult.notFound);
      expect(unknown.message, 'Product not found for barcode 999.');

      Products.products.add({...product('Hats', 'H1', 9), 'stock': 0});
      final ScanOutcome out = BarcodeActions.scanIntoCart('H1');
      expect(out.result, ScanResult.outOfStock);
      expect(out.message, 'Hats is out of stock.');
      expect(Cart.cart, isEmpty);
    });

    test('a product once marked "sold by weight" scans as one unit', () {
      Products.products.add({
        ...product('Apples', 'AP1', 3.2),
        'unit': 'kg',
        'trackStock': false,
      });
      final ScanOutcome added = BarcodeActions.scanIntoCart('ap1');
      expect(added.result, ScanResult.added);
      final Map line = Cart.cart.single as Map;
      expect(line['quantity'], 1);
      expect(line['price'], 3.2);
      expect(line.containsKey('weightKg'), isFalse);
    });
  });

  group('quick keys', () {
    test('marked products only, by name, at most 12', () {
      expect(QuickKeys.products(), isEmpty);
      for (int i = 0; i < 14; i++) {
        final Map<String, dynamic> p = product('Item ${i + 10}', 'Q$i', 1);
        QuickKeys.set(p, true);
        Products.products.add(p);
      }
      final List<Map> keys = QuickKeys.products();
      expect(keys, hasLength(QuickKeys.max));
      expect(keys.first['name'], 'Item 10');
      final Map<String, dynamic> p = Products.products.last;
      QuickKeys.set(p, false);
      expect(QuickKeys.isQuickKey(p), isFalse);
    });

    testWidgets('the till shows the keys; a tap adds the product', (
      tester,
    ) async {
      QuickKeys.set(Products.products.first as Map<String, dynamic>, true);
      await pumpScreen(tester, const HomeScreen());
      final Finder key = find.byKey(const Key('quick-key-SH1'));
      expect(key, findsOneWidget);
      await tester.ensureVisible(key);
      await tester.tap(key);
      await settle(tester);
      expect((Cart.cart.single as Map)['quantity'], 1);
      await tester.tap(key);
      await settle(tester);
      expect((Cart.cart.single as Map)['quantity'], 2);
    });
  });

  testWidgets('home: split a sale between card and cash', (tester) async {
    PaymentMethods.load([
      PaymentMethod.named('Cash'),
      PaymentMethod.named('Card'),
    ], DateTime(2026, 12, 3));
    Cart.cart.add({
      ...product('Shoes', 'SH1', 50),
      'quantity': 1,
      'isSelected': true,
    });
    await pumpScreen(tester, const HomeScreen());
    final Finder split = find.byKey(const Key('split-payment'));
    await tester.ensureVisible(split);
    await tester.tap(split);
    await settle(tester);
    expect(find.byKey(const Key('voucher-code')), findsNothing);

    // £30 by card first.
    await tester.tap(find.byKey(const Key('split-method')));
    await settle(tester);
    await tester.tap(find.text('Card').last);
    await settle(tester);
    await tester.enterText(find.byKey(const Key('split-amount')), '30');
    await tester.tap(find.byKey(const Key('split-add')));
    await settle(tester);
    expect(find.byKey(const Key('split-part-0')), findsOneWidget);
    // £25 still to pay: the sale can't be completed yet.
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('split-confirm')))
          .onPressed,
      isNull,
    );

    await tester.tap(find.byKey(const Key('split-method')));
    await settle(tester);
    await tester.tap(find.text('Cash').last);
    await settle(tester);
    await tester.tap(find.byKey(const Key('split-add')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('split-confirm')));
    await settle(tester);
    if (find.text('Done').evaluate().isNotEmpty) {
      await tester.tap(find.text('Done'));
      await settle(tester);
    }

    final List<TenderPart> parts = SalePayments.of(onlySale());
    expect(parts.map((p) => '${p.method} ${p.amount}'), [
      'Card 30.0',
      'Cash 25.0',
    ]);
    expect(onlySale()['paymentMethod'], 'Card + Cash');
  });

  testWidgets('refund dialog fits a 360×640 phone with the keyboard up, and '
      'refunds the way the sale was paid', (tester) async {
    History.historyNotifier.value = [
      {
        'receiptNumber': 'TS0001',
        'completedAt': DateTime.now().toIso8601String(),
        'paymentMethod': 'Cash',
        'grandTotal': 55.0,
        'subtotal': 50.0,
        'tax': 5.0,
        'taxRate': 10.0,
        'taxIncluded': false,
        'items': [
          {...product('Shoes', 'SH1', 50), 'quantity': 1, 'isSelected': true},
        ],
      },
    ];
    await pumpScreen(tester, const HistoryScreen(), size: const Size(360, 640));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.tap(find.text('TS0001').first);
    await settle(tester);
    final Finder open = find.text('Refund/Replace');
    await tester.ensureVisible(open);
    await tester.tap(open);
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('refund-dialog')), findsOneWidget);
    // Short button labels on a narrow screen; no store credit option.
    expect(find.text('Confirm Refund'), findsNothing);
    expect(find.byKey(const Key('refund-store-credit')), findsNothing);
    final Finder confirm = find.widgetWithText(ElevatedButton, 'Refund');
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await settle(tester);
    expect(tester.takeException(), isNull);

    expect(onlySale()['isRefunded'], isTrue);
    final Map record = (onlySale()['receiptChain'] as List).last as Map;
    expect(record.containsKey(SalePayments.refundMethodKey), isFalse);
    expect(SalePayments.share(onlySale(), 55).single.method, 'Cash');
  });
}
