// Unknown items: lines added by hand on the Sell screen for things that
// aren't in the catalogue, optionally dated earlier (a sale made while the
// app was off or not working, or from home).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cart/unknown_items.dart';
import 'package:shopkeeper/cart/unknown_items_ui.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/cashbook/cashbook_math.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/stock_helper.dart';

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

Finder k(String key) => find.byKey(Key(key));

String fieldText(WidgetTester tester, String key) => tester
    .widget<EditableText>(
      find.descendant(of: k(key), matching: find.byType(EditableText)),
    )
    .controller
    .text;

int stockOf(String code) =>
    (Products.products.firstWhere((p) => p['barcode'] == code) as Map)['stock']
        as int;

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> pumpSell(
  WidgetTester tester, {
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
      home: const Scaffold(body: HomeScreen()),
    ),
  );
  await settle(tester);
}

/// The dialog alone, with a fixed "now".
Future<Map<String, dynamic>?> Function() openDialog(
  WidgetTester tester,
  DateTime now, {
  Map? existing,
}) {
  Map<String, dynamic>? result;
  bool done = false;
  return () async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showUnknownItemDialog(
                  context,
                  existing: existing,
                  cart: const [],
                  now: () => now,
                );
                done = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return done ? result : null;
  };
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
      setupComplete: true,
    );
    Currencies.selectByCode('GBP');
    PaymentMethods.reset();
    Products.products
      ..clear()
      ..addAll([product('Shoes', 'SH1', 50, 10)]);
    Discounts.discounts.clear();
    History.historyNotifier.value = [];
    Cart.cart.clear();
    Cart.defaultDiscountApplied = false;
  });

  group('UnknownItems', () {
    test('names count up: Item 1, Item 2…', () {
      expect(UnknownItems.nextName(const []), 'Item 1');
      final List cart = [
        UnknownItems.build(
          name: 'Item 1',
          quantity: 1,
          price: 2,
          soldAt: DateTime(2026),
        ),
      ];
      expect(UnknownItems.nextName(cart), 'Item 2');
    });

    test('validation: quantity above 0, price required, discount lower', () {
      expect(UnknownItems.validateName(' '), isNotNull);
      expect(UnknownItems.validateQuantity('0'), isNotNull);
      expect(UnknownItems.validateQuantity(''), isNotNull);
      expect(UnknownItems.validateQuantity('3'), isNull);
      expect(UnknownItems.validatePrice(''), 'Enter the price.');
      expect(UnknownItems.validatePrice('0'), isNotNull);
      expect(UnknownItems.validatePrice('2.50'), isNull);
      expect(UnknownItems.validateDiscountPrice('', '5'), isNull);
      expect(UnknownItems.validateDiscountPrice('4', '5'), isNull);
      expect(UnknownItems.validateDiscountPrice('5', '5'), isNotNull);
      expect(UnknownItems.validateDiscountPrice('6', '5'), isNotNull);
      expect(UnknownItems.validateDiscountPrice('-1', '5'), isNotNull);
    });

    test('the discount price is per unit and the cart totals match it', () {
      expect(
        UnknownItems.lineTotal(price: 3, quantity: 4, discountPrice: 2),
        8,
      );
      expect(UnknownItems.lineTotal(price: 3, quantity: 4), 12);
      final Map<String, dynamic> line = UnknownItems.build(
        name: 'Socks',
        quantity: 4,
        price: 3,
        discountPrice: 2,
        soldAt: DateTime(2026),
      );
      final totals = ProductPricingHelper.computeTotals(
        [line],
        (_) => true,
        taxRate: 0,
        taxIncluded: false,
      );
      expect(totals['subtotal'], closeTo(12, 1e-9));
      expect(totals['discounts'], closeTo(4, 1e-9));
      expect(totals['grandTotal'], closeTo(8, 1e-9));
      // Still right after the quantity changes in the cart.
      line['quantity'] = 3;
      expect(
        ProductPricingHelper.computeTotals(
          [line],
          (_) => true,
          taxRate: 0,
          taxIncluded: false,
        )['grandTotal'],
        closeTo(6, 1e-9),
      );
    });

    test('never touches catalogue stock, even with a product\'s name', () {
      final Map<String, dynamic> line = UnknownItems.build(
        name: 'Shoes',
        quantity: 2,
        price: 1,
        soldAt: DateTime(2026),
      );
      expect(StockHelper.findProductIndex(line), -1);
      StockHelper.apply([StockMove(line, -2)]);
      expect(stockOf('SH1'), 10);
      expect(StockHelper.shortages([StockMove(line, -99)]), isEmpty);
    });

    test('sale date: the earliest earlier date; "now" leaves it alone', () {
      final DateTime now = DateTime(2026, 12, 10, 15);
      Map<String, dynamic> at(DateTime d) =>
          UnknownItems.build(name: 'x', quantity: 1, price: 1, soldAt: d);
      expect(UnknownItems.saleDateFor([at(now)], now), isNull);
      expect(
        UnknownItems.saleDateFor([
          at(now.subtract(const Duration(seconds: 30))),
        ], now),
        isNull,
        reason: 'the time it took to fill the form',
      );
      expect(
        UnknownItems.saleDateFor([
          at(DateTime(2026, 12, 8)),
          at(DateTime(2026, 12, 3)),
          product('Shoes', 'SH1', 50, 10),
        ], now),
        DateTime(2026, 12, 3),
      );
    });

    test('a backdated sale counts in the drawer when it was entered', () {
      final DateTime entered = DateTime(2026, 12, 10, 15);
      final Map<String, dynamic> sale = {
        'id': 's1',
        'receiptNumber': 'TS031226-AB-0001',
        'completedAt': entered,
        'grandTotal': 20.0,
        'paymentMethod': 'Cash',
        'deviceId': 'till1',
      };
      UnknownItems.backdate(
        sale,
        soldAt: DateTime(2026, 12, 3, 11),
        recordedAt: entered,
      );
      expect(sale['completedAt'], DateTime(2026, 12, 3, 11));
      expect(UnknownItems.isBackdated(sale), isTrue);
      expect(sale['updatedAt'], entered.toIso8601String());

      expect(saleMoneyEvents(sale).single.at, entered);
      final CashEntry open = CashEntry(
        id: 'sh',
        type: CashEntryType.shiftOpen,
        at: DateTime(2026, 12, 10, 9),
        deviceId: 'till1',
        shiftId: 'sh',
      );
      final ShiftSummary s = summarizeShift(
        shift: Shift(open: open),
        entries: [open],
        sales: [sale],
        now: DateTime(2026, 12, 10, 18),
      );
      expect(s.expectedCash, 20);

      final String all = ReceiptData.fromSale(sale).plainLines.join('\n');
      expect(all, contains('03/12/2026 11:00'));
      expect(all, contains('Recorded'));
      expect(all, contains('10/12/2026 15:00'));
    });
  });

  group('Popup', () {
    final DateTime now = DateTime(2026, 12, 10, 15, 30);

    testWidgets('defaults: Item 1, quantity 1, now; price is required', (
      tester,
    ) async {
      await openDialog(tester, now)();
      expect(fieldText(tester, 'unknown-name'), 'Item 1');
      expect(fieldText(tester, 'unknown-qty'), '1');
      expect(fieldText(tester, 'unknown-price'), '');
      expect(fieldText(tester, 'unknown-discount-price'), '');
      expect(
        tester.widget<Text>(k('unknown-date-text')).data,
        '10/12/2026 15:30',
      );
      expect(
        tester.widget<Text>(k('unknown-date-note')).data,
        contains('app was off or not working, or sold from home'),
      );

      await tester.tap(k('unknown-add'));
      await tester.pump();
      expect(find.text('Enter the price.'), findsOneWidget);
      await tester.enterText(k('unknown-qty'), '0');
      await tester.tap(k('unknown-add'));
      await tester.pump();
      expect(find.text('Enter a quantity of 1 or more.'), findsOneWidget);
      expect(k('unknown-item-dialog'), findsOneWidget);
    });

    testWidgets('line total shows the optional discount price per unit', (
      tester,
    ) async {
      await openDialog(tester, now)();
      await tester.enterText(k('unknown-qty'), '3');
      await tester.enterText(k('unknown-price'), '5');
      await tester.pump();
      expect(
        tester.widget<Text>(k('unknown-line-total')).data,
        'Line total: £15.00',
      );
      await tester.enterText(k('unknown-discount-price'), '4');
      await tester.pump();
      expect(
        tester.widget<Text>(k('unknown-line-total')).data,
        'Line total: £12.00',
      );
      await tester.enterText(k('unknown-discount-price'), '6');
      await tester.tap(k('unknown-add'));
      await tester.pump();
      expect(find.textContaining('lower than the price'), findsOneWidget);
    });

    testWidgets('choosing an earlier date and time', (tester) async {
      await openDialog(tester, now)();
      await tester.tap(k('unknown-date'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('5'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      // Time picker: keep the time.
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(k('unknown-date-text')).data,
        '05/12/2026 15:30',
      );
      expect(
        tester.widget<Text>(k('unknown-date-note')).data,
        contains('The whole sale will be dated 05/12/2026 15:30'),
      );
    });
  });

  group('Sell screen', () {
    testWidgets('the box opens the popup; Cancel adds nothing', (tester) async {
      await pumpSell(tester);
      expect(k('unknown-items'), findsOneWidget);
      expect(
        tester.widget<Checkbox>(k('unknown-items-checkbox')).value,
        isFalse,
      );
      await tester.tap(k('unknown-items-checkbox'));
      await settle(tester);
      expect(k('unknown-item-dialog'), findsOneWidget);
      expect(fieldText(tester, 'unknown-name'), 'Item 1');
      final String today = ReceiptData.formatDate(DateTime.now())
          .substring(0, 10);
      expect(
        tester.widget<Text>(k('unknown-date-text')).data,
        startsWith(today),
      );
      await tester.tap(k('unknown-cancel'));
      await settle(tester);
      expect(k('unknown-item-dialog'), findsNothing);
      expect(Cart.cart, isEmpty);
      expect(
        tester.widget<Checkbox>(k('unknown-items-checkbox')).value,
        isFalse,
      );
    });

    testWidgets('adds to the cart, sells and takes no stock', (tester) async {
      await pumpSell(tester);
      await tester.tap(k('unknown-items'));
      await settle(tester);
      await tester.enterText(k('unknown-name'), 'Shoes');
      await tester.enterText(k('unknown-qty'), '2');
      await tester.enterText(k('unknown-price'), '10');
      await tester.enterText(k('unknown-discount-price'), '8');
      await tester.tap(k('unknown-add'));
      await settle(tester);

      final Map line = Cart.cart.single as Map;
      expect(UnknownItems.isUnknown(line), isTrue);
      expect(find.text('2x Shoes'), findsOneWidget);
      expect(find.text('Unknown item • £8.00 each'), findsOneWidget);
      expect(
        tester.widget<Checkbox>(k('unknown-items-checkbox')).value,
        isTrue,
      );
      expect(k('unknown-sale-date'), findsNothing, reason: 'dated now');

      final Finder pay = find.text('Print Receipt & Complete Sale');
      await tester.ensureVisible(pay);
      await tester.tap(pay);
      await settle(tester);
      final Map sale = History.historyNotifier.value.single as Map;
      expect(sale['grandTotal'], closeTo(17.6, 0.001)); // 16 + 10% tax
      expect(sale['backdated'], isNot(isTrue));
      expect(stockOf('SH1'), 10, reason: 'not the catalogue Shoes');
      expect(find.textContaining('Shoes'), findsWidgets);
      await tester.tap(find.text('Done'));
      await settle(tester);
      expect(Cart.cart, isEmpty);
    });

    testWidgets('an earlier date dates the sale and its receipt number', (
      tester,
    ) async {
      final DateTime earlier = DateTime.now().subtract(const Duration(days: 3));
      final DateTime soldAt = DateTime(
        earlier.year,
        earlier.month,
        earlier.day,
        11,
      );
      Cart.cart.add(
        UnknownItems.build(
          name: 'Item 1',
          quantity: 1,
          price: 20,
          soldAt: soldAt,
        ),
      );
      await pumpSell(tester);
      expect(
        tester.widget<Text>(k('unknown-sale-date')).data,
        'Sale dated ${ReceiptData.formatDate(soldAt)}',
      );
      final Finder pay = find.text('Print Receipt & Complete Sale');
      await tester.ensureVisible(pay);
      await tester.tap(pay);
      await settle(tester);

      final Map sale = History.historyNotifier.value.single as Map;
      expect(sale['completedAt'], soldAt);
      expect(sale['backdated'], isTrue);
      expect(
        DateTime.parse(sale['recordedAt'] as String).isAfter(soldAt),
        isTrue,
      );
      String two(int n) => n.toString().padLeft(2, '0');
      expect(
        sale['receiptNumber'] as String,
        startsWith(
          'TS${two(soldAt.day)}${two(soldAt.month)}${two(soldAt.year % 100)}',
        ),
      );
      expect(find.textContaining('Recorded'), findsWidgets);
    });

    testWidgets('tapping an unknown line edits it', (tester) async {
      Cart.cart.add(
        UnknownItems.build(
          name: 'Item 1',
          quantity: 1,
          price: 20,
          soldAt: DateTime.now(),
        ),
      );
      await pumpSell(tester);
      await tester.tap(find.text('1x Item 1'));
      await settle(tester);
      expect(k('unknown-item-dialog'), findsOneWidget);
      expect(fieldText(tester, 'unknown-price'), '20.00');
      await tester.enterText(k('unknown-qty'), '4');
      await tester.tap(k('unknown-add'));
      await settle(tester);
      expect((Cart.cart.single as Map)['quantity'], 4);
      expect(Cart.cart.length, 1);
    });

    for (final (String name, double width, bool dark) in [
      ('320 px', 320, false),
      ('360 px', 360, false),
      ('320 px dark', 320, true),
      ('360 px dark', 360, true),
    ]) {
      testWidgets('$name: box, line and popup fit', (tester) async {
        Cart.cart.add(
          UnknownItems.build(
            name: 'A very long name for an item that was not in the list',
            quantity: 12,
            price: 98765.43,
            discountPrice: 87654.32,
            soldAt: DateTime.now().subtract(const Duration(days: 40)),
          ),
        );
        await pumpSell(tester, size: Size(width, 900), dark: dark);
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(k('unknown-items')).right,
          lessThanOrEqualTo(width),
        );
        await tester.ensureVisible(k('unknown-items'));
        await tester.tap(k('unknown-items'));
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(k('unknown-add')).right,
          lessThanOrEqualTo(width),
        );
        await tester.tap(k('unknown-cancel'));
        await settle(tester);
      });
    }
  });
}
