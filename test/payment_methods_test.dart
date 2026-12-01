import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/payments/payment_methods_bar.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/storage/shop_store.dart';
import 'package:shopkeeper/storage/sqlite_shop_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/cart_summary_card.dart';
import 'package:shopkeeper/widgets/receipt_view.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

List<String> names() => [for (final m in PaymentMethods.all) m.name];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    ShopStore.instance = SqliteShopStore(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    await AppData.instance.closeAccount();
  });

  tearDown(() async {
    await CloudSync.instance.stop();
    CloudSync.instance.debugFirestore = null;
    CloudSync.instance.debugUser = null;
    AppData.instance.disposeForTest();
  });

  group('Editing', () {
    test('a new store starts with Cash and Card', () {
      expect(PaymentMethods.methods, ['Cash', 'Card']);
      expect(PaymentMethods.updatedAt, PaymentMethods.unsetStamp);
    });

    test('add, rename, turn off and delete', () {
      PaymentMethods.add('Contactless');
      expect(PaymentMethods.methods, ['Cash', 'Card', 'Contactless']);
      expect(PaymentMethods.updatedAt, isNot(PaymentMethods.unsetStamp));

      PaymentMethods.rename('contactless', 'Tap to pay');
      PaymentMethods.setEnabled('card', false);
      expect(PaymentMethods.methods, ['Cash', 'Tap to pay']);
      expect(names(), contains('Card'), reason: 'turned off, not deleted');

      PaymentMethods.remove('card');
      expect(names(), ['Cash', 'Tap to pay']);
    });

    test('duplicates are refused; a turned-off method is turned on again', () {
      expect(() => PaymentMethods.add('cash'), throwsA(isA<PaymentMethodException>()));
      expect(() => PaymentMethods.add('  '), throwsA(isA<PaymentMethodException>()));
      PaymentMethods.setEnabled('card', false);
      PaymentMethods.add('Card');
      expect(PaymentMethods.methods, ['Cash', 'Card']);
      expect(names(), hasLength(2));
    });

    test('at least one method stays on for checkout', () {
      PaymentMethods.setEnabled('card', false);
      expect(
        () => PaymentMethods.setEnabled('cash', false),
        throwsA(isA<PaymentMethodException>()),
      );
      expect(
        () => PaymentMethods.remove('cash'),
        throwsA(isA<PaymentMethodException>()),
      );
      expect(PaymentMethods.methods, ['Cash']);
    });

    test('the list survives encode/decode', () {
      PaymentMethods.add('Mobile Wallet');
      PaymentMethods.setEnabled('card', false);
      final (List<PaymentMethod>, DateTime)? back = PaymentMethods.decode(
        PaymentMethods.encode(),
      );
      expect(back!.$1, PaymentMethods.all);
      expect(back.$2, PaymentMethods.updatedAt);
    });
  });

  group('Saved with the store', () {
    test('edits are saved and reload with the store', () async {
      await AppData.instance.useAccount('pm-store');
      PaymentMethods.add('Cheque');
      await AppData.instance.saveNow();

      await AppData.instance.closeAccount();
      expect(PaymentMethods.methods, PaymentMethods.starter);
      await AppData.instance.useAccount('pm-store');
      expect(PaymentMethods.methods, ['Cash', 'Card', 'Cheque']);
    });

    test('an older store starts with the methods its sales used', () async {
      await AppData.instance.useAccount('pm-old');
      History.historyNotifier.value = [
        {'id': 's1', 'completedAt': DateTime(2026, 1, 1), 'paymentMethod': 'bKash'},
      ];
      await AppData.instance.saveNow();
      // Drop the saved list, as an older version never saved one.
      await ShopStore.instance.apply(
        'pm-old',
        StoreChanges()..meta[AppData.paymentMethodsMetaKey] = '',
      );
      await AppData.instance.closeAccount();

      await AppData.instance.useAccount('pm-old');
      expect(PaymentMethods.methods, ['Cash', 'Card', 'bKash']);
      expect(PaymentMethods.updatedAt, PaymentMethods.unsetStamp);
    });
  });

  group('Synced through the store database', () {
    late FakeFirebaseFirestore storeDb;
    const String storeUid = 'store-user';

    Future<void> device(String ns) async {
      await CloudSync.instance.stop();
      SharedPreferences.setMockInitialValues({});
      LocalStore.instance.debugReset();
      await LocalStore.instance.init();
      await AppData.instance.closeAccount();
      await AppData.instance.useAccount(ns);
      await CloudSync.instance.syncAfterSignIn(
        CloudSync.instance.debugUser!,
        namespace: ns,
      );
      await pumpEventQueue();
    }

    Future<String?> cloudJson() async => (await storeDb
            .collection('users')
            .doc(storeUid)
            .collection('settings')
            .doc('paymentMethods')
            .get())
        .data()?['json']
        ?.toString();

    setUp(() {
      storeDb = FakeFirebaseFirestore();
      CloudSync.instance.debugFirestore = storeDb;
      CloudSync.instance.debugUser = MockUser(uid: storeUid);
    });

    test('a change on one till reaches the others', () async {
      await device('till-a');
      PaymentMethods.add('Contactless');
      await AppData.instance.saveNow();
      await CloudSync.instance.push();
      await pumpEventQueue();
      expect(await cloudJson(), contains('"Contactless"'));

      // Another device of the same store, never edited: takes the list.
      await device('till-b');
      expect(PaymentMethods.methods, ['Cash', 'Card', 'Contactless']);

      // Live: till A turns Card off; till B sees it without restarting.
      final String newer = PaymentMethods.encode([
        PaymentMethod.named('Cash'),
        PaymentMethod.named('Card', enabled: false),
        PaymentMethod.named('Contactless'),
      ], DateTime.now().toUtc().add(const Duration(minutes: 1)));
      await storeDb
          .collection('users')
          .doc(storeUid)
          .collection('settings')
          .doc('paymentMethods')
          .set({'json': newer, 'serverUpdatedAt': DateTime.now()});
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(PaymentMethods.methods, ['Cash', 'Contactless']);
    });

    test('an older list in the cloud never replaces a newer edit', () async {
      await storeDb
          .collection('users')
          .doc(storeUid)
          .collection('settings')
          .doc('paymentMethods')
          .set({
            'json': PaymentMethods.encode([
              PaymentMethod.named('Cash'),
            ], DateTime.utc(2020)),
          });
      await AppData.instance.useAccount('till-c');
      PaymentMethods.add('Gift Voucher'); // edited now: newer than 2020
      await CloudSync.instance.syncAfterSignIn(
        CloudSync.instance.debugUser!,
        namespace: 'till-c',
      );
      await pumpEventQueue();
      expect(PaymentMethods.methods, contains('Gift Voucher'));
      expect(await cloudJson(), contains('"Gift Voucher"'));
    });
  });

  group('Screens', () {
    Future<void> pump(
      WidgetTester tester,
      Widget child, {
      double width = 420,
    }) async {
      tester.view.physicalSize = Size(width, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Profile: methods are a horizontal row with "Add new method"', (
      tester,
    ) async {
      // Wide enough for the test font (every letter is a full square).
      await pump(tester, const PaymentMethodsBar(), width: 900);
      final Offset cash = tester.getCenter(
        find.byKey(const ValueKey('method-cash')),
      );
      final Offset card = tester.getCenter(
        find.byKey(const ValueKey('method-card')),
      );
      final Offset add = tester.getCenter(
        find.byKey(const ValueKey('add-payment-method')),
      );
      // Side by side on one line, "Add new method" at the end.
      expect(card.dy, cash.dy);
      expect(card.dx, greaterThan(cash.dx));
      expect(add.dy, cash.dy);
      expect(add.dx, greaterThan(card.dx));
    });

    testWidgets('Profile: "Add new method" lists choices in a column with '
        'icons', (tester) async {
      await pump(tester, const PaymentMethodsBar());
      await tester.tap(find.text('Add new method'));
      await tester.pumpAndSettle();

      // One row per choice, stacked vertically, each with its icon.
      final List<double> ys = [
        for (final String preset in ['Contactless', 'Bank Transfer', 'Mobile Wallet'])
          tester.getCenter(find.byKey(ValueKey('preset-$preset'))).dy,
      ];
      expect(ys[1], greaterThan(ys[0]));
      expect(ys[2], greaterThan(ys[1]));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('preset-Contactless')),
          matching: find.byIcon(Icons.contactless_outlined),
        ),
        findsOneWidget,
      );
      // Methods the store already has are marked, not offered twice.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('preset-Cash')),
          matching: find.text('Already added'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('preset-Contactless')));
      await tester.pumpAndSettle();
      expect(PaymentMethods.methods, ['Cash', 'Card', 'Contactless']);
      // The row updates straight away.
      expect(find.byKey(const ValueKey('method-contactless')), findsOneWidget);

      // Any other name.
      await tester.tap(find.text('Add new method'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Store credit');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Add'));
      await tester.pumpAndSettle();
      expect(PaymentMethods.methods, contains('Store credit'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Profile: tap a method to turn it off; the last one stays on', (
      tester,
    ) async {
      await pump(tester, const PaymentMethodsBar());
      await tester.tap(find.byKey(const ValueKey('method-card')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn off at checkout'));
      await tester.pumpAndSettle();
      expect(PaymentMethods.methods, ['Cash']);
      expect(find.byKey(const ValueKey('method-card')), findsOneWidget,
          reason: 'turned off, still listed');

      await tester.tap(find.byKey(const ValueKey('method-cash')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn off at checkout'));
      await tester.pumpAndSettle();
      expect(
        find.text('Keep at least one payment method turned on for checkout.'),
        findsOneWidget,
      );
      expect(PaymentMethods.methods, ['Cash']);

      // A turned-off method can be added again: it is turned back on.
      await tester.tap(find.text('Add new method'));
      await tester.pumpAndSettle();
      expect(find.text('Off: turn on'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('preset-Card')));
      await tester.pumpAndSettle();
      expect(PaymentMethods.methods, ['Cash', 'Card']);
      expect(PaymentMethods.all, hasLength(2), reason: 'no duplicate');
    });

    testWidgets('Checkout offers only the methods that are on, live', (
      tester,
    ) async {
      String? paidWith;
      PaymentMethods.add('Mobile Wallet');
      PaymentMethods.setEnabled('card', false);
      await pump(
        tester,
        CartSummaryCard(
          subtotal: 10,
          discounts: 0,
          tax: 0,
          grandTotal: 10,
          onCompleteSale: (_, method) => paidWith = method,
        ),
      );
      expect(find.widgetWithText(ChoiceChip, 'Cash'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'Mobile Wallet'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'Card'), findsNothing);

      // Turned on in Profile (or on another till): shows up straight away.
      PaymentMethods.setEnabled('card', true);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ChoiceChip, 'Card'), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Mobile Wallet'));
      await tester.pumpAndSettle();
      // The chosen method is what the sale records.
      final Finder complete = find.text('Print Receipt & Complete Sale');
      await tester.ensureVisible(complete);
      await tester.tap(complete);
      await tester.pumpAndSettle();
      expect(paidWith, 'Mobile Wallet');
    });

    testWidgets('the method used is on every receipt', (tester) async {
      final ReceiptData data = ReceiptData.fromSale(
        {
          'receiptNumber': 'R-1',
          'completedAt': DateTime(2026, 12, 1, 9),
          'items': [
            {'name': 'Tea', 'price': 2.0, 'quantity': 1},
          ],
          'subtotal': 2.0,
          'tax': 0.0,
          'grandTotal': 2.0,
          'paymentMethod': 'Mobile Wallet',
        },
        profile: const StoreProfile(name: 'Shop'),
        currencySymbol: '£',
      );
      expect(data.payment.first.value, 'Mobile Wallet');
      // Thermal printout.
      expect(
        String.fromCharCodes(buildEscPosReceipt(data, PaperWidth.mm80)),
        contains('Mobile Wallet'),
      );
      // On screen.
      await pump(tester, ReceiptView(data: data));
      expect(find.text('Mobile Wallet'), findsOneWidget);
    });
  });
}
