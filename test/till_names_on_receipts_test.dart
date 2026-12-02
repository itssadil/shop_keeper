import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/screens/history_screen.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/receipt_view.dart';

/// Refund, partial refund, replace and void receipts show the till the sale
/// was made on and the till that processed the change.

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

Map get onlySale => History.historyNotifier.value.single as Map;

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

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

/// Sells 2 × Shoes on "Till 1", then switches this device to "Till 2".
Future<void> sellOnTill1(WidgetTester tester) async {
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
  final Map sale = onlySale;
  sale['tillName'] = 'Till 1';
  sale['deviceName'] = 'Till 1';
  sale['tillId'] = 't1';
  TillStamp.debugTillName = 'Till 2';
  TillStamp.debugTillId = 't2';
}

Future<void> openSale(WidgetTester tester) async {
  await pumpScreen(tester, const HistoryScreen());
  await tester.tap(find.text(onlySale['receiptNumber'] as String).first);
  await settle(tester);
}

String metaValue(ReceiptData r, String label) =>
    r.meta.firstWhere((m) => m.label == label).value;

/// Checks the record, the receipt data, the on-screen receipt and the
/// thermal print all carry both tills.
Future<void> expectBothTills(
  WidgetTester tester, {
  String original = 'Till 1',
  String processed = 'Till 2',
}) async {
  final Map sale = onlySale;
  expect(sale['originalTillName'], original);
  expect(sale['processedTillName'], processed);
  expect(sale['tillName'], original, reason: 'the sale keeps its own till');

  final ReceiptData r = ReceiptData.fromSale(sale);
  expect(metaValue(r, 'Original Till'), original);
  expect(metaValue(r, 'Processed Till'), processed);
  expect(r.meta.where((m) => m.label == 'Till'), isEmpty);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: ReceiptView(data: r)),
      ),
    ),
  );
  expect(find.text('Original Till'), findsOneWidget);
  expect(find.text('Processed Till'), findsOneWidget);
  expect(find.text(original), findsWidgets);
  expect(find.text(processed), findsWidgets);

  for (final PaperWidth paper in PaperWidth.values) {
    final String printed = String.fromCharCodes(buildEscPosReceipt(r, paper));
    expect(printed, matches(RegExp('Original Till +$original')));
    expect(printed, matches(RegExp('Processed Till +$processed')));
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
      receiptPrefix: 'TS',
      taxPercent: 10,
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

  tearDown(() {
    TillStamp.debugTillName = null;
    TillStamp.debugTillId = null;
  });

  testWidgets('Refund: original and processed till', (tester) async {
    await sellOnTill1(tester);
    await openSale(tester);
    await tester.tap(find.text('Refund/Replace'));
    await settle(tester);
    await tester.tap(find.text('Confirm Refund'));
    await settle(tester);
    expect(onlySale['isRefunded'], isTrue);
    expect(onlySale['originalTillId'], 't1');
    expect(onlySale['processedTillId'], 't2');
    expect(onlySale['refundedTillName'], 'Till 2');
    await expectBothTills(tester);
  });

  testWidgets('Partial Refund: both tills, and the till on its section', (
    tester,
  ) async {
    await sellOnTill1(tester);
    await openSale(tester);
    await tester.tap(find.text('Refund/Replace'));
    await settle(tester);
    // Return 1 of the 2 pairs.
    await tester.tap(find.byIcon(Icons.remove_circle_outline).first);
    await settle(tester);
    await tester.tap(find.text('Confirm Refund'));
    await settle(tester);
    expect(onlySale['status'], 'Partial Refund');
    final Map entry = (onlySale['refundHistory'] as List).single as Map;
    expect(entry['tillName'], 'Till 2');
    expect(entry['tillId'], 't2');
    final ReceiptData r = ReceiptData.fromSale(onlySale);
    expect(
      r.sections.single.rows.any(
        (x) => x.label == 'Till' && x.value == 'Till 2',
      ),
      isTrue,
    );
    await expectBothTills(tester);
  });

  testWidgets('Replace: both tills, and the till on its section', (
    tester,
  ) async {
    await sellOnTill1(tester);
    await openSale(tester);
    await tester.tap(find.text('Refund/Replace'));
    await settle(tester);
    await tester.tap(find.text('Replace'));
    await settle(tester);
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await settle(tester);
    await tester.tap(find.text('Hat').last);
    await settle(tester);
    await tester.tap(find.text('Confirm Replace'));
    await settle(tester);
    final Map entry = (onlySale['replacementHistory'] as List).single as Map;
    expect(entry['tillName'], 'Till 2');
    await expectBothTills(tester);
  });

  testWidgets('Void: both tills, also when they are the same till', (
    tester,
  ) async {
    await sellOnTill1(tester);
    TillStamp.debugTillName = 'Till 1';
    await openSale(tester);
    await tester.tap(find.text('Void'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('confirm-void')));
    await settle(tester);
    expect(onlySale['isVoided'], isTrue);
    expect(onlySale['voidedTillName'], 'Till 1');
    await expectBothTills(tester, processed: 'Till 1');
  });

  group('older records', () {
    test('a sale with only deviceName: that is the original till', () {
      final Map<String, dynamic> updated = {};
      TillStamp.debugTillName = 'Front till';
      TillStamp.stamp(updated, {'deviceName': 'Old PC'});
      expect(updated['originalTillName'], 'Old PC');
      expect(updated['processedTillName'], 'Front till');
    });

    test('a second change keeps the first original till', () {
      final Map<String, dynamic> updated = {};
      TillStamp.debugTillName = 'Till 3';
      TillStamp.stamp(updated, {
        'tillName': 'Renamed till',
        'originalTillName': 'Till 1',
        'processedTillName': 'Till 2',
      });
      expect(updated['originalTillName'], 'Till 1');
      expect(updated['processedTillName'], 'Till 3');
    });

    test('a refund saved before tills were recorded still shows both', () {
      final ReceiptData r = ReceiptData.fromSale({
        'receiptNumber': 'TS1',
        'isRefunded': true,
        'tillName': 'Till 1',
        'items': const [],
      });
      expect(metaValue(r, 'Original Till'), 'Till 1');
      expect(metaValue(r, 'Processed Till'), TillStamp.unknown);
    });

    test('nothing recorded at all: both say so', () {
      final ReceiptData r = ReceiptData.fromSale({
        'receiptNumber': 'TS1',
        'isVoided': true,
        'items': const [],
      });
      expect(metaValue(r, 'Original Till'), TillStamp.unknown);
      expect(metaValue(r, 'Processed Till'), TillStamp.unknown);
    });

    test('a normal sale keeps the single Till line', () {
      final ReceiptData r = ReceiptData.fromSale({
        'receiptNumber': 'TS1',
        'tillName': 'Till 1',
        'items': const [],
      });
      expect(metaValue(r, 'Till'), 'Till 1');
      expect(r.meta.where((m) => m.label.contains('Original')), isEmpty);
    });
  });
}
