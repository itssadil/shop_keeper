import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/screens/setup_firebase_screen.dart';
import 'package:shopkeeper/screens/setup_sign_in_screen.dart';
import 'package:shopkeeper/screens/store_profile_setup_screen.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/demo_data.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/shopkeeper_accounts.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/storage/shop_store.dart';
import 'package:shopkeeper/storage/sqlite_shop_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till_service.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Everything the demo shows, as comparable JSON.
String demoSnapshot() => AppJson.encode({
  'products': Products.products,
  'discounts': Discounts.discounts,
  'sales': History.historyNotifier.value
      .map((s) => {...(s as Map), 'completedAt': null, 'updatedAt': null})
      .toList(),
  'cash': CashBook.instance.toJsonList(),
  'profile': StoreProfileState.current.name,
});

/// A Google sign-in for [uid] (the Shopkeeper account).
GoogleLogin googleLogin(String uid) => GoogleLogin(
  MockUser(uid: uid, email: '$uid@example.com'),
  GoogleAuthProvider.credential(idToken: 'id-token-$uid'),
);

/// Waits for background sync work.
Future<void> settle() =>
    Future<void>.delayed(const Duration(milliseconds: 150));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late ShopStore store;
  final AppFlow flow = AppFlow.instance;

  /// The Shopkeeper database (accounts) and the shop's store database.
  late FakeFirebaseFirestore shopkeeperDb;
  late FakeFirebaseFirestore storeDb;
  int googlePrompts = 0;

  Future<Map<String, dynamic>?> account(String uid) async =>
      (await shopkeeperDb.collection('users').doc(uid).get()).data();

  /// The next Google sign-in returns [login]; the store database accepts it
  /// unless [storeRejects].
  void googleWill(GoogleLogin login, {bool storeRejects = false}) {
    flow.debugGoogleSignIn = () async {
      googlePrompts++;
      return login;
    };
    flow.debugStoreSignIn = (credential) async {
      if (storeRejects) {
        throw const AuthFailure(AuthService.storeSignInMessage);
      }
      // The store project has its own user id for the same Google account.
      final User storeUser = MockUser(
        uid: 'store-${login.user.uid}',
        email: login.user.email,
      );
      CloudSync.instance.debugUser = storeUser;
      return storeUser;
    };
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    store = SqliteShopStore(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    ShopStore.instance = store;
    await AppData.instance.closeAccount();
    await LocalStore.instance.setSessionMode(SessionMode.none);
    await LocalStore.instance.setOnboardingStep(OnboardingStep.storeDetails);
    shopkeeperDb = FakeFirebaseFirestore();
    storeDb = FakeFirebaseFirestore();
    ShopkeeperAccounts.instance.debugFirestore = shopkeeperDb;
    CloudSync.instance.debugFirestore = storeDb;
    googlePrompts = 0;
  });

  tearDown(() async {
    await CloudSync.instance.stop();
    ShopkeeperAccounts.instance.stop();
    CloudSync.instance.debugFirestore = null;
    CloudSync.instance.debugUser = null;
    ShopkeeperAccounts.instance.debugFirestore = null;
    flow.debugGoogleSignIn = null;
    flow.debugStoreSignIn = null;
    flow.debugUser = null;
    flow.debugStoreUser = null;
    flow.debugFirebaseReady = null;
    AppData.instance.disposeForTest();
  });

  group('Demo mode', () {
    test('starts with sample data and never saves anything', () async {
      expect(await flow.startDemo(), AppRoutes.home);
      expect(flow.isDemo, isTrue);
      expect(flow.canOpenHome, isTrue);
      expect(Products.products, isNotEmpty);
      expect(History.historyNotifier.value, hasLength(3));
      expect(StoreProfileState.current.name, 'Demo Corner Shop');

      // Change everything a user could change.
      Products.products[0] = {...(Products.products[0] as Map), 'price': 1.0};
      Products.products.removeLast();
      History.historyNotifier.value = [
        {'id': 'x', 'completedAt': DateTime.now(), 'grandTotal': 5.0},
        ...History.historyNotifier.value,
      ];
      CashBook.instance.openShift(25);
      await AppData.instance.saveStoreProfile(
        StoreProfileState.current.copyWith(name: 'Changed in demo'),
      );
      await AppData.instance.saveNow(force: true);
      await AppData.instance.saveCartNow();

      expect(await store.hasData(AppData.demoNamespace), isFalse);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().where((k) => k.contains('.demo.')),
        isEmpty,
        reason: 'no demo data in preferences either',
      );
    });

    test('restarting the app resets the demo to the original', () async {
      await flow.startDemo();
      final String original = demoSnapshot();

      Products.products.clear();
      History.historyNotifier.value = [];
      CashBook.instance.openShift(10);
      expect(demoSnapshot(), isNot(original));

      // App restart while in demo mode: the splash resolves the start route.
      await AppData.instance.closeAccount();
      final String route = await flow.resolveStartRoute();
      expect(route, AppRoutes.home);
      expect(flow.isDemo, isTrue);
      expect(demoSnapshot(), original);
    });

    test('leaving the demo leaves nothing behind for a real store', () async {
      await flow.startDemo();
      CashBook.instance.openShift(10);

      expect(await flow.exitDemo(), AppRoutes.login);
      expect(LocalStore.instance.sessionMode, SessionMode.none);
      expect(Products.products, isEmpty);
      expect(History.historyNotifier.value, isEmpty);
      expect(CashBook.instance.entries.value, isEmpty);

      // A real store set up afterwards starts empty, not with demo data.
      expect(await flow.startNewStore(), AppRoutes.setup);
      expect(Products.products, isEmpty);
      expect(History.historyNotifier.value, isEmpty);
      expect(StoreProfileState.current.setupComplete, isFalse);
    });
  });

  group('lists.dart', () {
    test('holds no demo data; an empty store has only the extra discount', () {
      expect(Products.products, isEmpty);
      expect(History.historyNotifier.value, isEmpty);
      expect(
        (Discounts.discounts.single as Map)['barcode'],
        Discounts.additionalDiscountBarcode,
      );
      expect(DemoStore.sampleProducts(), isNotEmpty);
      expect(DemoStore.sampleDiscounts(), isNotEmpty);
      expect(PaymentMethods.methods, PaymentMethods.starter);
    });
  });

  group('New store: details, then store database, then Google sign-in', () {
    setUp(() => flow.debugFirebaseReady = true);

    /// Steps 1 and 2 done; the sign-in step is next.
    Future<void> reachSignInStep({String name = 'Real Shop'}) async {
      await flow.startNewStore();
      await flow.saveStoreDetails(StoreProfile(name: name, taxPercent: 5));
      expect(await flow.confirmFirebaseSetup(), AppRoutes.setupSignIn);
    }

    test('store details alone never finish the setup', () async {
      expect(await flow.startNewStore(), AppRoutes.setup);
      final String next = await flow.saveStoreDetails(
        const StoreProfile(name: 'Real Shop', setupComplete: true),
      );
      expect(next, AppRoutes.setupFirebase);
      expect(StoreProfileState.current.setupComplete, isFalse);
      expect(flow.canOpenHome, isFalse);

      // A restart resumes at the store database step with the details kept.
      await AppData.instance.closeAccount();
      expect(await flow.resolveStartRoute(), AppRoutes.setupFirebase);
      expect(StoreProfileState.current.name, 'Real Shop');
    });

    test('the store database step needs a running project', () async {
      await flow.startNewStore();
      await flow.saveStoreDetails(const StoreProfile(name: 'Real Shop'));

      flow.debugFirebaseReady = false;
      await expectLater(
        flow.confirmFirebaseSetup(),
        throwsA(isA<AuthFailure>()),
      );
      flow.debugFirebaseReady = true;
      expect(await flow.confirmFirebaseSetup(), AppRoutes.setupSignIn);
      await AppData.instance.closeAccount();
      expect(await flow.resolveStartRoute(), AppRoutes.setupSignIn);
    });

    test('steps cannot be skipped', () async {
      await flow.startNewStore();
      await LocalStore.instance.setOnboardingStep(OnboardingStep.signIn);
      expect(flow.routeAfterAccountLoaded(), AppRoutes.setup);
      googleWill(googleLogin('nope'));
      await expectLater(
        flow.finishNewStoreSetup(),
        throwsA(isA<AuthFailure>()),
      );
      expect(googlePrompts, 0);
      expect(flow.currentUser, isNull);
    });

    test('setup registers the account and store profile in the Shopkeeper '
        'database only', () async {
      googleWill(googleLogin('owner-1'));
      await reachSignInStep();

      expect(await flow.finishNewStoreSetup(), AppRoutes.home);
      expect(AppData.instance.namespace, 'owner-1');
      expect(StoreProfileState.current.name, 'Real Shop');
      expect(StoreProfileState.current.setupComplete, isTrue);
      expect(StoreProfileState.current.tills, hasLength(1));
      expect(TillService.instance.activeTill?.name, 'Till 1');
      expect(flow.canOpenHome, isTrue);

      final Map<String, dynamic>? acc = await account('owner-1');
      expect(acc?['storeSetupComplete'], isTrue);
      expect((acc?['storeProfile'] as Map)['name'], 'Real Shop');
      expect(acc?['email'], 'owner-1@example.com');
      // Payment methods are not part of the Shopkeeper account.
      expect(acc?['appSettings'], isNull);

      // Nothing about the account or the store profile in the store
      // database.
      await settle();
      final DocumentSnapshot<Map<String, dynamic>> storeDoc = await storeDb
          .collection('users')
          .doc('store-owner-1')
          .get();
      expect(storeDoc.data()?['storeProfile'], isNull);

      // The new store's payment methods (Cash, Card) are in its store
      // database.
      final DocumentSnapshot<Map<String, dynamic>> methods = await storeDb
          .collection('users')
          .doc('store-owner-1')
          .collection('settings')
          .doc('paymentMethods')
          .get();
      expect(methods.data()?['json'], contains('"Cash"'));
      expect(methods.data()?['json'], contains('"Card"'));
    });

    test('editing store details updates the Shopkeeper database, not the '
        'store database', () async {
      googleWill(googleLogin('owner-2'));
      await reachSignInStep();
      await flow.finishNewStoreSetup();

      await AppData.instance.saveStoreProfile(
        StoreProfileState.current.copyWith(name: 'Renamed Shop'),
      );
      expect(
        ((await account('owner-2'))?['storeProfile'] as Map)['name'],
        'Renamed Shop',
      );
      final storeDoc = await storeDb
          .collection('users')
          .doc('store-owner-2')
          .get();
      expect(storeDoc.data()?['storeProfile'], isNull);
    });

    test(
      'products go to the store database, not the Shopkeeper database',
      () async {
        googleWill(googleLogin('owner-3'));
        await reachSignInStep();
        await flow.finishNewStoreSetup();
        await settle();

        Products.products.add({
          'name': 'Tea',
          'barcode': 'T1',
          'price': 2.0,
          'stock': 10,
        });
        await AppData.instance.saveNow();
        await settle();

        final products = await storeDb
            .collection('users')
            .doc('store-owner-3')
            .collection('products')
            .get();
        // Each product document keeps its fields as encoded JSON.
        expect(
          products.docs.map((d) => d.data()['json'].toString()).join(),
          contains('"Tea"'),
        );
        final registryProducts = await shopkeeperDb
            .collection('users')
            .doc('owner-3')
            .collection('products')
            .get();
        expect(registryProducts.docs, isEmpty);
      },
    );

    test('a Google account that already has a store is not registered '
        'again', () async {
      await shopkeeperDb.collection('users').doc('owner-4').set({
        'email': 'owner-4@example.com',
        'storeProfile': StoreProfile(
          name: 'Existing Shop',
          setupComplete: true,
          updatedAt: DateTime(2026, 6, 1),
        ).toJson(),
        'storeSetupComplete': true,
      });
      googleWill(googleLogin('owner-4'));
      await reachSignInStep(name: 'Second Shop');

      final Object? error = await flow.finishNewStoreSetup().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      expect(error, isA<DuplicateAccountFailure>());
      expect((error! as DuplicateAccountFailure).storeName, 'Existing Shop');

      // Nothing changed: the existing store is untouched, nobody is signed
      // in, and the draft is kept.
      expect(
        ((await account('owner-4'))?['storeProfile'] as Map)['name'],
        'Existing Shop',
      );
      expect(flow.currentUser, isNull);
      expect(AppData.instance.namespace, LocalStore.localNamespace);
      expect(StoreProfileState.current.name, 'Second Shop');
      expect(StoreProfileState.current.setupComplete, isFalse);

      // "Sign in to Existing Shop" opens it without asking Google again.
      final int prompts = googlePrompts;
      expect(await flow.openExistingStoreInstead(), AppRoutes.home);
      expect(googlePrompts, prompts);
      expect(AppData.instance.namespace, 'owner-4');
      expect(StoreProfileState.current.name, 'Existing Shop');
    });

    test(
      'a store database that refuses the sign-in registers nothing',
      () async {
        googleWill(googleLogin('owner-5'), storeRejects: true);
        await reachSignInStep();

        await expectLater(
          flow.finishNewStoreSetup(),
          throwsA(
            isA<AuthFailure>().having(
              (e) => e.message,
              'message',
              contains('Safelist'),
            ),
          ),
        );
        expect(await account('owner-5'), isNull);
        expect(flow.currentUser, isNull);
        expect(StoreProfileState.current.setupComplete, isFalse);
        expect(flow.routeAfterAccountLoaded(), AppRoutes.setupSignIn);
      },
    );

    test('a cancelled sign-in leaves the store unfinished', () async {
      flow.debugGoogleSignIn = () async =>
          throw const AuthFailure('Cancelled', cancelled: true);
      await reachSignInStep();
      await expectLater(
        flow.finishNewStoreSetup(),
        throwsA(isA<AuthFailure>()),
      );
      expect(AppData.instance.namespace, LocalStore.localNamespace);
      expect(StoreProfileState.current.setupComplete, isFalse);
      expect(flow.routeAfterAccountLoaded(), AppRoutes.setupSignIn);
    });

    test('without the Shopkeeper database nothing is registered', () async {
      ShopkeeperAccounts.instance.debugFirestore = null;
      googleWill(googleLogin('owner-6'));
      await reachSignInStep();
      await expectLater(
        flow.finishNewStoreSetup(),
        throwsA(isA<AuthFailure>()),
      );
      expect(flow.currentUser, isNull);
      expect(StoreProfileState.current.name, 'Real Shop');
    });

    testWidgets('step 1 continues to the store database step, not home', (
      tester,
    ) async {
      await tester.runAsync(() => flow.startNewStore());
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          routes: {
            '/': (_) => const StoreProfileSetupScreen(),
            AppRoutes.setupFirebase: (_) => const SetupFirebaseScreen(),
            AppRoutes.home: (_) => const Scaffold(body: Text('HOME')),
          },
        ),
      );
      expect(find.text('Step 1 of 3'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Store name *'),
        'Corner Shop',
      );
      final Finder next = find.text('Continue to Firebase setup');
      await tester.ensureVisible(next);
      await tester.runAsync(() async {
        await tester.tap(next);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();

      expect(find.text('HOME'), findsNothing);
      expect(find.text('Step 2 of 3'), findsOneWidget);
      expect(find.text('Your store database'), findsOneWidget);
      expect(StoreProfileState.current.setupComplete, isFalse);
    });

    testWidgets('the duplicate account warning offers the existing store', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await shopkeeperDb.collection('users').doc('owner-7').set({
          'storeProfile': const StoreProfile(
            name: 'Existing Shop',
            setupComplete: true,
          ).toJson(),
          'storeSetupComplete': true,
        });
        googleWill(googleLogin('owner-7'));
        await reachSignInStep(name: 'New Shop');
      });
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light(), home: const SetupSignInScreen()),
      );
      expect(find.text('Sign in with Google'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.text('Sign in with Google'));
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('This Google account already has a store'),
        findsOneWidget,
      );
      expect(
        find.textContaining('A second store was not created'),
        findsOneWidget,
      );
      expect(find.text('Sign in to "Existing Shop"'), findsOneWidget);
      expect(find.text('Use another account'), findsOneWidget);
    });
  });

  group('Sign in with Google (existing account)', () {
    setUp(() => flow.debugFirebaseReady = true);

    Future<void> registered(String uid, String name) =>
        shopkeeperDb.collection('users').doc(uid).set({
          'email': '$uid@example.com',
          'storeProfile': StoreProfile(
            name: name,
            setupComplete: true,
            updatedAt: DateTime(2026, 6, 1),
          ).toJson(),
          'storeSetupComplete': true,
        });

    test('a registered account opens home with its store profile', () async {
      await registered('shop-a', 'Shop A');
      googleWill(googleLogin('shop-a'));

      expect(await flow.signInWithGoogle(), AppRoutes.home);
      expect(StoreProfileState.current.name, 'Shop A');
      expect(flow.canOpenHome, isTrue);
      expect(googlePrompts, 1, reason: 'one Google sign-in opens both');

      // Restarting the app goes straight back home.
      await AppData.instance.closeAccount();
      expect(await flow.resolveStartRoute(), AppRoutes.home);
      expect(StoreProfileState.current.name, 'Shop A');
    });

    test('payment methods an older version kept in the Shopkeeper account '
        'move to the store database', () async {
      await registered('shop-old', 'Old Shop');
      await shopkeeperDb.collection('users').doc('shop-old').update({
        'appSettings': {
          'paymentMethods': ['Cash', 'Bank Transfer'],
        },
      });
      googleWill(googleLogin('shop-old'));

      expect(await flow.signInWithGoogle(), AppRoutes.home);
      expect(PaymentMethods.methods, ['Cash', 'Bank Transfer']);
      expect((await account('shop-old'))?['appSettings'], isNull);
      await AppData.instance.saveNow();
      await settle();
      final methods = await storeDb
          .collection('users')
          .doc('store-shop-old')
          .collection('settings')
          .doc('paymentMethods')
          .get();
      expect(methods.data()?['json'], contains('"Bank Transfer"'));
    });

    test("a new device takes the store database's payment methods", () async {
      await registered('shop-c', 'Shop C');
      await storeDb
          .collection('users')
          .doc('store-shop-c')
          .collection('settings')
          .doc('paymentMethods')
          .set({
            'json': PaymentMethods.encode([
              PaymentMethod.named('Cash'),
              PaymentMethod.named('Mobile Wallet'),
              PaymentMethod.named('Card', enabled: false),
            ], DateTime.utc(2026, 11, 1)),
            'serverUpdatedAt': Timestamp.now(),
          });
      googleWill(googleLogin('shop-c'));

      await flow.signInWithGoogle();
      await settle();
      expect(PaymentMethods.methods, ['Cash', 'Mobile Wallet']);
      expect(PaymentMethods.all.map((m) => m.name), contains('Card'));
    });

    test('an unregistered account goes to store setup, signed out', () async {
      googleWill(googleLogin('newcomer'));
      expect(await flow.signInWithGoogle(), AppRoutes.setup);
      expect(flow.currentUser, isNull);
      expect(await account('newcomer'), isNull);
      expect(flow.takeNotice(), contains('No Shopkeeper store is registered'));
    });

    test("switching accounts never shows the other account's data", () async {
      await registered('shop-a', 'Shop A');
      await registered('shop-b', 'Shop B');
      googleWill(googleLogin('shop-a'));
      await flow.signInWithGoogle();
      Products.products.add({
        'name': 'Only in A',
        'barcode': 'A1',
        'price': 1.0,
      });
      await AppData.instance.saveNow();

      await flow.signOut();
      expect(Products.products, isEmpty);
      expect(PaymentMethods.methods, PaymentMethods.starter);

      googleWill(googleLogin('shop-b'));
      await flow.signInWithGoogle();
      expect(StoreProfileState.current.name, 'Shop B');
      expect(
        Products.products.where((p) => (p as Map)['name'] == 'Only in A'),
        isEmpty,
      );
    });
  });
}
