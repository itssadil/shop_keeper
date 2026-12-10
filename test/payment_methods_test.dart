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

      // Built in: turned off, never deleted.
      expect(
        () => PaymentMethods.remove('card'),
        throwsA(isA<PaymentMethodException>()),
      );
      expect(names(), ['Cash', 'Card', 'Tap to pay']);
      // A custom name (renamed from a preset) can be deleted.
      PaymentMethods.remove('contactless');
      expect(names(), ['Cash', 'Card']);
    });

    test('duplicates are refused; a turned-off method is turned on again', () {
      expect(
        () => PaymentMethods.add('cash'),
        throwsA(isA<PaymentMethodException>()),
      );
      expect(
        () => PaymentMethods.add('  '),
        throwsA(isA<PaymentMethodException>()),
      );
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

    test('a picker selection is applied in one change', () {
      PaymentMethods.setEnabled('card', false);
      final DateTime before = PaymentMethods.updatedAt;
      PaymentMethods.applySelection(['Cash', 'card', 'Cheque', 'CHEQUE']);
      // Card back on (same entry), Cheque added once.
      expect(PaymentMethods.methods, ['Cash', 'Card', 'Cheque']);
      expect(PaymentMethods.all, hasLength(3));
      expect(PaymentMethods.updatedAt.isAfter(before), isTrue);

      // Leaving one out turns it off (kept for later).
      PaymentMethods.applySelection(['Cheque']);
      expect(PaymentMethods.methods, ['Cheque']);
      expect(PaymentMethods.all, hasLength(3));

      expect(
        () => PaymentMethods.applySelection(const []),
        throwsA(isA<PaymentMethodException>()),
      );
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

    test('the retired Gift Voucher method is dropped from saved lists', () {
      final String saved = PaymentMethods.encode([
        PaymentMethod.named('Cash'),
        PaymentMethod.named('Gift Voucher'),
        PaymentMethod.named('Card'),
      ], DateTime.utc(2026, 1, 1));
      final (List<PaymentMethod>, DateTime)? back = PaymentMethods.decode(
        saved,
      );
      expect([for (final m in back!.$1) m.name], ['Cash', 'Card']);
      // Only the retired one: the store falls back to the starter list.
      expect(
        PaymentMethods.decode(
          PaymentMethods.encode([PaymentMethod.named('Gift Voucher')]),
        ),
        isNull,
      );
      // However a list is loaded (e.g. rebuilt from old sales), it's gone.
      PaymentMethods.load(
        PaymentMethods.starterList(const ['Gift Voucher', 'Cheque']),
        PaymentMethods.unsetStamp,
      );
      expect(PaymentMethods.methods, ['Cash', 'Card', 'Cheque']);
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
        {
          'id': 's1',
          'completedAt': DateTime(2026, 1, 1),
          'paymentMethod': 'bKash',
        },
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

    Future<String?> cloudJson() async =>
        (await storeDb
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
      PaymentMethods.add('PayPal'); // edited now: newer than 2020
      await CloudSync.instance.syncAfterSignIn(
        CloudSync.instance.debugUser!,
        namespace: 'till-c',
      );
      await pumpEventQueue();
      expect(PaymentMethods.methods, contains('PayPal'));
      expect(await cloudJson(), contains('"PayPal"'));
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

    Future<void> openPicker(WidgetTester tester) async {
      await tester.tap(find.text('Add new method'));
      await tester.pumpAndSettle();
    }

    Future<void> tapChoice(WidgetTester tester, String name) async {
      final Finder cell = find.byKey(ValueKey('choice-$name'));
      await tester.ensureVisible(cell);
      await tester.tap(cell);
      await tester.pump();
    }

    bool shownSelected(WidgetTester tester, String name) => find
        .descendant(
          of: find.byKey(ValueKey('choice-$name')),
          matching: find.byIcon(Icons.check_circle_rounded),
        )
        .evaluate()
        .isNotEmpty;

    String summary(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const ValueKey('selected-summary')))
        .data!;

    testWidgets('Picker: choices in a 2-column grid, icon above label', (
      tester,
    ) async {
      await pump(tester, const PaymentMethodsBar());
      await openPicker(tester);

      Offset at(String name) =>
          tester.getCenter(find.byKey(ValueKey('choice-$name')));
      // Row 1: Cash | Card, row 2: Contactless | Bank Transfer.
      expect(at('Card').dy, at('Cash').dy);
      expect(at('Card').dx, greaterThan(at('Cash').dx));
      expect(at('Contactless').dx, at('Cash').dx);
      expect(at('Contactless').dy, greaterThan(at('Cash').dy));
      expect(at('Bank Transfer').dx, at('Card').dx);
      expect(at('Bank Transfer').dy, at('Contactless').dy);

      // In each cell the icon sits above the label.
      final Finder cell = find.byKey(const ValueKey('choice-Contactless'));
      final double iconY = tester
          .getCenter(
            find.descendant(
              of: cell,
              matching: find.byIcon(Icons.contactless_outlined),
            ),
          )
          .dy;
      final double labelY = tester
          .getCenter(
            find.descendant(of: cell, matching: find.text('Contactless')),
          )
          .dy;
      expect(iconY, lessThan(labelY));

      // The custom option is tucked away until asked for.
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Other method'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Picker: select several, see them, apply only on Save', (
      tester,
    ) async {
      await pump(tester, const PaymentMethodsBar());
      await openPicker(tester);

      // The store's methods that are on start selected.
      expect(summary(tester), 'Cash, Card');
      expect(shownSelected(tester, 'Cash'), isTrue);
      expect(shownSelected(tester, 'Contactless'), isFalse);

      await tapChoice(tester, 'Contactless');
      await tapChoice(tester, 'Mobile Wallet');
      expect(find.text('Add new method'), findsWidgets, reason: 'still open');
      expect(summary(tester), 'Cash, Card, Contactless, Mobile Wallet');
      expect(find.text('Selected (4)'), findsOneWidget);
      expect(shownSelected(tester, 'Contactless'), isTrue);
      expect(shownSelected(tester, 'Mobile Wallet'), isTrue);
      // Nothing is applied before Save.
      expect(PaymentMethods.methods, ['Cash', 'Card']);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await tester.pumpAndSettle();
      expect(PaymentMethods.methods, [
        'Cash',
        'Card',
        'Contactless',
        'Mobile Wallet',
      ]);
      // The chip row shows them straight away.
      expect(find.byKey(const ValueKey('method-contactless')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('method-mobile-wallet')),
        findsOneWidget,
      );
    });

    testWidgets('Picker: Cancel changes nothing', (tester) async {
      await pump(tester, const PaymentMethodsBar());
      await openPicker(tester);
      await tapChoice(tester, 'Cheque');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(PaymentMethods.methods, ['Cash', 'Card']);
      expect(PaymentMethods.updatedAt, PaymentMethods.unsetStamp);
    });

    testWidgets('Picker: a turned-off method is turned back on, not added '
        'twice', (tester) async {
      PaymentMethods.setEnabled('card', false);
      await pump(tester, const PaymentMethodsBar());
      await openPicker(tester);
      expect(shownSelected(tester, 'Card'), isFalse);

      await tapChoice(tester, 'Card');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('choice-Card')),
          matching: find.text('Turns back on'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await tester.pumpAndSettle();
      expect(PaymentMethods.methods, ['Cash', 'Card']);
      expect(PaymentMethods.all, hasLength(2));
    });

    testWidgets('Picker: at least one method must stay selected', (
      tester,
    ) async {
      await pump(tester, const PaymentMethodsBar());
      await openPicker(tester);
      await tapChoice(tester, 'Cash');
      await tapChoice(tester, 'Card');
      expect(summary(tester), 'None: select at least one');
      final ElevatedButton save = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Save'),
      );
      expect(save.onPressed, isNull);
    });

    testWidgets('Picker: another method by name joins the grid, selected', (
      tester,
    ) async {
      await pump(tester, const PaymentMethodsBar());
      await openPicker(tester);
      await tester.tap(find.text('Other method'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'PayPal');
      await tester.tap(find.widgetWithText(OutlinedButton, 'Add'));
      await tester.pump();
      expect(shownSelected(tester, 'PayPal'), isTrue);
      expect(summary(tester), contains('PayPal'));

      await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await tester.pumpAndSettle();
      expect(PaymentMethods.methods, ['Cash', 'Card', 'PayPal']);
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
      expect(
        find.byKey(const ValueKey('method-card')),
        findsOneWidget,
        reason: 'turned off, still listed',
      );

      await tester.tap(find.byKey(const ValueKey('method-cash')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn off at checkout'));
      await tester.pumpAndSettle();
      expect(
        find.text('Keep at least one payment method turned on for checkout.'),
        findsOneWidget,
      );
      expect(PaymentMethods.methods, ['Cash']);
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

    testWidgets('no discount shows as 0.00, not -0.00', (tester) async {
      Iterable<String> amounts(RegExp r) => tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .where(r.hasMatch);
      final RegExp minusZero = RegExp(r'^-\D*0\.00$');
      final RegExp minusFive = RegExp(r'^-\D*5\.00$');

      await pump(
        tester,
        CartSummaryCard(
          subtotal: 10,
          discounts: 0,
          tax: 0,
          grandTotal: 10,
          onCompleteSale: (_, _) {},
        ),
      );
      expect(amounts(minusZero), isEmpty);

      await pump(
        tester,
        CartSummaryCard(
          subtotal: 10,
          discounts: 5,
          tax: 0,
          grandTotal: 5,
          onCompleteSale: (_, _) {},
        ),
      );
      expect(amounts(minusFive), hasLength(1));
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

  group('Deleting custom methods', () {
    test('built-in methods can\'t be deleted; custom ones can', () {
      for (final String name in PaymentMethods.presets) {
        expect(PaymentMethods.isBuiltIn(name), isTrue, reason: name);
        expect(PaymentMethods.isBuiltIn(name.toUpperCase()), isTrue);
      }
      expect(PaymentMethods.isBuiltIn('PayPal'), isFalse);

      PaymentMethods.applySelection([...PaymentMethods.presets, 'PayPal']);
      for (final PaymentMethod m in [...PaymentMethods.all]) {
        if (m.name == 'PayPal') continue;
        expect(
          () => PaymentMethods.remove(m.id),
          throwsA(
            isA<PaymentMethodException>().having(
              (e) => e.message,
              'message',
              contains('built in'),
            ),
          ),
        );
      }
      PaymentMethods.remove('paypal');
      expect(names(), PaymentMethods.presets, reason: 'built-ins intact');
      expect(PaymentMethods.methods, isNot(contains('PayPal')));
    });

    test('a custom method that is the only one on stays', () {
      PaymentMethods.add('PayPal');
      PaymentMethods.applySelection(['PayPal']);
      expect(
        () => PaymentMethods.remove('paypal'),
        throwsA(isA<PaymentMethodException>()),
      );
      expect(PaymentMethods.methods, ['PayPal']);
    });

    test('the deletion is saved with the store', () async {
      await AppData.instance.useAccount('pm-del');
      PaymentMethods.add('PayPal');
      await AppData.instance.saveNow();
      PaymentMethods.remove('paypal');
      await AppData.instance.saveNow();
      await AppData.instance.closeAccount();
      await AppData.instance.useAccount('pm-del');
      expect(names(), ['Cash', 'Card']);
      expect(PaymentMethods.decode(PaymentMethods.encode())!.$1, hasLength(2));
    });

    test('the deletion syncs to the store database', () async {
      final FakeFirebaseFirestore storeDb = FakeFirebaseFirestore();
      CloudSync.instance.debugFirestore = storeDb;
      CloudSync.instance.debugUser = MockUser(uid: 'store-user');
      Future<String?> cloudJson() async =>
          (await storeDb
                  .collection('users')
                  .doc('store-user')
                  .collection('settings')
                  .doc('paymentMethods')
                  .get())
              .data()?['json']
              ?.toString();

      await AppData.instance.useAccount('till-del');
      await CloudSync.instance.syncAfterSignIn(
        CloudSync.instance.debugUser!,
        namespace: 'till-del',
      );
      PaymentMethods.add('PayPal');
      await AppData.instance.saveNow();
      await CloudSync.instance.push();
      await pumpEventQueue();
      expect(await cloudJson(), contains('"PayPal"'));

      PaymentMethods.remove('paypal');
      await AppData.instance.saveNow();
      await CloudSync.instance.push();
      await pumpEventQueue();
      expect(await cloudJson(), isNot(contains('"PayPal"')));
      expect(await cloudJson(), contains('"Cash"'));
    });

    group('screens', () {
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

      Future<void> openPicker(WidgetTester tester) async {
        await tester.tap(find.byKey(const ValueKey('add-payment-method')));
        await tester.pumpAndSettle();
      }

      Future<void> addOther(WidgetTester tester, String name) async {
        final Finder other = find.text('Other method');
        await tester.ensureVisible(other);
        await tester.tap(other);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), name);
        await tester.tap(find.widgetWithText(OutlinedButton, 'Add'));
        await tester.pumpAndSettle();
      }

      testWidgets('Other method → Save, then Delete from its chip', (
        tester,
      ) async {
        await pump(tester, const PaymentMethodsBar());
        await openPicker(tester);
        await addOther(tester, 'PayPal');
        await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
        await tester.pumpAndSettle();
        expect(PaymentMethods.methods, ['Cash', 'Card', 'PayPal']);

        await tester.tap(find.byKey(const ValueKey('method-paypal')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('method-delete')));
        await tester.pumpAndSettle();
        expect(find.text('Delete "PayPal"?'), findsOneWidget);
        await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('method-paypal')), findsNothing);
        expect(names(), ['Cash', 'Card']);
      });

      testWidgets('a built-in chip offers no Delete', (tester) async {
        await pump(tester, const PaymentMethodsBar());
        await tester.tap(find.byKey(const ValueKey('method-cash')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('method-delete')), findsNothing);
        expect(find.byKey(const ValueKey('method-built-in')), findsOneWidget);
        expect(find.text('Turn off at checkout'), findsOneWidget);
      });

      testWidgets('picker: delete on custom methods only', (tester) async {
        PaymentMethods.add('PayPal');
        await pump(tester, const PaymentMethodsBar());
        await openPicker(tester);
        expect(
          find.byKey(const ValueKey('choice-delete-PayPal')),
          findsOneWidget,
        );
        for (final String name in PaymentMethods.presets) {
          expect(
            find.byKey(ValueKey('choice-delete-$name')),
            findsNothing,
            reason: name,
          );
        }

        // Saved already: confirm, then gone from the store straight away.
        await tester.tap(find.byKey(const ValueKey('choice-delete-PayPal')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-delete-method')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('choice-PayPal')), findsNothing);
        expect(names(), ['Cash', 'Card']);

        // Only typed here: goes at once, nothing saved.
        await addOther(tester, 'Venmo');
        expect(find.byKey(const ValueKey('choice-Venmo')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('choice-delete-Venmo')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('choice-Venmo')), findsNothing);
        expect(find.text('Delete "Venmo"?'), findsNothing);
        await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
        await tester.pumpAndSettle();
        expect(names(), ['Cash', 'Card']);
      });

      for (final double width in [320.0, 360.0]) {
        testWidgets('${width.toInt()} px: picker and chips with custom '
            'methods, no overflow', (tester) async {
          PaymentMethods.add('PayPal');
          PaymentMethods.add('Store credit account');
          await pump(tester, const PaymentMethodsBar(), width: width);
          expect(tester.takeException(), isNull);
          await openPicker(tester);
          expect(tester.takeException(), isNull);
          final Rect cell = tester.getRect(
            find.byKey(const ValueKey('choice-Store credit account')),
          );
          final Rect bin = tester.getRect(
            find.byKey(const ValueKey('choice-delete-Store credit account')),
          );
          expect(cell.contains(bin.center), isTrue);
          expect(bin.right, lessThanOrEqualTo(cell.right));
        });
      }

      testWidgets('checkout drops a deleted method at once', (tester) async {
        PaymentMethods.add('PayPal');
        await pump(
          tester,
          CartSummaryCard(
            subtotal: 10,
            discounts: 0,
            tax: 0,
            grandTotal: 10,
            onCompleteSale: (_, _) {},
          ),
        );
        await tester.tap(find.widgetWithText(ChoiceChip, 'PayPal'));
        await tester.pumpAndSettle();
        PaymentMethods.remove('paypal');
        await tester.pumpAndSettle();
        expect(find.widgetWithText(ChoiceChip, 'PayPal'), findsNothing);
        expect(find.widgetWithText(ChoiceChip, 'Cash'), findsOneWidget);
        expect(
          tester
              .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Cash'))
              .selected,
          isTrue,
          reason: 'falls back to a method that exists',
        );
      });

      testWidgets('a past sale keeps its deleted method', (tester) async {
        PaymentMethods.add('PayPal');
        PaymentMethods.remove('paypal');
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
            'paymentMethod': 'PayPal',
          },
          profile: const StoreProfile(name: 'Shop'),
          currencySymbol: '£',
        );
        expect(data.payment.first.value, 'PayPal');
        expect(
          String.fromCharCodes(buildEscPosReceipt(data, PaperWidth.mm58)),
          contains('PayPal'),
        );
        await pump(tester, ReceiptView(data: data));
        expect(find.text('PayPal'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });
  });
}
