import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/screens/history_screen.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

/// End-to-end flows through the real Sell and History screens: checkout,
/// stock deduction, full refund, void and replacement.

Map<String, dynamic> product(
  String name,
  String barcode,
  double price,
  int stock,
) => {
  'type': 'product',
  'name': name,
  'barcode': barcode,
  'ogPrice': price / 2,
  'price': price,
  'discountType': 'amount',
  'discountValue': 0,
  'stock': stock,
  'isSelected': false,
};

int stockOf(String barcode) =>
    (Products.products.firstWhere((p) => p['barcode'] == barcode)
            as Map)['stock']
        as int;

Map get onlySale => History.historyNotifier.value.single as Map;

Future<void> pumpScreen(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(800, 1400);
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

/// Rings up 2 × Shoes (£50) with 10% tax and pays cash.
Future<void> checkout(WidgetTester tester) async {
  Cart.cart
    ..clear()
    ..add({
      ...product('Shoes', 'SH1', 50, 10),
      'quantity': 2,
      'isSelected': true,
    });
  await pumpScreen(tester, const HomeScreen());
  final Finder pay = find.text('Print Receipt & Complete Sale');
  await tester.ensureVisible(pay);
  await tester.tap(pay);
  await settle(tester);
  await tester.tap(find.text('Done'));
  await settle(tester);
}

Future<void> openSale(WidgetTester tester) async {
  await pumpScreen(tester, const HistoryScreen());
  final String receipt = onlySale['receiptNumber'] as String;
  await tester.tap(find.text(receipt).first);
  await settle(tester);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
      receiptPrefix: 'TS',
      taxPercent: 10,
      taxIncluded: false,
      returnDays: 30,
      setupComplete: true,
    );
    Currencies.selectByCode('GBP');
    Products.products
      ..clear()
      ..addAll([product('Shoes', 'SH1', 50, 10), product('Hat', 'HT1', 20, 5)]);
    Discounts.discounts.clear();
    History.historyNotifier.value = [];
    Cart.cart.clear();
    Cart.defaultDiscountApplied = false;
  });

  testWidgets('checkout records the sale and deducts stock', (tester) async {
    await checkout(tester);

    expect(stockOf('SH1'), 8);
    expect(Cart.cart, isEmpty);
    final Map sale = onlySale;
    expect(sale['grandTotal'], closeTo(110, 0.001)); // 100 + 10% tax
    expect(sale['tax'], closeTo(10, 0.001));
    expect(sale['revision'], 0);
    expect(sale['deviceId'], LocalStore.instance.deviceId);
    final String code = SyncLogic.deviceCode(LocalStore.instance.deviceId);
    expect(sale['receiptNumber'], matches(RegExp('^TS\\d{6}-$code-0001\$')));
    final Map line = (sale['items'] as List).single as Map;
    expect(line['paidUnitPrice'], closeTo(55, 0.001)); // £50 + tax
  });

  testWidgets('full refund returns the money paid and restores stock', (
    tester,
  ) async {
    await checkout(tester);
    await openSale(tester);
    await tester.tap(find.text('Refund/Replace'));
    await settle(tester);
    await tester.tap(find.text('Confirm Refund'));
    await settle(tester);

    expect(stockOf('SH1'), 10);
    expect(onlySale['isRefunded'], isTrue);
    expect(onlySale['refundAmount'], closeTo(110, 0.001));
    expect(onlySale['revision'], 1);
  });

  testWidgets('void restores stock and can only happen once', (tester) async {
    await checkout(tester);
    await openSale(tester);
    await tester.tap(find.text('Void'));
    await settle(tester);
    // Asks for a reason first; nothing changes until confirmed.
    expect(onlySale['isVoided'], isNot(isTrue));
    await tester.tap(find.byKey(const Key('confirm-void')));
    await settle(tester);

    expect(stockOf('SH1'), 10);
    expect(onlySale['isVoided'], isTrue);
    expect(onlySale['revision'], 1);

    // A voided sale offers no Void / Refund buttons any more.
    await openSale(tester);
    expect(find.text('Void'), findsNothing);
    expect(find.text('Refund/Replace'), findsNothing);
  });

  testWidgets('replacing with another product moves stock both ways', (
    tester,
  ) async {
    await checkout(tester);
    await openSale(tester);
    await tester.tap(find.text('Refund/Replace'));
    await settle(tester);
    await tester.tap(find.text('Replace'));
    await settle(tester);

    // Swap one pair of shoes for a hat.
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await settle(tester);
    await tester.tap(find.text('Hat').last);
    await settle(tester);
    await tester.tap(find.text('Confirm Replace'));
    await settle(tester);

    expect(stockOf('SH1'), 9, reason: '1 pair back on the shelf');
    expect(stockOf('HT1'), 4, reason: '1 hat given out');
    final List items = onlySale['items'] as List;
    expect(items.map((i) => (i as Map)['name']), containsAll(['Shoes', 'Hat']));
    expect(onlySale['revision'], 1);
    expect((onlySale['replacementHistory'] as List), hasLength(1));
  });
}

/// Lets dialogs and transitions finish. (The Sell screen has a looping
/// animation, so pumpAndSettle would never return.)
Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
