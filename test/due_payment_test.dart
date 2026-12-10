// Due Payment: sales the customer pays for later. Checkout asks for the
// customer, the sale is saved (stock taken) as due, Products shows what is
// owed, and Complete payment settles it and offers the receipt.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/cashbook/cashbook_math.dart';
import 'package:shopkeeper/cashbook/eod_report.dart';
import 'package:shopkeeper/payments/due_payments.dart';
import 'package:shopkeeper/payments/due_payments_ui.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/print_html.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/screens/products_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/print_receipt_widget.dart';

Map<String, dynamic> product(String name, String code, double price, int n) => {
  'type': 'product',
  'name': name,
  'barcode': code,
  'ogPrice': price / 2,
  'price': price,
  'discountType': 'amount',
  'discountValue': 0,
  'stock': n,
  'isSelected': false,
};

/// A due sale as checkout saves it.
Map<String, dynamic> dueSale({
  String id = 's1',
  String name = 'Rahim',
  String phone = '+8801712-345678',
  double total = 110,
  DateTime? at,
}) {
  final Map<String, dynamic> s = {
    'id': id,
    'receiptNumber': 'TS101226-AB-$id',
    'revision': 0,
    'completedAt': at ?? DateTime(2026, 12, 10, 10),
    'updatedAt': (at ?? DateTime(2026, 12, 10, 10)).toIso8601String(),
    'items': [
      {...product('Shoes', 'SH1', 50, 0), 'quantity': 2},
    ],
    'subtotal': 100.0,
    'discounts': 0.0,
    'tax': 10.0,
    'taxRate': 10.0,
    'grandTotal': total,
    'deviceId': 'till1',
    'paymentMethod': 'Cash',
  };
  DuePayments.stamp(s, name: name, phone: phone);
  return s;
}

Finder k(String key) => find.byKey(Key(key));

int stockOf(String code) =>
    (Products.products.firstWhere((p) => p['barcode'] == code) as Map)['stock']
        as int;

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> pumpScreen(
  WidgetTester tester,
  Widget screen, {
  Size size = const Size(800, 1400),
  bool dark = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.dark() : AppTheme.light(),
      home: Scaffold(body: screen),
    ),
  );
  await settle(tester);
}

/// Rings up 2 × Shoes (£50, 10% tax) and chooses Due Payment.
Future<void> chargeAsDue(WidgetTester tester, {Size? size}) async {
  Cart.cart
    ..clear()
    ..add({
      ...product('Shoes', 'SH1', 50, 10),
      'quantity': 2,
      'isSelected': true,
    });
  await pumpScreen(
    tester,
    const HomeScreen(),
    size: size ?? const Size(800, 1400),
  );
  final Finder chip = k('pay-method-due-payment');
  await tester.ensureVisible(chip);
  await tester.tap(chip);
  await settle(tester);
  final Finder pay = find.text('Print Receipt & Complete Sale');
  await tester.ensureVisible(pay);
  await tester.tap(pay);
  await settle(tester);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
      name: 'Tiny Toes',
      receiptPrefix: 'TS',
      taxPercent: 10,
      taxIncluded: false,
      returnDays: 30,
      setupComplete: true,
    );
    Currencies.selectByCode('GBP');
    ProductCategories.load(null);
    PaymentMethods.reset();
    Products.products
      ..clear()
      ..addAll([product('Shoes', 'SH1', 50, 10), product('Hat', 'HT1', 20, 5)]);
    Discounts.discounts.clear();
    History.historyNotifier.value = [];
    Cart.cart.clear();
    Cart.defaultDiscountApplied = false;
  });
  tearDown(PaymentMethods.reset);

  group('DuePayments', () {
    test('name is required; phone is optional but must look like one', () {
      expect(DuePayments.validateName(''), isNotNull);
      expect(DuePayments.validateName('   '), isNotNull);
      expect(DuePayments.validateName('x' * 61), isNotNull);
      expect(DuePayments.validateName('Rahim'), isNull);
      expect(DuePayments.validatePhone(''), isNull);
      expect(DuePayments.validatePhone('+8801337-757882'), isNull);
      expect(DuePayments.validatePhone('(020) 7946 0018'), isNull);
      expect(DuePayments.validatePhone('call me'), isNotNull);
      expect(DuePayments.validatePhone('123'), isNotNull);
    });

    test('stamp marks the sale due, with the customer and amount owed', () {
      final Map<String, dynamic> s = dueSale();
      expect(s['paymentMethod'], DuePayments.method);
      expect(s['amountTendered'], 0.0);
      expect(DuePayments.isOutstanding(s), isTrue);
      expect(DuePayments.customerName(s), 'Rahim');
      expect(DuePayments.customerPhone(s), '+8801712-345678');
      expect(DuePayments.amountOf(s), 110);
      expect(dueSale(phone: '').containsKey(DuePayments.phoneKey), isFalse);
    });

    test('outstanding: newest first, without paid or voided sales', () {
      final List history = [
        dueSale(id: 'a', total: 10, at: DateTime(2026, 12, 1)),
        dueSale(id: 'b', total: 20, at: DateTime(2026, 12, 5)),
        {...dueSale(id: 'c', total: 40), 'isVoided': true},
        DuePayments.settled(
          dueSale(id: 'd', total: 80),
          paidWith: 'Cash',
          at: DateTime(2026, 12, 9),
        ),
        {'id': 'e', 'paymentMethod': 'Cash', 'grandTotal': 5.0},
      ];
      expect(DuePayments.outstanding(history).map((s) => s['id']), ['b', 'a']);
      final s = DuePayments.summary(history);
      expect(s.count, 2);
      expect(s.total, 30);
    });

    test('settling saves a new paid revision (sales are append-only)', () {
      final Map<String, dynamic> due = dueSale();
      final Map<String, dynamic> paid = DuePayments.settled(
        due,
        paidWith: 'Card',
        at: DateTime(2026, 12, 11, 9),
        deviceId: 'till2',
        tillId: 't2',
        tillName: 'Till 2',
      );
      expect(DuePayments.isPaid(paid), isTrue);
      expect(DuePayments.isOutstanding(paid), isFalse);
      expect(DuePayments.paidMethod(paid), 'Card');
      expect(DuePayments.paidAt(paid), DateTime(2026, 12, 11, 9));
      expect(paid['amountTendered'], 110);
      // A higher revision: sync uploads it as a saleRevisions document and
      // other tills take it over the due copy.
      expect(SyncLogic.revisionOf(paid), 1);
      expect(SyncLogic.incomingSaleWins(due, paid), isTrue);
      expect(paid['paymentMethod'], DuePayments.method, reason: 'as sold');
      expect(DuePayments.isOutstanding(due), isTrue, reason: 'not mutated');
      // Can't be paid twice, nor "paid" with Due Payment.
      expect(
        () => DuePayments.settled(paid, paidWith: 'Cash', at: DateTime.now()),
        throwsStateError,
      );
      expect(
        () => DuePayments.settled(
          due,
          paidWith: DuePayments.method,
          at: DateTime.now(),
        ),
        throwsArgumentError,
      );
      final List? next = DuePayments.replaceIn([due, dueSale(id: 'x')], paid);
      expect(next!.first, same(paid));
      expect(next.length, 2);
    });

    test('"Due Payment" is reserved, not a store payment method', () {
      expect(
        () => PaymentMethods.add('due payment'),
        throwsA(isA<PaymentMethodException>()),
      );
      expect(PaymentMethods.methods, isNot(contains(DuePayments.method)));
    });
  });

  group('Cash book and End of Day', () {
    final DateTime day = DateTime(2026, 12, 10);
    final CashEntry open = CashEntry(
      id: 'shift1',
      type: CashEntryType.shiftOpen,
      at: day.add(const Duration(hours: 8)),
      deviceId: 'till1',
      shiftId: 'shift1',
      amount: 50,
    );

    test('the sale counts as owed; paying it later is cash in that shift', () {
      final Map<String, dynamic> due = dueSale(
        at: day.add(const Duration(hours: 10)),
      );
      final ShiftSummary atSale = summarizeShift(
        shift: Shift(open: open),
        entries: [open],
        sales: [due],
        now: day.add(const Duration(hours: 12)),
      );
      expect(atSale.netFor(DuePayments.method), 110);
      expect(atSale.expectedCash, 50, reason: 'no cash came in');

      final Map<String, dynamic> paid = DuePayments.settled(
        due,
        paidWith: 'Cash',
        at: day.add(const Duration(hours: 15)),
        deviceId: 'till1',
      );
      final ShiftSummary later = summarizeShift(
        shift: Shift(open: open),
        entries: [open],
        sales: [paid],
        now: day.add(const Duration(hours: 16)),
      );
      expect(later.expectedCash, 160);
      expect(later.netFor(DuePayments.method), 0);
      expect(later.netFor('Cash'), 110);
      expect(later.dueSettledCount, 1);

      final List<SaleMoneyEvent> events = saleMoneyEvents(paid);
      expect(events.map((e) => e.kind), [
        SaleMoneyKind.sale,
        SaleMoneyKind.dueSettled,
        SaleMoneyKind.dueSettled,
      ]);
    });

    test('a refund after payment goes back the way it was paid', () {
      final Map<String, dynamic> paid = DuePayments.settled(
        dueSale(at: day.add(const Duration(hours: 10))),
        paidWith: 'Card',
        at: day.add(const Duration(hours: 11)),
      );
      paid['receiptChain'] = [
        {
          'stage': 'REFUNDED',
          'date': day.add(const Duration(hours: 12)).toIso8601String(),
          'refundAmount': 110,
        },
      ];
      final SaleMoneyEvent refund = saleMoneyEvents(paid)
          .firstWhere((e) => e.kind == SaleMoneyKind.refund);
      expect(refund.method, 'Card');
      expect(refund.amount, -110);
    });

    test('Z report: due payments received, by method', () {
      final Map<String, dynamic> paid = DuePayments.settled(
        dueSale(at: day.subtract(const Duration(days: 2))),
        paidWith: 'Cash',
        at: day.add(const Duration(hours: 9)),
        deviceId: 'till1',
      );
      final EodSummary s = summarizeDay(
        sales: [paid],
        entries: const [],
        from: day,
        to: day.add(const Duration(days: 1)),
      );
      expect(s.dueReceived, 110);
      expect(s.cashTakings, 110);
      expect(s.byMethod[DuePayments.method], -110);
      expect(s.saleCount, 0, reason: 'sold on another day');
      final ReceiptData r = buildEodReport(
        s,
        profile: StoreProfileState.notifier.value,
      );
      expect(
        r.totals.map((t) => t.label),
        contains('Due payments received (1)'),
      );
    });
  });

  group('Receipt', () {
    test('a due sale shows the customer and the amount still due', () {
      final ReceiptData r = ReceiptData.fromSale(dueSale());
      final String all = r.plainLines.join('\n');
      expect(all, contains('Due Payment'));
      expect(all, contains('Rahim'));
      expect(all, contains('+8801712-345678'));
      expect(all, contains('AMOUNT DUE'));
      expect(all, isNot(contains('Change due')));
    });

    test('once paid: how and when, on every printer format', () {
      final Map<String, dynamic> paid = DuePayments.settled(
        dueSale(),
        paidWith: 'bKash',
        at: DateTime(2026, 12, 11, 9, 30),
      );
      final ReceiptData r = ReceiptData.fromSale(paid);
      final String all = r.plainLines.join('\n');
      expect(all, contains('Paid by'));
      expect(all, contains('bKash'));
      expect(all, contains('Amount paid'));
      expect(all, isNot(contains('AMOUNT DUE')));
      for (final PaperWidth w in PaperWidth.values) {
        final String esc = String.fromCharCodes(buildEscPosReceipt(r, w));
        expect(esc, contains('Paid by'));
        expect(esc, contains('Rahim'));
        expect(PrintHtml.receipt(r, w), contains('Paid by'));
      }
    });
  });

  group('Sell screen', () {
    testWidgets('Due Payment is offered after the store methods', (
      tester,
    ) async {
      Cart.cart.add({
        ...product('Shoes', 'SH1', 50, 10),
        'quantity': 1,
        'isSelected': true,
      });
      await pumpScreen(tester, const HomeScreen());
      expect(k('pay-method-cash'), findsOneWidget);
      expect(k('pay-method-due-payment'), findsOneWidget);
      expect(k('due-payment-hint'), findsNothing);
      await tester.ensureVisible(k('pay-method-due-payment'));
      await tester.tap(k('pay-method-due-payment'));
      await settle(tester);
      expect(k('due-payment-hint'), findsOneWidget);
    });

    testWidgets('name is required; cancel keeps the cart and records nothing', (
      tester,
    ) async {
      await chargeAsDue(tester);
      expect(k('due-customer-dialog'), findsOneWidget);
      await tester.tap(k('due-customer-save'));
      await settle(tester);
      expect(find.text('Enter the customer\'s name.'), findsOneWidget);
      expect(History.historyNotifier.value, isEmpty);

      await tester.enterText(k('due-customer-name'), 'Rahim');
      await tester.enterText(k('due-customer-phone'), 'abc');
      await tester.tap(k('due-customer-save'));
      await settle(tester);
      expect(find.textContaining('phone number'), findsOneWidget);

      await tester.tap(k('due-customer-cancel'));
      await settle(tester);
      expect(History.historyNotifier.value, isEmpty);
      expect(stockOf('SH1'), 10);
      expect(Cart.cart, isNotEmpty);
    });

    testWidgets('saves a due sale, takes stock and shows the receipt', (
      tester,
    ) async {
      await chargeAsDue(tester);
      await tester.enterText(k('due-customer-name'), '  Rahim Uddin ');
      await tester.enterText(k('due-customer-phone'), '+8801337-757882');
      await tester.tap(k('due-customer-save'));
      await settle(tester);

      final Map sale = History.historyNotifier.value.single as Map;
      expect(sale['paymentMethod'], DuePayments.method);
      expect(DuePayments.isOutstanding(sale), isTrue);
      expect(DuePayments.customerName(sale), 'Rahim Uddin');
      expect(DuePayments.customerPhone(sale), '+8801337-757882');
      expect(DuePayments.amountOf(sale), closeTo(110, 0.001));
      expect(sale['amountTendered'], 0.0);
      // A normal sale record: synced like any other (first revision).
      expect(sale['revision'], 0);
      expect(stockOf('SH1'), 8);
      expect(Cart.cart, isEmpty);
      expect(find.byType(PrintReceiptWidget), findsOneWidget);
      expect(find.textContaining('AMOUNT DUE'), findsWidgets);
      await tester.tap(find.text('Done'));
      await settle(tester);
    });

    testWidgets('phone may be left empty', (tester) async {
      await chargeAsDue(tester);
      await tester.enterText(k('due-customer-name'), 'Karim');
      await tester.tap(k('due-customer-save'));
      await settle(tester);
      final Map sale = History.historyNotifier.value.single as Map;
      expect(DuePayments.customerName(sale), 'Karim');
      expect(DuePayments.customerPhone(sale), '');
    });

    for (final double width in [320.0, 360.0]) {
      testWidgets('${width.toInt()} px: the customer popup fits', (
        tester,
      ) async {
        await chargeAsDue(tester, size: Size(width, 800));
        expect(tester.takeException(), isNull);
        expect(k('due-customer-dialog'), findsOneWidget);
        expect(
          tester.getRect(k('due-customer-save')).right,
          lessThanOrEqualTo(width),
        );
      });
    }
  });

  group('Products screen', () {
    testWidgets('Due Payment replaces Stock Control, with total and count', (
      tester,
    ) async {
      History.historyNotifier.value = [
        dueSale(id: 'a', total: 10),
        dueSale(id: 'b', total: 25.5),
        {'id': 'c', 'paymentMethod': 'Cash', 'grandTotal': 99.0},
      ];
      await pumpScreen(tester, const ProductsScreen(), size: Size(800, 1400));
      expect(find.text('Stock Control'), findsNothing);
      expect(
        find.descendant(
          of: k('products-action-4'),
          matching: find.text('Due Payment'),
        ),
        findsOneWidget,
      );
      expect(tester.widget<Text>(k('due-payment-total')).data, '£35.50');
      expect(
        find.descendant(of: k('due-payment-count'), matching: find.text('2')),
        findsOneWidget,
      );
      // Same size as the tiles beside it.
      expect(
        tester.getSize(k('products-action-4')),
        tester.getSize(k('products-action-5')),
      );
    });

    testWidgets('lists due sales and completes a payment, then the receipt', (
      tester,
    ) async {
      History.historyNotifier.value = [
        dueSale(id: 'a', name: 'Rahim', total: 110),
        dueSale(id: 'b', name: 'Karim', phone: '', total: 20),
      ];
      await pumpScreen(tester, const ProductsScreen());
      await tester.tap(k('due-payment-card'));
      await tester.pumpAndSettle();

      expect(find.byType(DuePaymentsScreen), findsOneWidget);
      expect(k('due-sale-a'), findsOneWidget);
      expect(k('due-sale-b'), findsOneWidget);
      expect(find.text('+8801712-345678'), findsOneWidget);
      expect(k('due-phone-b'), findsNothing);
      expect(find.text('2× Shoes'), findsNWidgets(2));
      expect(find.textContaining('Receipt TS101226-AB-a'), findsOneWidget);

      await tester.tap(k('due-complete-a'));
      await tester.pumpAndSettle();
      expect(k('due-settle-dialog'), findsOneWidget);
      expect(
        tester.widget<Text>(k('due-settle-amount')).data,
        'Amount due: £110.00',
      );
      await tester.tap(k('due-settle-method-Card'));
      await tester.pump();
      await tester.tap(k('due-settle-confirm'));
      await tester.pumpAndSettle();

      // Paid: a new revision, off the due list, receipt offered.
      final Map a = History.historyNotifier.value.firstWhere(
        (s) => s['id'] == 'a',
      );
      expect(DuePayments.isPaid(a), isTrue);
      expect(DuePayments.paidMethod(a), 'Card');
      expect(a['revision'], 1);
      expect(k('due-paid-receipt'), findsOneWidget);
      expect(find.text('Print Receipt'), findsOneWidget);
      expect(find.textContaining('Paid by'), findsWidgets);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(k('due-sale-a'), findsNothing);
      expect(k('due-sale-b'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(k('due-payment-total')).data, '£20.00');
    });

    testWidgets('cancelling Complete payment changes nothing', (tester) async {
      History.historyNotifier.value = [dueSale(id: 'a')];
      await pumpScreen(tester, const DuePaymentsScreen());
      await tester.tap(k('due-complete-a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        DuePayments.isOutstanding(History.historyNotifier.value.single as Map),
        isTrue,
      );
    });

    testWidgets('no due sales: £0.00 and an empty list', (tester) async {
      await pumpScreen(tester, const ProductsScreen());
      expect(tester.widget<Text>(k('due-payment-total')).data, '£0.00');
      await tester.tap(k('due-payment-card'));
      await tester.pumpAndSettle();
      expect(k('due-empty'), findsOneWidget);
    });

    for (final (String name, double width, bool dark) in [
      ('320 px', 320, false),
      ('360 px', 360, false),
      ('320 px dark', 320, true),
      ('360 px dark', 360, true),
      ('desktop', 1280, false),
    ]) {
      testWidgets('$name: tile, list and dialogs fit', (tester) async {
        History.historyNotifier.value = [
          dueSale(
            id: 'a',
            name: 'Mohammad Abdur Rahman Chowdhury Siddiqui',
            total: 987654.32,
          ),
        ];
        await pumpScreen(
          tester,
          const ProductsScreen(),
          size: Size(width, 1400),
          dark: dark,
        );
        expect(tester.takeException(), isNull);
        final Rect tile = tester.getRect(k('due-payment-card'));
        expect(tile.right, lessThanOrEqualTo(width));
        expect(
          tester.getRect(k('due-payment-total')).right,
          lessThanOrEqualTo(tile.right),
        );

        await tester.tap(k('due-payment-card'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(k('due-complete-a')).right,
          lessThanOrEqualTo(width),
        );
        await tester.tap(k('due-complete-a'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(k('due-settle-confirm')).right,
          lessThanOrEqualTo(width),
        );
      });
    }
  });
}
