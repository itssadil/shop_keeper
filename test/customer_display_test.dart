import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/customer_display/customer_display_service.dart';
import 'package:shopkeeper/customer_display/customer_display_snapshot.dart';
import 'package:shopkeeper/customer_display/customer_view_screen.dart';
import 'package:shopkeeper/customer_display/customer_display_card.dart';
import 'package:shopkeeper/customer_display/display_channel.dart';
import 'package:shopkeeper/customer_display/display_pairing.dart';
import 'package:shopkeeper/customer_display/pairing_widgets.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/screens/splash_screen.dart';
import 'package:shopkeeper/widgets/bottom_nav_bar.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/storage/shop_store.dart';
import 'package:shopkeeper/storage/sqlite_shop_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/tills/till_service.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/widgets/store_logo.dart';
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

  group('Which line changed', () {
    CustomerDisplayLine l(String id, {int qty = 1, double total = 2}) =>
        CustomerDisplayLine(
          id: id,
          name: id,
          quantity: qty,
          unitPrice: total / qty,
          lineDiscount: 0,
          lineTotal: total,
        );

    test('a new line is "Added", a changed one "Updated"', () {
      expect(changedLine(const [], [l('tea')]), (index: 0, added: true));
      expect(changedLine([l('tea')], [l('tea'), l('cake')]), (
        index: 1,
        added: true,
      ));
      expect(
        changedLine(
          [l('tea'), l('cake')],
          [l('tea', qty: 2, total: 4), l('cake')],
        ),
        (index: 0, added: false),
      );
      expect(changedLine([l('tea')], [l('tea', total: 1.5)]), (
        index: 0,
        added: false,
      ));
    });

    test('nothing changed, or a line taken off: no mark', () {
      expect(changedLine([l('tea')], [l('tea')]), isNull);
      // A display joining a sale already under way.
      expect(changedLine(const [], [l('tea'), l('cake')]), isNull);
      expect(changedLine([l('tea'), l('cake')], [l('cake')]), isNull);
    });

    test('lines keep their id through the display link', () {
      final CustomerDisplaySnapshot s = snap([product('Tea', price: 2)]);
      final CustomerDisplaySnapshot back = CustomerDisplaySnapshot.fromJson(
        s.toJson(),
      )!;
      final String id = CustomerDisplaySnapshot.lineIdOf({'barcode': 'b-Tea'});
      expect(id, isNotEmpty);
      expect(id, isNot(contains('Tea')));
      expect(back.lines.single.id, id);
      expect(back.lines.single.key, id);
      expect(
        CustomerDisplaySnapshot.lineIdOf({'barcode': 'b-Cake'}),
        isNot(id),
      );
    });

    test('the payment QR travels with an open sale only', () {
      final CustomerDisplaySnapshot s = snap([product('Tea', price: 2)])
          .withExtras(payMethod: 'bKash', payQr: 'bkash:0171');
      final CustomerDisplaySnapshot back = CustomerDisplaySnapshot.fromJson(
        s.toJson(),
      )!;
      expect(back.showsPayQr, isTrue);
      expect((back.payMethod, back.payQr), ('bKash', 'bkash:0171'));
      expect(snap(const []).withExtras(payQr: 'x').showsPayQr, isFalse);
    });
  });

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
      DisplayPairing.debugAnswerOwnRequests = true;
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
      await hub.savePairing(back.id, DateTime(2026, 12, 1));
      expect(hub.settings.isPaired, isTrue);
      // A device that is only a display never sends a cart of its own.
      expect(hub.latest.value, isNull);
      expect(hub.settings.pairedTillId, back.id);
      expect(CustomerDisplay.tillById(back.id)?.name, 'Back');
      await hub.saveSettings(hub.settings.copyWith(welcomeMessage: 'Hi!'));
      await hub.unpair();
      expect(hub.settings.pairedTillId, '');
      expect(hub.settings.isPaired, isFalse);
      expect(hub.settings.pairedAt, isNull);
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

    final Object panelOwner = Object();

    Widget app(Widget home) => MaterialApp(theme: AppTheme.light(), home: home);

    group('Customer View layout', () {
      Future<void> longSale() async {
        for (int i = 0; i < 30; i++) {
          Cart.cart.add(product('Item $i', price: 2));
        }
        Cart.cart.add(
          product(
            'Cake',
            price: 10,
            discountType: 'percentage',
            discountValue: 10,
          ),
        );
        Cart.cart.add(cartDiscount(3));
        hub.publishCart();
      }

      Future<void> done(WidgetTester tester) async {
        Cart.cart.clear();
        DisplayPairing.instance.stopTill();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));
      }

      testWidgets('wide: shop branding on the left, items and totals on '
          'the right, all items scroll above "Total to pay"', (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await AppData.instance.saveStoreProfile(
          StoreProfileState.current.copyWith(address: '4 High Street'),
        );
        await hub.saveSettings(
          hub.settings.copyWith(welcomeMessage: 'Fresh bread daily'),
        );
        await longSale();
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final Finder brand = find.byKey(const ValueKey('customer-view-brand'));
        expect(brand, findsOneWidget);
        Finder inBrand(Finder f) => find.descendant(of: brand, matching: f);
        expect(inBrand(find.byType(StoreLogo)), findsOneWidget);
        expect(inBrand(find.text('Corner Shop')), findsOneWidget);
        expect(inBrand(find.text('Fresh bread daily')), findsOneWidget);
        expect(inBrand(find.text('4 High Street')), findsOneWidget);
        // The branding is on the left, the sale on the right.
        final Rect brandBox = tester.getRect(brand);
        expect(brandBox.left, 0);
        expect(
          tester.getRect(find.text('Item 0')).left,
          greaterThan(brandBox.right),
        );

        expect(find.text('1 × £2.00'), findsWidgets);
        expect(find.text('Discount −£1.00'), findsNothing); // Cake: below
        // Item and sale discounts in one line.
        expect(find.text('Item discounts'), findsNothing);
        expect(find.text('Discount (Additional Discount)'), findsNothing);
        expect(find.text('Total discount'), findsOneWidget);
        expect(find.text('Total to pay'), findsOneWidget);

        // Scroll to the last item: "Total to pay" stays on screen.
        await tester.scrollUntilVisible(
          find.text('Discount −£1.00'),
          300,
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Cake'), findsOneWidget);
        expect(
          tester.getRect(find.text('Total to pay')).bottom,
          lessThanOrEqualTo(720),
        );
        expect(tester.takeException(), isNull);
        await done(tester);
      });

      testWidgets('top bar: only the live status and close; the shop is in '
          'the branding panel', (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        hub.publishCart();
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pumpAndSettle();
        final Finder bar = find.byKey(const ValueKey('customer-view-bar'));
        Finder inBar(Finder f) => find.descendant(of: bar, matching: f);
        expect(inBar(find.byType(StoreLogo)), findsNothing);
        expect(inBar(find.text('Corner Shop')), findsNothing);
        expect(inBar(find.text('Live · Front')), findsOneWidget);
        expect(inBar(find.byIcon(Icons.close)), findsOneWidget);
        expect(find.text('Corner Shop'), findsOneWidget); // the brand panel
        await done(tester);
      });

      testWidgets('the store logo when there is one, else the initials', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        StoreLogo.debugClearFailures();
        final Finder brand = find.byKey(const ValueKey('customer-view-brand'));
        Finder inBrand(Finder f) => find.descendant(of: brand, matching: f);

        hub.publishCart();
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pump();
        expect(
          inBrand(find.byKey(const ValueKey('store-logo-image'))),
          findsNothing,
        );
        expect(inBrand(find.text('CS')), findsOneWidget);

        await AppData.instance.saveStoreProfile(
          StoreProfileState.current.copyWith(
            customLogoUrl: 'https://example.com/logo.png',
          ),
        );
        hub.publishCart(force: true);
        await tester.pump();
        expect(
          inBrand(find.byKey(const ValueKey('store-logo-image'))),
          findsOneWidget,
        );
        await done(tester);
        StoreLogo.debugClearFailures();
      });

      testWidgets('one "Total discount" line for item and sale discounts', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        Cart.cart.addAll([
          product(
            'Cake',
            price: 10,
            discountType: 'percentage',
            discountValue: 10,
          ),
          product('Tea', price: 2.5, quantity: 2),
          cartDiscount(2),
        ]);
        hub.publishCart();
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pumpAndSettle();
        final CustomerDisplaySnapshot s = hub.latest.value!;
        expect(s.lineDiscounts, greaterThan(0));
        expect(s.cartDiscount, greaterThan(0));
        expect(find.text('Total discount'), findsOneWidget);
        expect(find.text('Item discounts'), findsNothing);
        expect(find.textContaining('Discount ('), findsNothing);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('customer-view-total-discount')),
              )
              .data,
          '−${s.money(s.discounts)}',
        );
        for (final String label in ['Items', 'Subtotal', 'Total to pay']) {
          expect(find.text(label), findsOneWidget);
        }
        // The line's own total on the right, the price before its
        // discount struck through.
        expect(
          tester
              .widget<Text>(
                find.byKey(
                  ValueKey(
                    'customer-view-line-total-${CustomerDisplaySnapshot.lineIdOf({'barcode': 'b-Cake'})}',
                  ),
                ),
              )
              .data,
          '£9.00',
        );
        final Text was = tester.widget<Text>(
          find.byKey(
            ValueKey(
              'customer-view-line-was-${CustomerDisplaySnapshot.lineIdOf({'barcode': 'b-Cake'})}',
            ),
          ),
        );
        expect(was.data, '£10.00');
        expect(was.style!.decoration, TextDecoration.lineThrough);
        expect(
          find.byKey(
            ValueKey(
              'customer-view-line-was-${CustomerDisplaySnapshot.lineIdOf({'barcode': 'b-Tea'})}',
            ),
          ),
          findsNothing,
        );
        await done(tester);
      });

      testWidgets('the line just scanned or changed is marked', (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        hub.publishCart();
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pump();
        String? markOn() {
          final Finder mark = find.byKey(
            const ValueKey('customer-view-line-mark'),
          );
          if (mark.evaluate().isEmpty) return null;
          final Finder row = find.ancestor(
            of: mark,
            matching: find.byType(AnimatedContainer),
          );
          final String label = tester
              .widget<Text>(
                find.descendant(of: mark, matching: find.byType(Text)),
              )
              .data!;
          final String name = tester
              .widgetList<Text>(
                find.descendant(of: row.first, matching: find.byType(Text)),
              )
              .first
              .data!;
          return '$name:$label';
        }

        Cart.cart.add(product('Tea', price: 2));
        hub.publishCart();
        await tester.pumpAndSettle();
        expect(markOn(), 'Tea:Added');

        Cart.cart.add(product('Cake', price: 3));
        hub.publishCart();
        await tester.pumpAndSettle();
        expect(markOn(), 'Cake:Added');

        (Cart.cart.first as Map)['quantity'] = 3;
        hub.publishCart();
        await tester.pumpAndSettle();
        expect(markOn(), 'Tea:Updated');

        Cart.cart.removeLast();
        hub.publishCart();
        await tester.pumpAndSettle();
        expect(markOn(), isNull);
        await done(tester);
      });

      testWidgets('a long sale scrolls to the newest line; the top fades', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        hub.publishCart();
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pump();
        for (int i = 0; i < 25; i++) {
          Cart.cart.add(product('Item $i', price: 2));
        }
        hub.publishCart();
        await tester.pumpAndSettle();
        Cart.cart.add(product('Last one', price: 5));
        hub.publishCart();
        await tester.pumpAndSettle();
        final Rect last = tester.getRect(find.text('Last one'));
        final Rect list = tester.getRect(
          find.byKey(const ValueKey('customer-view-items')),
        );
        expect(last.top, greaterThanOrEqualTo(list.top));
        expect(last.bottom, lessThanOrEqualTo(list.bottom));
        expect(
          find.byKey(const ValueKey('customer-view-items-fade')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await done(tester);
      });

      testWidgets('payment QR: shown while its method is chosen, gone after '
          'another method or the sale', (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        PaymentMethods.load([
          PaymentMethod.named('Cash'),
          PaymentMethod.named('Card'),
          const PaymentMethod(
            id: 'bkash',
            name: 'bKash',
            qr: 'https://pay.example/shop-123',
          ),
        ], DateTime.utc(2026));
        addTearDown(PaymentMethods.reset);
        final Object panel = Object();
        Cart.cart.add(product('Tea', price: 2.5, quantity: 2));
        hub.publishCart();
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pumpAndSettle();
        final Finder qr = find.byKey(const ValueKey('customer-view-pay-qr'));
        final Finder brand = find.byKey(const ValueKey('customer-view-brand'));
        expect(qr, findsNothing);

        // Card has no QR code.
        hub.selectPayment('Card', owner: panel);
        await tester.pumpAndSettle();
        expect(qr, findsNothing);
        expect(find.text('Corner Shop'), findsOneWidget);

        hub.selectPayment('bKash', owner: panel);
        await tester.pumpAndSettle();
        expect(find.descendant(of: brand, matching: qr), findsOneWidget);
        expect(find.text('Scan to pay with bKash'), findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('customer-view-pay-qr-amount')),
              )
              .data,
          hub.latest.value!.money(hub.latest.value!.grandTotal),
        );
        expect(find.text('Corner Shop'), findsNothing);
        expect(tester.takeException(), isNull);

        // The amount follows the cart.
        Cart.cart.add(product('Cake', price: 4));
        hub.publishCart();
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('customer-view-pay-qr-amount')),
              )
              .data,
          hub.latest.value!.money(hub.latest.value!.grandTotal),
        );

        hub.selectPayment('Cash', owner: panel);
        await tester.pumpAndSettle();
        expect(qr, findsNothing);
        expect(find.text('Corner Shop'), findsOneWidget);

        // Paid: the thank-you screen, then the shop, never the QR code.
        hub.selectPayment('bKash', owner: panel);
        await tester.pumpAndSettle();
        expect(qr, findsOneWidget);
        hub.publishSale({
          'items': List.of(Cart.cart),
          'subtotal': 9.0,
          'discounts': 0.0,
          'tax': 1.8,
          'taxRate': 0.2,
          'grandTotal': 10.8,
          'amountTendered': 10.8,
          'paymentMethod': 'bKash',
          'receiptNumber': 'CS-9',
        });
        Cart.cart.clear();
        hub.clearPayment(panel);
        hub.publishCart();
        await tester.pumpAndSettle();
        expect(find.text('Thank you!'), findsOneWidget);
        expect(qr, findsNothing);
        await tester.pump(CustomerDisplay.thankYouTime);
        await tester.pumpAndSettle();
        expect(qr, findsNothing);
        expect(hub.payMethod, isEmpty);
        await done(tester);
      });

      testWidgets('payment QR on a narrow display sits above the totals', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(412, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        PaymentMethods.load([
          PaymentMethod.named('Cash'),
          const PaymentMethod(id: 'bkash', name: 'bKash', qr: 'bkash:0171'),
        ], DateTime.utc(2026));
        addTearDown(PaymentMethods.reset);
        Cart.cart.add(product('Tea', price: 2.5));
        hub.publishCart();
        hub.selectPayment('bKash', owner: panelOwner);
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('customer-view-brand')), findsNothing);
        final Finder qr = find.byKey(const ValueKey('customer-view-pay-qr'));
        expect(qr, findsOneWidget);
        expect(
          tester.getRect(qr).bottom,
          lessThanOrEqualTo(tester.getRect(find.text('Total to pay')).top),
        );
        expect(tester.takeException(), isNull);
        hub.clearPayment(panelOwner);
        await done(tester);
      });

      for (final Brightness brightness in Brightness.values) {
        for (final Size size in const [
          Size(1920, 1080),
          Size(1280, 800),
          Size(1024, 600),
          Size(800, 480),
          Size(768, 1024),
          Size(600, 960),
          Size(360, 640),
        ]) {
          testWidgets('${brightness.name} ${size.width.toInt()}×'
              '${size.height.toInt()}: sale with a QR code fits', (
            tester,
          ) async {
            await tester.binding.setSurfaceSize(size);
            addTearDown(() => tester.binding.setSurfaceSize(null));
            await hub.saveSettings(
              hub.settings.copyWith(
                welcomeMessage: 'Eid Mubarak. 5% off for all products.',
              ),
            );
            PaymentMethods.load([
              PaymentMethod.named('Cash'),
              const PaymentMethod(id: 'bkash', name: 'bKash', qr: 'bkash:0171'),
            ], DateTime.utc(2026));
            addTearDown(PaymentMethods.reset);
            for (int i = 0; i < 12; i++) {
              Cart.cart.add(
                product(
                  'A rather long product name number $i',
                  price: 1234.5,
                  discountType: i.isEven ? 'percentage' : null,
                  discountValue: i.isEven ? 10 : 0,
                ),
              );
            }
            Cart.cart.add(cartDiscount(5));
            hub.publishCart();
            await tester.pumpWidget(
              MaterialApp(
                theme: brightness == Brightness.dark
                    ? AppTheme.dark()
                    : AppTheme.light(),
                home: CustomerViewScreen(tillId: front.id),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            hub.selectPayment('bKash', owner: panelOwner);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(
              find.byKey(const ValueKey('customer-view-pay-qr')),
              findsOneWidget,
            );
            expect(
              tester.getRect(find.text('Total to pay')).bottom,
              lessThanOrEqualTo(size.height),
            );
            hub.clearPayment(panelOwner);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            await done(tester);
          });
        }
      }

      testWidgets('wide: branding 65%, sale 35%; the till pill at the '
          'right, by close; compact product names', (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        Cart.cart.add(product('Tea', price: 2));
        hub.publishCart();
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pumpAndSettle();
        final Rect brand = tester.getRect(
          find.byKey(const ValueKey('customer-view-brand')),
        );
        expect(brand.width / 1280, closeTo(0.65, 0.01));
        final Rect till = tester.getRect(
          find.byKey(const ValueKey('customer-view-till')),
        );
        final Rect close = tester.getRect(find.byIcon(Icons.close));
        expect(till.left, greaterThan(1280 * 0.8));
        expect(close.left - till.right, lessThan(40));
        final Text name = tester.widget<Text>(
          find.byKey(const ValueKey('customer-view-line-name')),
        );
        expect(name.style!.fontSize, CustomerViewScreen.lineTitleSize);
        expect(CustomerViewScreen.lineTitleSize, lessThanOrEqualTo(16));
        await done(tester);
      });

      testWidgets('below the wide width: one column, nothing cut off', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(880, 700));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        Cart.cart.add(product('Tea', price: 2));
        hub.publishCart();
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('customer-view-brand')), findsNothing);
        expect(tester.takeException(), isNull);
        await done(tester);
      });

      for (final Brightness brightness in Brightness.values) {
        for (final Size size in const [
          Size(1920, 1080),
          Size(1280, 720),
          Size(1024, 600),
          Size(600, 960),
          Size(360, 640),
        ]) {
          testWidgets('${brightness.name} ${size.width.toInt()}×'
              '${size.height.toInt()}: the offer banner is a flat tinted '
              'card, readable, within its width', (tester) async {
            await tester.binding.setSurfaceSize(size);
            addTearDown(() => tester.binding.setSurfaceSize(null));
            await hub.saveSettings(
              hub.settings.copyWith(
                welcomeMessage: 'Eid Mubarak. 5% off for all products.',
              ),
            );
            final ThemeData theme = brightness == Brightness.dark
                ? AppTheme.dark()
                : AppTheme.light();
            hub.publishCart();
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                home: CustomerViewScreen(tillId: front.id),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            final Finder promo = find.byKey(
              const ValueKey('customer-view-promo'),
            );
            expect(promo, findsOneWidget);
            final BoxDecoration card =
                tester.widget<Container>(promo).decoration! as BoxDecoration;
            // No glow, no gradient: a tint and a 1 px border.
            expect(card.boxShadow, isNull);
            expect(card.gradient, isNull);
            expect((card.border! as Border).top.width, 1);
            final double radius =
                (card.borderRadius! as BorderRadius).topLeft.x;
            expect(radius, inInclusiveRange(12, 16));
            final Rect box = tester.getRect(promo);
            expect(box.width, lessThanOrEqualTo(520));
            expect(box.left, greaterThanOrEqualTo(0));
            expect(box.right, lessThanOrEqualTo(size.width));
            // One or two lines (the test font is wide, so phones wrap more).
            if (size.width >= 600) expect(box.height, lessThan(110));

            // Text and icon stand out from the card as it looks on the
            // panel (the tint over the panel colour).
            final Color panel = theme.colorScheme.surface;
            final Color shown = Color.alphaBlend(card.color!, panel);
            double contrast(Color a, Color b) {
              final double la = a.computeLuminance(), lb = b.computeLuminance();
              return (la > lb ? la + 0.05 : lb + 0.05) /
                  (la > lb ? lb + 0.05 : la + 0.05);
            }

            final Text text = tester.widget<Text>(
              find.byKey(const ValueKey('customer-view-promo-text')),
            );
            final Icon icon = tester.widget<Icon>(
              find.byKey(const ValueKey('customer-view-promo-icon')),
            );
            expect(contrast(text.style!.color!, shown), greaterThan(7));
            expect(contrast(icon.color!, shown), greaterThan(3));
            expect(find.text('OFFER'), findsOneWidget);
            await done(tester);
          });
        }
      }

      testWidgets('a QR photo shows as the photo, not a drawn code', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        PaymentMethods.load([
          PaymentMethod.named('Cash'),
          const PaymentMethod(
            id: 'bkash',
            name: 'bKash',
            qrImageId: 'qr-file-1',
            qrImageVersion: 7,
          ),
        ], DateTime.utc(2026));
        addTearDown(PaymentMethods.reset);
        Cart.cart.add(product('Tea', price: 2.5));
        hub.publishCart();
        hub.selectPayment('bKash', owner: panelOwner);
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pump();
        final CustomerDisplaySnapshot s = hub.latest.value!;
        expect(s.payQr, isEmpty);
        expect(s.payQrImage, contains('id=qr-file-1'));
        expect(s.payQrImage, contains('v=7'));
        final CustomerDisplaySnapshot back = CustomerDisplaySnapshot.fromJson(
          s.toJson(),
        )!;
        expect(back.payQrImage, s.payQrImage);
        expect(back.showsPayQr, isTrue);
        expect(find.byKey(const ValueKey('payment-qr-image')), findsOneWidget);
        expect(find.byKey(const ValueKey('payment-qr')), findsNothing);
        expect(find.text('Scan to pay with bKash'), findsOneWidget);
        hub.clearPayment(panelOwner);
        await done(tester);
      });

      testWidgets('wide and short: the welcome branding fits, with the '
          'default description', (tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 420));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await AppData.instance.saveStoreProfile(
          StoreProfileState.current.copyWith(address: ''),
        );
        await hub.saveSettings(
          hub.settings.copyWith(
            welcomeMessage: 'A long welcome message that wraps over lines',
          ),
        );
        hub.publishCart();
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final Finder brand = find.byKey(const ValueKey('customer-view-brand'));
        expect(
          find.descendant(
            of: brand,
            matching: find.text(CustomerViewScreen.defaultDescription),
          ),
          findsOneWidget,
        );
        expect(
          find.text('Your items will appear here as they are scanned.'),
          findsOneWidget,
        );

        // A sale on a short screen: no overflow, "Total to pay" visible.
        await longSale();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(find.text('Total to pay')).bottom,
          lessThanOrEqualTo(420),
        );
        await done(tester);
      });

      testWidgets('narrow phone: no branding panel, items above totals', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await longSale();
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('customer-view-brand')), findsNothing);
        expect(find.text('Item 0'), findsOneWidget);
        expect(
          tester.getRect(find.text('Item 0')).bottom,
          lessThan(tester.getRect(find.text('Total to pay')).top),
        );
        expect(
          tester.getRect(find.text('Total to pay')).bottom,
          lessThanOrEqualTo(844),
        );
        await done(tester);
      });
    });

    testWidgets('Customer View: welcome, live items, thank you, welcome', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await hub.saveSettings(
        hub.settings.copyWith(welcomeMessage: 'Fresh bread daily'),
      );
      // This device is the Front till ("Show on this device"): no code.
      hub.publishCart();
      await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
      await tester.pump();
      expect(find.text('Corner Shop'), findsWidgets);
      expect(find.text('Fresh bread daily'), findsOneWidget);
      expect(find.text('Pair with Front'), findsNothing);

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

      DisplayPairing.instance.stopTill();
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
      // Choosing a till asks it for a code; nothing is paired yet.
      expect(find.text('Pair with Back'), findsOneWidget);
      expect(find.text('Asking Back for a code…'), findsOneWidget);
      expect(hub.settings.isPaired, isFalse);
      // No till answers (the Back till isn't open anywhere).
      await tester.pump(DisplayPairing.answerTimeout);
      await tester.pump();
      expect(find.textContaining("The till didn't answer"), findsOneWidget);
      expect(find.text('Request a new code'), findsOneWidget);
      expect(hub.settings.pairedTillId, '');
      DisplayPairing.instance.stopTill();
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
      // A known till: it is asked for a pairing code.
      expect(find.text('Pair with Front'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(find.text('Pair this customer display'), findsOneWidget);
      DisplayPairing.instance.stopTill();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });

    // -------------------------------------------------------------------------
    // Code-verified pairing
    // -------------------------------------------------------------------------

    final DisplayPairing pairing = DisplayPairing.instance;

    /// Lets messages between the till and the display arrive.
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 30));

    String wrongCodeFor(String code) => code == '000000' ? '111111' : '000000';

    /// Pairs this device (as a display) with the Front till, by its code.
    Future<void> pairWithFront() async {
      pairing.listenAsTill();
      final DisplayPairingSession s = DisplayPairingSession(
        tillId: front.id,
        kind: PairingKind.pair,
        displayName: 'Browser on Windows',
      )..start();
      await settle();
      s.submit(pairing.pending.value!.code);
      await settle();
      expect(s.phase, DisplayPairingPhase.done);
      s.dispose();
    }

    /// [pairWithFront] inside a widget test (fake time).
    Future<void> pairWithFrontIn(WidgetTester tester) async {
      pairing.listenAsTill();
      final DisplayPairingSession s = DisplayPairingSession(
        tillId: front.id,
        kind: PairingKind.pair,
      )..start();
      await tester.pump();
      await tester.pump();
      s.submit(pairing.pending.value!.code);
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(s.phase, DisplayPairingPhase.done);
      s.dispose();
    }

    group('Pair request → till code → code entry', () {
      tearDown(() => DisplayPairing.codeLifetime = const Duration(minutes: 2));

      test('the till makes a one-time code; wrong codes are refused', () async {
        pairing.listenAsTill();
        final DisplayPairingSession s = DisplayPairingSession(
          tillId: front.id,
          kind: PairingKind.pair,
          displayName: 'Browser on Windows',
        )..start();
        expect(s.phase, DisplayPairingPhase.requesting);
        await settle();

        final TillPairingRequest req = pairing.pending.value!;
        expect(req.kind, PairingKind.pair);
        expect(req.tillId, front.id);
        expect(req.displayName, 'Browser on Windows');
        expect(req.code, matches(RegExp(r'^\d{6}$')));
        expect(
          req.expiresAt.difference(DateTime.now()).inSeconds,
          inInclusiveRange(110, 120),
        );
        expect(s.phase, DisplayPairingPhase.enterCode);

        s.submit('12'); // not 6 digits: never sent
        expect(s.error, contains('6-digit'));
        expect(s.phase, DisplayPairingPhase.enterCode);

        s.submit(wrongCodeFor(req.code));
        await settle();
        expect(s.phase, DisplayPairingPhase.enterCode);
        expect(s.failure, PairingFailure.wrongCode);
        expect(s.error, 'Wrong code. 4 tries left.');
        expect(hub.settings.isPaired, isFalse);
        expect(pairing.pending.value, same(req));

        s.submit(req.code);
        await settle();
        expect(s.phase, DisplayPairingPhase.done);
        expect(hub.settings.isPaired, isTrue);
        expect(hub.settings.pairedTillId, front.id);
        expect(pairing.displaysOf(front.id), [hub.displayId]);
        expect(pairing.pending.value, isNull);
        s.dispose();
      });

      test('a second copy of the till closes its alert once another copy '
          'is chosen', () async {
        pairing.listenAsTill();
        final DisplayPairingSession s = DisplayPairingSession(
          tillId: front.id,
          kind: PairingKind.pair,
        )..start();
        await settle();
        final TillPairingRequest req = pairing.pending.value!;
        // The display chose this device: its own claim keeps the alert.
        expect(pairing.pending.value, same(req));

        // The same till open on another device/tab claims the request.
        pairing.send({
          'to': DisplayPairing.tillAddress(front.id),
          'from': DisplayPairing.displayAddress(hub.displayId),
          'type': 'claimed',
          'requestId': req.requestId,
          'tillDevice': 'another-tab',
        });
        await settle();
        expect(pairing.pending.value, isNull);
        s.dispose();
      });

      test('five wrong codes end the request', () async {
        pairing.listenAsTill();
        final DisplayPairingSession s = DisplayPairingSession(
          tillId: front.id,
          kind: PairingKind.pair,
        )..start();
        await settle();
        final String wrong = wrongCodeFor(pairing.pending.value!.code);
        for (int i = 0; i < DisplayPairing.maxAttempts; i++) {
          s.submit(wrong);
          await settle();
        }
        expect(s.phase, DisplayPairingPhase.failed);
        expect(s.failure, PairingFailure.tooManyTries);
        expect(pairing.pending.value, isNull);
        expect(hub.settings.isPaired, isFalse);
        s.dispose();
      });

      test('an expired code is refused; a new code can be requested', () async {
        DisplayPairing.codeLifetime = const Duration(milliseconds: 60);
        pairing.listenAsTill();
        final DisplayPairingSession s = DisplayPairingSession(
          tillId: front.id,
          kind: PairingKind.pair,
        )..start();
        await settle();
        final String oldCode = pairing.pending.value!.code;
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(pairing.pending.value, isNull); // the till's dialog closed
        s.submit(oldCode);
        await settle();
        expect(s.phase, DisplayPairingPhase.failed);
        expect(s.failure, PairingFailure.expired);
        expect(s.error, contains('expired'));
        expect(hub.settings.isPaired, isFalse);

        DisplayPairing.codeLifetime = const Duration(minutes: 2);
        s.start(); // "Request a new code"
        await settle();
        expect(s.phase, DisplayPairingPhase.enterCode);
        s.submit(pairing.pending.value!.code);
        await settle();
        expect(s.phase, DisplayPairingPhase.done);
        s.dispose();
      });

      testWidgets('the till shows the code; Reject turns the display down', (
        tester,
      ) async {
        await tester.pumpWidget(
          app(const TillPairingHost(child: Scaffold(body: Text('Sell')))),
        );
        final DisplayPairingSession s = DisplayPairingSession(
          tillId: front.id,
          kind: PairingKind.pair,
          displayName: 'Browser on Windows',
        )..start();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.text('Secondary screen requesting to pair'),
          findsOneWidget,
        );
        expect(find.text(pairing.pending.value!.code), findsOneWidget);
        expect(find.textContaining('Expires in 1:5'), findsOneWidget);
        expect(find.textContaining('Browser on Windows'), findsOneWidget);
        await tester.tap(find.text('Reject'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('till-pairing-dialog')), findsNothing);
        expect(s.phase, DisplayPairingPhase.failed);
        expect(s.failure, PairingFailure.rejected);
        s.dispose();

        // The right code closes the dialog by itself.
        final DisplayPairingSession s2 = DisplayPairingSession(
          tillId: front.id,
          kind: PairingKind.pair,
        )..start();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('till-pairing-dialog')), findsOne);
        s2.submit(pairing.pending.value!.code);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('till-pairing-dialog')), findsNothing);
        expect(find.text('Customer display paired'), findsOneWidget);
        expect(s2.phase, DisplayPairingPhase.done);
        s2.dispose();
        DisplayPairing.instance.stopTill();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      });

      testWidgets('the display takes the code: wrong, then right, then live', (
        tester,
      ) async {
        pairing.listenAsTill();
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pump();
        await tester.pump();
        expect(find.text('Pair with Front'), findsOneWidget);
        final TillPairingRequest req = pairing.pending.value!;
        // The code is only on the till, never on the display.
        expect(find.text(req.code), findsNothing);

        final Finder field = find.byKey(const ValueKey('pairing-code-field'));
        final Finder pair = find.widgetWithText(FilledButton, 'Pair');
        await tester.enterText(field, wrongCodeFor(req.code));
        await tester.tap(pair);
        await tester.pump();
        await tester.pump();
        expect(find.text('Wrong code. 4 tries left.'), findsOneWidget);
        expect(hub.settings.isPaired, isFalse);

        await tester.enterText(field, req.code);
        await tester.tap(pair);
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(hub.settings.isPaired, isTrue);
        expect(find.textContaining('Waiting for Front'), findsOneWidget);

        // The cart streams straight away.
        Cart.cart.add(product('Tea', price: 2));
        hub.publishCart();
        await tester.pump();
        await tester.pump();
        expect(find.text('Tea'), findsOneWidget);
        expect(find.textContaining('Live'), findsOneWidget);
        DisplayPairing.instance.stopTill();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));
      });
    });

    // -------------------------------------------------------------------------
    // Code-verified unpairing
    // -------------------------------------------------------------------------

    group('Unpair request → till code → unpaired', () {
      test('needs the cashier to approve, then the code', () async {
        await pairWithFront();
        final DisplayPairingSession u = DisplayPairingSession(
          tillId: front.id,
          kind: PairingKind.unpair,
        )..start();
        await settle();
        final TillPairingRequest req = pairing.pending.value!;
        expect(req.kind, PairingKind.unpair);
        expect(req.approved, isFalse);

        u.submit(req.code); // not approved on the till yet
        await settle();
        expect(u.failure, PairingFailure.notApproved);
        expect(hub.settings.isPaired, isTrue);

        pairing.approveUnpair();
        u.submit(wrongCodeFor(req.code));
        await settle();
        expect(u.failure, PairingFailure.wrongCode);
        expect(hub.settings.isPaired, isTrue);

        u.submit(req.code);
        await settle();
        expect(u.phase, DisplayPairingPhase.done);
        expect(hub.settings.isPaired, isFalse);
        expect(hub.settings.pairedTillId, '');
        expect(pairing.displaysOf(front.id), isEmpty);
        expect(pairing.pending.value, isNull);
        u.dispose();
      });

      testWidgets('closing a paired display asks for the unpair code', (
        tester,
      ) async {
        await pairWithFrontIn(tester);
        await tester.pumpWidget(app(const Scaffold(body: Text('root'))));
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .push(
              MaterialPageRoute<void>(
                builder: (_) => CustomerViewScreen(tillId: front.id),
              ),
            );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.textContaining('Waiting for Front'), findsOneWidget);

        await tester.longPress(find.byIcon(Icons.close));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Unpair from Front'), findsOneWidget);
        final TillPairingRequest req = pairing.pending.value!;
        expect(req.kind, PairingKind.unpair);
        await tester.pump();

        final Finder field = find.byKey(const ValueKey('pairing-code-field'));
        final Finder unpair = find.widgetWithText(FilledButton, 'Unpair');
        await tester.enterText(field, req.code);
        await tester.tap(unpair);
        await tester.pump();
        await tester.pump();
        expect(find.textContaining('Approve unpair'), findsOneWidget);
        expect(hub.settings.isPaired, isTrue);

        pairing.approveUnpair();
        await tester.enterText(field, req.code);
        await tester.tap(unpair);
        await tester.pump();
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(hub.settings.isPaired, isFalse);
        expect(find.text('root'), findsOneWidget);
        expect(find.byType(CustomerViewScreen), findsNothing);
        DisplayPairing.instance.stopTill();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));
      });

      testWidgets('force unpair from the till clears a reachable display', (
        tester,
      ) async {
        await pairWithFrontIn(tester);
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pump();
        expect(find.textContaining('Waiting for Front'), findsOneWidget);
        await pairing.forceUnpair(pairing.pairedDisplays.single);
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(
          find.text('Front removed this display. Pair it again to continue.'),
          findsOneWidget,
        );
        expect(hub.settings.isPaired, isFalse);
        expect(pairing.pairedDisplays, isEmpty);
        DisplayPairing.instance.stopTill();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));
      });

      testWidgets(
        'a display removed while offline unpairs on the next update',
        (tester) async {
          // Paired earlier; the till has since removed it (not in its list).
          final DateTime pairedAt = DateTime.now().subtract(
            const Duration(minutes: 5),
          );
          await hub.savePairing(front.id, pairedAt);
          // Removed at the till while this display was off.
          await DisplayPairing.instance.forceUnpair(
            PairedDisplay(
              tillId: front.id,
              displayId: hub.displayId,
              name: '',
              pairedAt: pairedAt,
            ),
          );
          await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
          await tester.pump();
          expect(find.textContaining('Waiting for Front'), findsOneWidget);
          hub.publishCart();
          await tester.pump();
          await tester.pump();
          await tester.pump();
          expect(find.textContaining('removed this display'), findsOneWidget);
          expect(hub.settings.isPaired, isFalse);
          DisplayPairing.instance.stopTill();
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 3));
        },
      );

      testWidgets(
        'another copy of the till with an older list does not unpair it',
        (tester) async {
          // Paired just now with one copy of the till; this copy's list (no
          // displays, never changed since) is older than the pairing.
          await hub.savePairing(front.id, DateTime.now());
          await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
          await tester.pump();
          hub.publishCart();
          await tester.pump();
          await tester.pump();
          await tester.pump();
          expect(find.textContaining('removed this display'), findsNothing);
          expect(hub.settings.isPaired, isTrue);
          DisplayPairing.instance.stopTill();
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 3));
        },
      );
    });

    // -------------------------------------------------------------------------
    // Store logo
    // -------------------------------------------------------------------------

    group('Store logo from the Google photo', () {
      const String photo = 'https://lh3.googleusercontent.com/a/owner-photo';
      setUp(StoreLogo.debugClearFailures);

      test('sign-in saves the Google photo; a custom logo wins', () async {
        expect(StoreProfileState.current.logoUrl, '');
        await AppFlow.instance.syncGooglePhoto(photo);
        expect(StoreProfileState.current.googlePhotoUrl, photo);
        expect(StoreProfileState.current.logoUrl, photo);

        await AppData.instance.saveStoreProfile(
          StoreProfileState.current.copyWith(
            customLogoUrl: 'https://shop.example/logo.png',
          ),
        );
        await AppFlow.instance.syncGooglePhoto('$photo-new');
        expect(StoreProfileState.current.googlePhotoUrl, '$photo-new');
        expect(
          StoreProfileState.current.logoUrl,
          'https://shop.example/logo.png',
        );
        // Kept with the profile.
        final StoreProfile again = StoreProfile.fromJson(
          StoreProfileState.current.toJson(),
        );
        expect(again.googlePhotoUrl, '$photo-new');
        expect(again.customLogoUrl, 'https://shop.example/logo.png');
        expect(StoreProfileState.current.withGooglePhoto(null), isNull);
        expect(StoreProfileState.current.withGooglePhoto('$photo-new'), isNull);
      });

      test('the till sends the logo to its displays', () async {
        await AppData.instance.applyRemoteProfile(
          StoreProfileState.current.copyWith(googlePhotoUrl: photo),
        );
        Cart.cart.add(product('Tea', price: 2));
        hub.publishCart();
        expect(hub.latest.value!.logoUrl, photo);
        expect(
          CustomerDisplaySnapshot.fromJson(hub.latest.value!.toJson())!.logoUrl,
          photo,
        );
      });

      testWidgets('no logo, demo or offline: initials instead of an image', (
        tester,
      ) async {
        Widget logo(String url) => app(
          Scaffold(
            body: StoreLogo(url: url, storeName: 'Corner Shop', size: 48),
          ),
        );
        // No logo saved (signed out, or none yet).
        await tester.pumpWidget(logo(''));
        expect(find.byKey(const ValueKey('store-logo-fallback')), findsOne);
        expect(find.text('CS'), findsOneWidget);
        expect(find.byType(Image), findsNothing);

        // Not a web address: never loaded.
        await tester.pumpWidget(logo('file:///etc/passwd'));
        expect(find.byType(Image), findsNothing);

        // A photo that can't load (offline; tests have no network): the
        // initials show while loading and stay after the failure.
        await tester.pumpWidget(logo(photo));
        expect(find.byKey(const ValueKey('store-logo-image')), findsOne);
        expect(find.text('CS'), findsOneWidget);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pump();
        expect(find.text('CS'), findsOneWidget);
        expect(StoreLogo.debugHasFailed(photo), isTrue);
        // Not asked for again this session.
        await tester.pumpWidget(logo(photo));
        expect(find.byType(Image), findsNothing);

        // The demo has no logo even when a photo is saved.
        await AppData.instance.useAccount(AppData.demoNamespace);
        StoreLogo.debugClearFailures();
        await AppData.instance.applyRemoteProfile(
          StoreProfileState.current.copyWith(googlePhotoUrl: photo),
        );
        await tester.pumpWidget(
          app(Scaffold(body: StoreLogo.current(size: 48))),
        );
        expect(find.byType(Image), findsNothing);
        expect(
          find.byKey(const ValueKey('store-logo-fallback')),
          findsOneWidget,
        );
        await AppFlow.instance.syncGooglePhoto('$photo-2');
        expect(StoreProfileState.current.googlePhotoUrl, photo); // unchanged
      });

      testWidgets('the Customer View shows the store logo', (tester) async {
        await AppData.instance.applyRemoteProfile(
          StoreProfileState.current.copyWith(googlePhotoUrl: photo),
        );
        hub.publishCart();
        await tester.pumpWidget(app(CustomerViewScreen(tillId: front.id)));
        await tester.pump();
        final Iterable<StoreLogo> logos = tester.widgetList<StoreLogo>(
          find.byType(StoreLogo),
        );
        // The welcome screen (the top bar has no logo).
        expect(logos.length, 1);
        expect(logos.every((l) => l.url == photo), isTrue);
        DisplayPairing.instance.stopTill();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));
      });
    });

    // -------------------------------------------------------------------------
    // The till's alert on every screen; the Profile switch; start-up
    // -------------------------------------------------------------------------

    /// The app as it is built: the till's pairing host above the navigator.
    Widget rootApp(Widget home) {
      final GlobalKey<NavigatorState> nav = GlobalKey<NavigatorState>();
      return MaterialApp(
        theme: AppTheme.light(),
        navigatorKey: nav,
        builder: (context, child) =>
            TillPairingHost(navigatorKey: nav, child: child!),
        onGenerateRoute: (settings) {
          final Uri? uri = Uri.tryParse(settings.name ?? '');
          if (uri?.path != AppRoutes.customerView) return null;
          return MaterialPageRoute<void>(
            settings: settings,
            builder: (_) =>
                CustomerViewScreen(tillId: uri!.queryParameters['tillId']),
          );
        },
        home: home,
      );
    }

    group('Till alert on every main screen', () {
      testWidgets('History, Cash, Products and Profile all get the code', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(900, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(rootApp(const BottomNavBar()));
        await tester.pump(const Duration(milliseconds: 500));
        // The listener sits above the tabs, not in the Sell screen.
        expect(DisplayPairing.instance.answeringAsTill, isTrue);

        for (final String tab in ['History', 'Cash', 'Products', 'Profile']) {
          await tester.tap(find.text(tab).last);
          await tester.pump(const Duration(milliseconds: 500));
          final DisplayPairingSession s = DisplayPairingSession(
            tillId: front.id,
            kind: PairingKind.pair,
            displayName: 'Tablet',
          )..start();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(
            find.text('Secondary screen requesting to pair'),
            findsOneWidget,
            reason: 'alert on $tab',
          );
          final String code = DisplayPairing.instance.pending.value!.code;
          expect(find.text(code), findsOneWidget, reason: 'code on $tab');
          expect(find.textContaining('Expires in'), findsOneWidget);
          await tester.tap(find.text('Reject'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(
            find.byKey(const ValueKey('till-pairing-dialog')),
            findsNothing,
          );
          expect(s.failure, PairingFailure.rejected);
          s.dispose();
        }
        DisplayPairing.instance.stopTill();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      });

      test('the till keeps listening when its tills arrive late', () async {
        // Like a reload: the store profile (with its tills) comes after the
        // listener started, without the active till changing.
        await AppData.instance.applyRemoteProfile(
          StoreProfileState.current.copyWith(tills: const []),
        );
        DisplayPairing.instance.listenAsTill();
        expect(DisplayPairing.instance.answeringAsTill, isFalse);
        await AppData.instance.applyRemoteProfile(
          StoreProfileState.current.copyWith(tills: [front, back]),
        );
        expect(DisplayPairing.instance.answeringAsTill, isTrue);
        final DisplayPairingSession s = DisplayPairingSession(
          tillId: front.id,
          kind: PairingKind.pair,
        )..start();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(DisplayPairing.instance.pending.value, isNotNull);
        expect(s.phase, DisplayPairingPhase.enterCode);
        s.dispose();
      });

      test(
        'a till ignores its own app run asking it (another tab answers)',
        () async {
          DisplayPairing.debugAnswerOwnRequests = false;
          DisplayPairing.instance.listenAsTill();
          final DisplayPairingSession s = DisplayPairingSession(
            tillId: front.id,
            kind: PairingKind.pair,
          )..start();
          await Future<void>.delayed(const Duration(milliseconds: 30));
          expect(DisplayPairing.instance.pending.value, isNull);
          expect(s.phase, DisplayPairingPhase.requesting);
          s.dispose();
        },
      );

      test('a till tab that becomes a display stops sending carts', () async {
        DisplayPairing.debugAnswerOwnRequests = false;
        Cart.cart.add(product('Tea', price: 2));
        hub.publishCart(); // this tab was used as the till first
        final CustomerDisplaySnapshot? before = hub.latest.value;
        expect(before, isNotNull);
        // Pairing this screen must not send its own cart (which would not
        // list it as a display, so it would unpair itself straight away).
        await hub.savePairing(front.id, DateTime.now());
        expect(identical(hub.latest.value, before), isTrue);
        DisplayPairing.instance.suspendTill(); // the Customer View is open
        expect(DisplayPairing.instance.showingAsDisplay, isTrue);
        Cart.cart.add(product('Cake', price: 3));
        hub.publishCart();
        expect(identical(hub.latest.value, before), isTrue);
        DisplayPairing.instance.resumeTill();
        hub.publishCart();
        expect(hub.latest.value!.lines, hasLength(2));
      });
    });

    group('Profile: "Make this screen Customer display"', () {
      Widget profileCard() => rootApp(
        const Scaffold(
          body: SingleChildScrollView(child: CustomerDisplayCard()),
        ),
      );

      testWidgets('shows only the welcome message and the switch', (
        tester,
      ) async {
        await tester.pumpWidget(profileCard());
        expect(find.text('Welcome message'), findsOneWidget);
        expect(find.text('Make this screen Customer display'), findsOneWidget);
        expect(find.byType(Switch), findsOneWidget);
        expect(find.textContaining('Open in new tab'), findsNothing);
        expect(find.textContaining('Copy'), findsNothing);
        expect(find.textContaining('Force unpair'), findsNothing);
        DisplayPairing.instance.stopTill();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));
      });

      testWidgets('on: choose a till, enter its code, open the Customer View', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(1000, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(profileCard());
        await tester.tap(find.byKey(const ValueKey('customer-display-toggle')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        // The till list.
        expect(
          find.byKey(const ValueKey('customer-display-till-picker')),
          findsOneWidget,
        );
        expect(find.text('Front'), findsOneWidget);
        expect(find.text('Back'), findsOneWidget);
        await tester.tap(find.text('Front'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));

        // This screen asks for the code; the till shows it.
        expect(find.text('Pair with Front'), findsOneWidget);
        expect(
          find.text('Secondary screen requesting to pair'),
          findsOneWidget,
        );
        final String code = DisplayPairing.instance.pending.value!.code;
        expect(find.text(code), findsOneWidget);
        expect(hub.settings.isPaired, isFalse);

        await tester.enterText(
          find.byKey(const ValueKey('pairing-code-field')),
          code,
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        for (int i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(hub.settings.isPaired, isTrue);
        expect(hub.settings.pairedTillId, front.id);
        expect(find.text('Secondary screen requesting to pair'), findsNothing);
        // This screen is the customer display now.
        expect(find.byType(CustomerViewScreen), findsOneWidget);
        expect(find.byType(CustomerDisplayCard), findsNothing);
        expect(readTabRole(), CustomerDisplay.tabRoleDisplay);
        DisplayPairing.instance.stopTill();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));
      });

      testWidgets('off: the till approves and the unpair code is entered', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(1000, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(profileCard());
        await pairWithFrontIn(tester);
        await tester.pump();
        final Switch toggle = tester.widget(find.byType(Switch));
        expect(toggle.value, isTrue);
        expect(find.textContaining('Showing "Front"'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('customer-display-toggle')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Unpair from Front'), findsOneWidget);
        expect(find.text('Customer display wants to unpair'), findsOneWidget);
        await tester.tap(find.text('Approve unpair'));
        await tester.pump();
        final String code = DisplayPairing.instance.pending.value!.code;
        expect(find.text(code), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('pairing-code-field')),
          code,
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        for (int i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(hub.settings.isPaired, isFalse);
        expect(find.text('Customer display wants to unpair'), findsNothing);
        // Back to a normal till screen.
        expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
        expect(readTabRole(), CustomerDisplay.tabRoleTill);
        DisplayPairing.instance.stopTill();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      });
    });

    group('Start-up opens the Customer View on a paired display', () {
      test(
        'restart or the site address goes straight to the Customer View',
        () async {
          // Not paired: the normal Sell screen.
          expect(
            SplashScreen.routeAfterStart(AppRoutes.home, null),
            AppRoutes.home,
          );

          await hub.savePairing(front.id, DateTime.now());
          final String cv = SplashScreen.routeAfterStart(AppRoutes.home, null);
          expect(Uri.parse(cv).path, AppRoutes.customerView);
          expect(Uri.parse(cv).queryParameters['tillId'], front.id);

          // A reload of the display tab too.
          hub.markTabAs(CustomerDisplay.tabRoleDisplay);
          expect(SplashScreen.routeAfterStart(AppRoutes.home, null), cv);

          // Sign-in and setup are never skipped; a deep link still wins.
          expect(
            SplashScreen.routeAfterStart(AppRoutes.login, null),
            AppRoutes.login,
          );
          expect(
            SplashScreen.routeAfterStart(
              AppRoutes.home,
              '/customer-view?tillId=x',
            ),
            '/customer-view?tillId=x',
          );
        },
      );

      test('a browser tab used as the till stays the till', () async {
        await hub.savePairing(front.id, DateTime.now());
        hub.markTabAs(CustomerDisplay.tabRoleTill);
        expect(
          SplashScreen.routeAfterStart(AppRoutes.home, null),
          AppRoutes.home,
        );
      });

      test('a pairing to a removed till does not trap the screen', () async {
        await hub.savePairing('gone-till', DateTime.now());
        expect(
          SplashScreen.routeAfterStart(AppRoutes.home, null),
          AppRoutes.home,
        );
      });

      testWidgets('the paired Customer View opens live after a restart', (
        tester,
      ) async {
        await hub.savePairing(front.id, DateTime.now());
        // A restart: nothing from the last run, the pairing is kept.
        hub.debugReset();
        final String route = SplashScreen.routeAfterStart(AppRoutes.home, null);
        await tester.pumpWidget(rootApp(const Scaffold(body: Text('splash'))));
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .pushNamedAndRemoveUntil(route, (_) => false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(CustomerViewScreen), findsOneWidget);
        expect(find.textContaining('Waiting for Front'), findsOneWidget);
        // No pairing prompt: it is already paired.
        expect(find.text('Pair with Front'), findsNothing);
        DisplayPairing.instance.stopTill();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));
      });
    });
  });
}
