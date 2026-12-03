import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cart/quick_keys.dart';
import 'package:shopkeeper/cart/weighed_items.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/payments/refund_tenders.dart';
import 'package:shopkeeper/payments/split_payment.dart';
import 'package:shopkeeper/payments/vouchers.dart';
import 'package:shopkeeper/screens/history_screen.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/barcode_actions.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Split payments, gift vouchers / store credit, digital receipts, weighed
/// items, quick keys, scan messages, and the refund dialog on a small phone.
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

  Map<String, dynamic> apples() => {
    ...product('Apples', 'AP1', 3.2),
    'ogPrice': 1.0,
    'unit': 'kg',
    'trackStock': false,
  }..remove('stock');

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
      ..addAll([product('Shoes', 'SH1', 50), apples()]);
    Discounts.discounts.clear();
    Members.members.clear();
    History.historyNotifier.value = [];
    Cart.cart.clear();
    Cart.defaultDiscountApplied = false;
    Vouchers.onChanged = null;
    Vouchers.all.value = const [];
    Vouchers.debugRandom = Random(7);
  });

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

    test('write / of / label; one plain tender keeps no list', () {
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
      expect(SalePayments.usedVoucher(sale), isFalse);
    });

    test('shares add up exactly, in proportion', () {
      final Map<String, dynamic> sale = {'grandTotal': 30.0};
      SalePayments.write(sale, const [
        TenderPart('Cash', 10),
        TenderPart(Vouchers.giftMethod, 20, voucherCode: 'GV-AAAA-BBBB'),
      ]);
      final List<TenderPart> s = SalePayments.share(sale, 10);
      expect(s.map((p) => p.amount), [3.33, 6.67]);
      expect(s.last.voucherCode, 'GV-AAAA-BBBB');
    });
  });

  group('vouchers', () {
    test('issue, find (any spacing / case), redeem, give back', () {
      final DateTime t = DateTime(2026, 12, 1);
      final Voucher v = Vouchers.issue(
        kind: VoucherKind.gift,
        amount: 25,
        now: t,
      );
      expect(v.code, matches(RegExp(r'^GV-[A-Z2-9]{4}-[A-Z2-9]{4}$')));
      expect(v.expiresAt, t.add(Vouchers.giftValidity));
      final String loose = v.code.toLowerCase().replaceAll('-', ' ');
      expect(Vouchers.find(loose)?.code, v.code);
      expect(Vouchers.outstanding(t), 25);
      expect(Vouchers.usableFor(v.code, 40, now: t), 25);
      expect(Vouchers.usableFor(v.code, 10, now: t), 10);

      Vouchers.redeem(v.code, 10, now: t);
      expect(Vouchers.find(v.code)!.balance, 15);
      expect(() => Vouchers.redeem(v.code, 16, now: t), throwsStateError);
      Vouchers.giveBack(v.code, 5, now: t);
      expect(Vouchers.find(v.code)!.balance, 20);
      expect(Vouchers.find(v.code)!.moves.map((m) => m.type), [
        'issue',
        'redeem',
        'refund',
      ]);
    });

    test('problems: unknown, expired, empty; bad amounts refused', () {
      final DateTime t = DateTime(2026, 1, 1);
      final Voucher v = Vouchers.issue(
        kind: VoucherKind.gift,
        amount: 5,
        now: t,
      );
      expect(
        Vouchers.problemWith('GV-NOPE-NOPE'),
        'No voucher or store credit with that code.',
      );
      expect(
        Vouchers.problemWith(v.code, now: t.add(const Duration(days: 400))),
        '${v.code} expired.',
      );
      Vouchers.redeem(v.code, 5, now: t);
      expect(
        Vouchers.problemWith(v.code, now: t),
        '${v.code} has no balance left.',
      );
      expect(
        () => Vouchers.issue(kind: VoucherKind.gift, amount: 0),
        throwsArgumentError,
      );
      expect(
        () => Vouchers.issue(kind: VoucherKind.gift, amount: 20000),
        throwsArgumentError,
      );
      final Voucher credit = Vouchers.issue(
        kind: VoucherKind.credit,
        amount: 8,
        memberId: 'm1',
      );
      expect(credit.code, startsWith('SC-'));
      expect(credit.expiresAt, isNull);
      expect(Vouchers.creditFor('m1').single.code, credit.code);
    });

    test('saved and loaded as JSON', () {
      Vouchers.issue(kind: VoucherKind.credit, amount: 8, memberId: 'm1');
      final List<Map<String, dynamic>> json = Vouchers.toJsonList();
      Vouchers.all.value = const [];
      Vouchers.load(json);
      expect(Vouchers.all.value.single.balance, 8);
      expect(Vouchers.all.value.single.memberId, 'm1');
    });

    test('refunds: to store credit, or back onto the voucher used', () {
      final Voucher gift = Vouchers.issue(kind: VoucherKind.gift, amount: 20);
      Vouchers.redeem(gift.code, 20);
      final Map<String, dynamic> sale = {
        'grandTotal': 30.0,
        'memberId': 'm1',
        'memberName': 'Sam',
      };
      SalePayments.write(sale, [
        const TenderPart('Cash', 10),
        TenderPart(Vouchers.giftMethod, 20, voucherCode: gift.code),
      ]);

      final Map<String, dynamic> entry = {};
      expect(RefundTenders.settle(sale, entry, 15), isNull);
      expect(Vouchers.find(gift.code)!.balance, 10);
      expect(entry, isEmpty);

      final Voucher? credit = RefundTenders.settle(
        sale,
        entry,
        15,
        toStoreCredit: true,
      );
      expect(credit!.balance, 15);
      expect(credit.memberId, 'm1');
      expect(entry[SalePayments.refundMethodKey], Vouchers.creditMethod);
      expect(entry[RefundTenders.creditCodeKey], credit.code);
    });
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

  group('weighed items', () {
    test('price per kg × weight, cost too; weighing again adds on', () {
      final Map<String, dynamic> line = WeighedItems.addToCart(apples(), 0.5);
      expect(line['price'], 1.6);
      expect(line['ogPrice'], 0.5);
      expect(line['quantity'], 1);
      expect(WeighedItems.describe(line), '0.500 kg @ £3.20/kg');
      WeighedItems.addToCart(apples(), 0.25);
      expect(Cart.cart, hasLength(1));
      expect((Cart.cart.single as Map)['weightKg'], 0.75);
      expect((Cart.cart.single as Map)['price'], 2.4);
    });

    test('weight checks', () {
      expect(WeighedItems.problemWith(null), 'Enter the weight in kg.');
      expect(WeighedItems.problemWith(0), 'Enter the weight in kg.');
      expect(WeighedItems.problemWith(0.0001), 'The weight is too small.');
      expect(WeighedItems.problemWith(1001), 'The most is 1000 kg.');
      expect(WeighedItems.problemWith(1.2345), isNull);
      expect(WeighedItems.roundKg(1.2345), 1.235);
    });

    test('setWeighed turns unit stock off and back on', () {
      final Map<String, dynamic> p = product('Pears', 'P1', 2);
      WeighedItems.setWeighed(p, true);
      expect(WeighedItems.isWeighed(p), isTrue);
      expect(p['trackStock'], isFalse);
      WeighedItems.setWeighed(p, false);
      expect(WeighedItems.isWeighed(p), isFalse);
      expect(p.containsKey('trackStock'), isFalse);
    });

    testWidgets('scanning a weighed item asks for the weight', (tester) async {
      await pumpScreen(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => BarcodeActions.addScannedCodeToCart(
              context: context,
              code: 'AP1',
            ),
            child: const Text('scan'),
          ),
        ),
      );
      await tester.tap(find.text('scan'));
      await settle(tester);
      expect(find.byKey(const Key('weight-dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('weight-confirm')));
      await tester.pump();
      expect(find.text('Enter the weight in kg.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('weight-kg')), '0.5');
      await tester.pump();
      expect(find.text('Price: £1.60'), findsOneWidget);
      await tester.tap(find.byKey(const Key('weight-confirm')));
      await settle(tester);
      expect((Cart.cart.single as Map)['weightKg'], 0.5);
    });
  });

  group('scans', () {
    test('invalid, unknown, out of stock and weighed scans say why', () {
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

      final ScanOutcome w = BarcodeActions.scanIntoCart('ap1');
      expect(w.result, ScanResult.needsWeight);
      expect(w.product?['name'], 'Apples');
      expect(Cart.cart, isEmpty);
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

  group('"Gift Voucher" as a payment method', () {
    tearDown(PaymentMethods.reset);

    test('voucher-like names are recognised and kept out of plain lists', () {
      for (final String m in [
        'Gift Voucher',
        'gift voucher',
        'Gift card',
        'Store Credit',
      ]) {
        expect(Vouchers.isVoucherLikeMethod(m), isTrue, reason: m);
      }
      for (final String m in ['Cash', 'Card', 'Contactless', 'bKash']) {
        expect(Vouchers.isVoucherLikeMethod(m), isFalse, reason: m);
      }
      expect(Vouchers.plainMethods(['Cash', 'Gift Voucher', 'Card']), [
        'Cash',
        'Card',
      ]);
      expect(Vouchers.plainMethods(['Gift Voucher']), ['Cash']);
    });

    testWidgets('picking it asks for a voucher code instead of completing '
        'the sale', (tester) async {
      PaymentMethods.load([
        PaymentMethod.named('Cash'),
        PaymentMethod.named('Card'),
        PaymentMethod.named('Gift Voucher'),
      ], DateTime(2026, 12, 3));
      final Voucher gift = Vouchers.issue(kind: VoucherKind.gift, amount: 100);
      Cart.cart.add({
        ...product('Shoes', 'SH1', 50),
        'quantity': 1,
        'isSelected': true,
      });
      await pumpScreen(tester, const HomeScreen());
      final Finder chip = find.widgetWithText(ChoiceChip, 'Gift Voucher');
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await settle(tester);

      expect(find.text('Print Receipt & Complete Sale'), findsNothing);
      final Finder enter = find.byKey(const Key('voucher-checkout'));
      expect(enter, findsOneWidget);
      await tester.ensureVisible(enter);
      await tester.tap(enter);
      await settle(tester);
      expect(find.byKey(const Key('split-dialog')), findsOneWidget);
      expect(History.historyNotifier.value, isEmpty);

      // The method list in the dialog has no plain "Gift Voucher".
      await tester.tap(find.byKey(const Key('split-method')));
      await settle(tester);
      final Iterable<String?> offered = tester
          .widgetList<DropdownMenuItem<String>>(
            find.byType(DropdownMenuItem<String>),
          )
          .map((i) => i.value);
      expect(offered, contains('Card'));
      expect(offered, isNot(contains('Gift Voucher')));
      await tester.tap(find.text('Card').last);
      await settle(tester);

      await tester.enterText(find.byKey(const Key('voucher-code')), gift.code);
      await tester.tap(find.byKey(const Key('voucher-apply')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('split-confirm')));
      await settle(tester);
      if (find.text('Done').evaluate().isNotEmpty) {
        await tester.tap(find.text('Done'));
        await settle(tester);
      }

      final TenderPart paid = SalePayments.of(onlySale()).single;
      expect(paid.method, Vouchers.giftMethod);
      expect(paid.voucherCode, gift.code);
      expect(paid.amount, 55);
      expect(Vouchers.find(gift.code)!.balance, 45);
    });
  });

  testWidgets('home: split a sale between a gift voucher and cash', (
    tester,
  ) async {
    final Voucher gift = Vouchers.issue(kind: VoucherKind.gift, amount: 30);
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

    await tester.enterText(find.byKey(const Key('voucher-code')), gift.code);
    await tester.tap(find.byKey(const Key('voucher-apply')));
    await settle(tester);
    expect(find.byKey(const Key('split-part-0')), findsOneWidget);
    // £25 still to pay: the sale can't be completed yet.
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('split-confirm')))
          .onPressed,
      isNull,
    );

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
      'Gift voucher 30.0',
      'Cash 25.0',
    ]);
    expect(parts.first.voucherCode, gift.code);
    expect(Vouchers.find(gift.code)!.balance, 0);
  });

  testWidgets('refund dialog fits a 360×640 phone with the keyboard up, and '
      'refunds to store credit', (tester) async {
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
    // Short button labels on a narrow screen.
    expect(find.text('Confirm Refund'), findsNothing);
    final Finder toCredit = find.byKey(const Key('refund-store-credit'));
    await tester.ensureVisible(toCredit);
    await tester.tap(toCredit);
    await settle(tester);
    final Finder confirm = find.widgetWithText(ElevatedButton, 'Refund');
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await settle(tester);
    expect(tester.takeException(), isNull);

    expect(onlySale()['isRefunded'], isTrue);
    final Map record = (onlySale()['receiptChain'] as List).last as Map;
    expect(record[SalePayments.refundMethodKey], Vouchers.creditMethod);
    final Voucher credit = Vouchers.find(
      record[RefundTenders.creditCodeKey] as String,
    )!;
    expect(credit.balance, 55);
  });
}
