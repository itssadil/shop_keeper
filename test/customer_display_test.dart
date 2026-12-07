import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/customer_display/customer_display_service.dart';
import 'package:shopkeeper/customer_display/customer_display_snapshot.dart';
import 'package:shopkeeper/customer_display/customer_view_screen.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/storage/shop_store.dart';
import 'package:shopkeeper/storage/sqlite_shop_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/tills/till_service.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Map<String, dynamic> product(
  String name, {
  required double price,
  int quantity = 1,
  String? discountType,
  double discountValue = 0,
  double cost = 1,
}) => {
  'name': name,
  'barcode': 'b-$name',
  'price': price,
  'originalPrice': cost,
  'quantity': quantity,
  'isSelected': true,
  'discountType': ?discountType,
  'discountValue': discountValue,
};

Map<String, dynamic> cartDiscount(double amount) => {
  ...Discounts.additionalDiscountRow(),
  'discountValue': amount,
  'isSelected': true,
};

CustomerDisplaySnapshot snap(
  List cart, {
  double taxRate = 0.2,
  bool included = false,
  int seq = 1,
  String publisher = 'p1',
  DateTime? at,
}) => CustomerDisplaySnapshot.fromCart(
  cart,
  tillId: 't1',
  tillName: 'Front',
  storeName: 'Corner Shop',
  currencySymbol: '£',
  taxRate: taxRate,
  taxIncluded: included,
  publisherId: publisher,
  seq: seq,
  at: at,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('Snapshot from the cart', () {
    test('lines and totals match the till (tax added on top)', () {
      final List cart = [
        product('Tea', price: 2.5, quantity: 2),
        product(
          'Cake',
          price: 10,
          discountType: 'percentage',
          discountValue: 10,
        ),
        cartDiscount(3),
      ];
      final CustomerDisplaySnapshot s = snap(cart);
      final Map<String, double> till = ProductPricingHelper.computeTotals(
        cart,
        (i) => i is Map && i['isSelected'] != false,
        taxRate: 0.2,
        taxIncluded: false,
      );

      expect(s.phase, CustomerDisplayPhase.active);
      expect(s.lines.map((l) => l.name), ['Tea', 'Cake']);
      expect(s.lines[0].quantity, 2);
      expect(s.lines[0].lineTotal, closeTo(5, 1e-9));
      expect(s.lines[1].lineDiscount, closeTo(1, 1e-9));
      expect(s.lines[1].lineTotal, closeTo(9, 1e-9));
      expect(s.subtotal, closeTo(till['subtotal']!, 1e-9));
      expect(s.discounts, closeTo(till['discounts']!, 1e-9));
      expect(s.tax, closeTo(till['tax']!, 1e-9));
      expect(s.grandTotal, closeTo(till['grandTotal']!, 1e-9));
      expect(s.cartDiscount, closeTo(3, 1e-9));
      expect(s.cartDiscountNames, ['Additional Discount']);
      expect(s.taxLabel, 'VAT (20%)');
      expect(s.itemCount, 3);
    });

    test('prices that include VAT show it as included', () {
      final CustomerDisplaySnapshot s = snap([
        product('Milk', price: 12),
      ], included: true);
      expect(s.grandTotal, closeTo(12, 1e-9));
      expect(s.tax, closeTo(2, 1e-9));
      expect(s.taxLabel, 'VAT (20%) included');
    });

    test('no cost price or barcode reaches the display', () {
      final Map<String, dynamic> json = snap([
        product('Tea', price: 2, cost: 0.73),
      ]).toJson();
      expect(json.toString(), isNot(contains('0.73')));
      expect(json.toString(), isNot(contains('b-Tea')));
    });

    test('an empty or zero-value discount names nothing', () {
      final CustomerDisplaySnapshot s = snap([
        product('Tea', price: 2),
        cartDiscount(0),
      ]);
      expect(s.cartDiscountNames, isEmpty);
      expect(s.discounts, 0);
    });

    test('an empty cart is idle; unselected rows are left out', () {
      expect(snap(const []).phase, CustomerDisplayPhase.idle);
      expect(
        snap([
          {...product('Tea', price: 2), 'isSelected': false},
        ]).phase,
        CustomerDisplayPhase.idle,
      );
    });

    test('survives JSON (what tabs and the store database carry)', () {
      final CustomerDisplaySnapshot s = snap([
        product('Tea', price: 2.5, quantity: 2),
        cartDiscount(1),
      ]);
      final CustomerDisplaySnapshot back = CustomerDisplaySnapshot.fromJson(
        s.toJson(),
      )!;
      expect(back.toJson(), s.toJson());
      expect(CustomerDisplaySnapshot.fromJson({'x': 1}), isNull);
      expect(CustomerDisplaySnapshot.fromJson('nope'), isNull);
    });

    test('a paid sale keeps the amounts it was charged', () {
      final CustomerDisplaySnapshot s = CustomerDisplaySnapshot.fromSale(
        {
          'items': [product('Tea', price: 2.5, quantity: 2)],
          'subtotal': 5.0,
          'discounts': 0.0,
          'tax': 1.0,
          'taxRate': 0.2,
          'grandTotal': 6.0,
          'amountTendered': 10.0,
          'paymentMethod': 'Cash',
          'receiptNumber': 'CS-0001',
        },
        tillId: 't1',
        tillName: 'Front',
        storeName: 'Corner Shop',
        currencySymbol: '£',
        publisherId: 'p1',
        seq: 9,
      );
      expect(s.phase, CustomerDisplayPhase.completed);
      expect(s.grandTotal, 6);
      expect(s.change, 4);
      expect(s.paymentMethod, 'Cash');
      expect(s.receiptNumber, 'CS-0001');
      expect(s.money(s.change), '£4.00');
    });

    test('newer always wins: same till session by number, else by time', () {
      final DateTime t0 = DateTime(2026, 1, 1, 12);
      final CustomerDisplaySnapshot a = snap(const [], seq: 5, at: t0);
      final CustomerDisplaySnapshot b = snap(
        const [],
        seq: 6,
        at: t0.subtract(const Duration(seconds: 1)),
      );
      expect(a.isOlderThan(b), isTrue);
      expect(b.isOlderThan(a), isFalse);
      final CustomerDisplaySnapshot other = snap(
        const [],
        publisher: 'p2',
        seq: 1,
        at: t0.add(const Duration(seconds: 1)),
      );
      expect(a.isOlderThan(other), isTrue);
    });
  });

  group('Till and display', () {
    final CustomerDisplay hub = CustomerDisplay.instance;
    late Till front;
    late Till back;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      LocalStore.instance.debugReset();
      await LocalStore.instance.init();
      ShopStore.instance = SqliteShopStore(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfiNoIsolate,
      );
      await AppData.instance.closeAccount();
      await AppData.instance.useAccount('display-test');
      front = Till.create('Front');
      back = Till.create('Back');
      await AppData.instance.saveStoreProfile(
        StoreProfile(
          name: 'Corner Shop',
          setupComplete: true,
          tills: [front, back],
        ),
      );
      await TillService.instance.activate(front);
      hub.debugReset();
      hub.debugFirestore = null;
      hub.debugUid = null;
      Cart.cart.clear();
    });

    tearDown(() async {
      hub.debugReset();
      hub.debugFirestore = null;
      hub.debugUid = null;
      Cart.cart.clear();
      AppData.instance.disposeForTest();
    });

    test('the till publishes its cart; repeats are not resent', () {
      Cart.cart.add(product('Tea', price: 2));
      hub.publishCart();
      final CustomerDisplaySnapshot first = hub.latest.value!;
      expect(first.tillId, front.id);
      expect(first.tillName, 'Front');
      expect(first.storeName, 'Corner Shop');
      hub.publishCart();
      expect(identical(hub.latest.value, first), isTrue);
      Cart.cart.add(product('Cake', price: 3));
      hub.publishCart();
      expect(hub.latest.value!.seq, greaterThan(first.seq));
      expect(hub.latest.value!.lines, hasLength(2));
    });

    test('"thank you" is not replaced by the emptied cart', () {
      Cart.cart.add(product('Tea', price: 2));
      hub.publishCart();
      hub.publishSale({
        'items': List.of(Cart.cart),
        'subtotal': 2.0,
        'tax': 0.0,
        'grandTotal': 2.0,
        'amountTendered': 2.0,
        'paymentMethod': 'Cash',
      });
      Cart.cart.clear();
      hub.publishCart();
      expect(hub.latest.value!.phase, CustomerDisplayPhase.completed);
      // The next sale starts straight away.
      Cart.cart.add(product('Cake', price: 3));
      hub.publishCart();
      expect(hub.latest.value!.phase, CustomerDisplayPhase.active);
      expect(hub.latest.value!.lines.single.name, 'Cake');
    });

    test('a display only follows its own till', () async {
      final CustomerDisplayFeed mine = CustomerDisplayFeed(front.id)..start();
      final CustomerDisplayFeed other = CustomerDisplayFeed(back.id)..start();
      expect(mine.status.value, DisplayLinkStatus.waiting);
      Cart.cart.add(product('Tea', price: 2));
      hub.publishCart();
      expect(mine.snapshot.value!.lines.single.name, 'Tea');
      expect(mine.status.value, DisplayLinkStatus.live);
      expect(mine.source.value, 'this device');
      expect(other.snapshot.value, isNull);
      expect(other.status.value, DisplayLinkStatus.waiting);
      mine.dispose();
      other.dispose();
    });

    test('pairing is saved per device and can be removed', () async {
      expect(hub.settings.pairedTillId, '');
      await hub.pairWith(back.id);
      // A device that is only a display never sends a cart of its own.
      expect(hub.latest.value, isNull);
      expect(hub.settings.pairedTillId, back.id);
      expect(CustomerDisplay.tillById(back.id)?.name, 'Back');
      await hub.saveSettings(hub.settings.copyWith(welcomeMessage: 'Hi!'));
      await hub.unpair();
      expect(hub.settings.pairedTillId, '');
      expect(hub.settings.welcomeMessage, 'Hi!');
      expect(CustomerDisplay.tillById('nope'), isNull);
    });

    test('shared through the store database for other devices', () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      hub.debugFirestore = db;
      hub.debugUid = 'owner';
      await hub.saveSettings(hub.settings.copyWith(shareToOtherDevices: true));
      Cart.cart.add(product('Tea', price: 2, quantity: 3));
      hub.publishCart();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final Map<String, dynamic>? doc =
          (await db
                  .collection('users')
                  .doc('owner')
                  .collection('liveCarts')
                  .doc(front.id)
                  .get())
              .data();
      final CustomerDisplaySnapshot? s = CustomerDisplaySnapshot.fromJson(
        doc?['snapshot'],
      );
      expect(s?.lines.single.quantity, 3);
      expect(s?.tillId, front.id);
    });

    test('not shared to the store database unless switched on', () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      hub.debugFirestore = db;
      hub.debugUid = 'owner';
      Cart.cart.add(product('Tea', price: 2));
      hub.publishCart();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final docs = await db
          .collection('users')
          .doc('owner')
          .collection('liveCarts')
          .get();
      expect(docs.docs, isEmpty);
    });

    Widget app(Widget home) => MaterialApp(theme: AppTheme.light(), home: home);

    testWidgets('Customer View: welcome, live items, thank you, welcome', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await hub.saveSettings(
        hub.settings.copyWith(welcomeMessage: 'Fresh bread daily'),
      );
      await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
      await tester.pump();
      expect(find.text('Corner Shop'), findsWidgets);
      expect(find.text('Fresh bread daily'), findsOneWidget);
      expect(hub.settings.pairedTillId, front.id);

      Cart.cart.add(
        product(
          'Cake',
          price: 10,
          discountType: 'percentage',
          discountValue: 10,
        ),
      );
      Cart.cart.add(product('Tea', price: 2.5, quantity: 2));
      hub.publishCart();
      await tester.pumpAndSettle();
      expect(find.text('Cake'), findsOneWidget);
      expect(find.text('2 × £2.50'), findsOneWidget);
      expect(find.text('Discount −£1.00'), findsOneWidget);
      expect(find.textContaining('Live'), findsOneWidget);
      expect(find.text('Total to pay'), findsOneWidget);
      // Read-only: no cashier controls.
      expect(find.byType(TextField), findsNothing);
      expect(find.byIcon(Icons.delete), findsNothing);
      expect(find.byIcon(Icons.delete_outline), findsNothing);
      expect(find.textContaining('Refund'), findsNothing);

      // Quick changes: only the newest cart shows.
      Cart.cart.removeLast();
      hub.publishCart();
      Cart.cart.add(product('Juice', price: 1));
      hub.publishCart();
      await tester.pumpAndSettle();
      expect(find.text('Tea'), findsNothing);
      expect(find.text('Juice'), findsOneWidget);

      hub.publishSale({
        'items': List.of(Cart.cart),
        'subtotal': 11.0,
        'discounts': 1.0,
        'tax': 2.0,
        'taxRate': 0.2,
        'grandTotal': 12.0,
        'amountTendered': 20.0,
        'paymentMethod': 'Cash',
        'receiptNumber': 'CS-7',
      });
      Cart.cart.clear();
      hub.publishCart();
      await tester.pumpAndSettle();
      expect(find.text('Thank you!'), findsOneWidget);
      expect(find.text('Your change: £8.00'), findsOneWidget);
      expect(find.text('Juice'), findsNothing);

      // Back to the welcome screen once the thank-you time is over.
      await tester.pump(CustomerDisplay.thankYouTime);
      await tester.pumpAndSettle();
      expect(find.text('Thank you!'), findsNothing);
      expect(find.text('Fresh bread daily'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('Customer View with no pairing asks for a till', (
      tester,
    ) async {
      await tester.pumpWidget(app(const CustomerViewScreen()));
      await tester.pump();
      expect(find.text('Pair this customer display'), findsOneWidget);
      await tester.tap(find.textContaining('Back  ·'));
      await tester.pump();
      await tester.pump();
      expect(hub.settings.pairedTillId, back.id);
      expect(find.textContaining('Waiting for Back'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('an unknown till code is explained, not shown blank', (
      tester,
    ) async {
      await tester.pumpWidget(app(const CustomerViewScreen(tillId: 'gone123')));
      await tester.pump();
      expect(find.text('Till not found'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'still-wrong');
      await tester.tap(find.text('Pair'));
      await tester.pump();
      expect(find.textContaining('No till has the code'), findsOneWidget);
      await tester.enterText(find.byType(TextField), front.id);
      await tester.tap(find.text('Pair'));
      await tester.pump();
      await tester.pump();
      // This device hasn't sold anything, so it waits for the Front till.
      expect(find.textContaining('Waiting for Front'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
