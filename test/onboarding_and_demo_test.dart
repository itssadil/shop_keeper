import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/screens/setup_firebase_screen.dart';
import 'package:shopkeeper/screens/store_profile_setup_screen.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/services/local_store.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late ShopStore store;
  final AppFlow flow = AppFlow.instance;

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
  });

  tearDown(() async {
    await CloudSync.instance.stop();
    CloudSync.instance.debugFirestore = null;
    CloudSync.instance.debugUser = null;
    flow.debugSignIn = null;
    flow.debugUser = null;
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

  group('New store: details, then Firebase, then Google sign-in', () {
    setUp(() => flow.debugFirebaseReady = true);

    /// Steps 1 and 2 done; the sign-in step is next.
    Future<void> reachSignInStep({String name = 'Real Shop'}) async {
      await flow.startNewStore();
      await flow.saveStoreDetails(StoreProfile(name: name, taxPercent: 5));
      expect(await flow.confirmFirebaseSetup(), AppRoutes.setupSignIn);
    }

    test('store details alone never finish the setup', () async {
      expect(await flow.startNewStore(), AppRoutes.setup);
      // Even if the screen asked for it, the draft is not "set up".
      final String next = await flow.saveStoreDetails(
        const StoreProfile(name: 'Real Shop', setupComplete: true),
      );
      expect(next, AppRoutes.setupFirebase);
      expect(StoreProfileState.current.setupComplete, isFalse);
      expect(flow.canOpenHome, isFalse);

      // A restart resumes at the Firebase step with the details kept.
      await AppData.instance.closeAccount();
      expect(await flow.resolveStartRoute(), AppRoutes.setupFirebase);
      expect(StoreProfileState.current.name, 'Real Shop');
    });

    test('the Firebase step needs a running Firebase project', () async {
      await flow.startNewStore();
      await flow.saveStoreDetails(const StoreProfile(name: 'Real Shop'));

      flow.debugFirebaseReady = false;
      await expectLater(
        flow.confirmFirebaseSetup(),
        throwsA(isA<AuthFailure>()),
      );
      expect(flow.routeAfterAccountLoaded(), AppRoutes.setupFirebase);

      flow.debugFirebaseReady = true;
      expect(await flow.confirmFirebaseSetup(), AppRoutes.setupSignIn);
      await AppData.instance.closeAccount();
      expect(await flow.resolveStartRoute(), AppRoutes.setupSignIn);

      // If Firebase stops working (e.g. own config removed), go back a step.
      flow.debugFirebaseReady = false;
      expect(flow.routeAfterAccountLoaded(), AppRoutes.setupFirebase);
    });

    test('steps cannot be skipped', () async {
      await flow.startNewStore();
      // A saved step without saved details falls back to step 1.
      await LocalStore.instance.setOnboardingStep(OnboardingStep.signIn);
      expect(flow.routeAfterAccountLoaded(), AppRoutes.setup);
      expect(await flow.confirmFirebaseSetup(), AppRoutes.setup);
      flow.debugSignIn = () async => MockUser(uid: 'nope');
      await expectLater(
        flow.finishNewStoreSetup(),
        throwsA(isA<AuthFailure>()),
      );
      expect(flow.currentUser, isNull);

      // Without Firebase, sign-in is refused too.
      await flow.saveStoreDetails(const StoreProfile(name: 'Real Shop'));
      flow.debugFirebaseReady = false;
      await expectLater(
        flow.finishNewStoreSetup(),
        throwsA(isA<AuthFailure>()),
      );
      expect(flow.currentUser, isNull);
      expect(StoreProfileState.current.setupComplete, isFalse);
    });

    test('Google sign-in finishes the setup and links the store', () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      final User user = MockUser(uid: 'owner-1', email: 'owner@example.com');
      CloudSync.instance.debugFirestore = db;
      CloudSync.instance.debugUser = user;
      flow.debugSignIn = () async => user;

      await reachSignInStep();
      expect(flow.canOpenHome, isFalse);

      expect(await flow.finishNewStoreSetup(), AppRoutes.home);
      expect(AppData.instance.namespace, 'owner-1');
      expect(StoreProfileState.current.name, 'Real Shop');
      expect(StoreProfileState.current.taxPercent, 5);
      expect(StoreProfileState.current.setupComplete, isTrue);
      // A new store starts with one till, used by this device.
      expect(StoreProfileState.current.tills, hasLength(1));
      expect(TillService.instance.activeTill?.name, 'Till 1');
      expect(flow.canOpenHome, isTrue);
      expect(LocalStore.instance.sessionMode, SessionMode.none);
      expect(LocalStore.instance.onboardingStep, OnboardingStep.storeDetails);

      final cloud = (await db.collection('users').doc('owner-1').get()).data();
      expect(cloud?['storeSetupComplete'], isTrue);
      expect((cloud?['storeProfile'] as Map)['name'], 'Real Shop');
    });

    test('an account that already has a store opens that store', () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      await db.collection('users').doc('owner-2').set({
        'storeProfile': StoreProfile(
          name: 'Cloud Shop',
          setupComplete: true,
          updatedAt: DateTime(2026, 6, 1),
        ).toJson(),
        'storeSetupComplete': true,
      });
      final User user = MockUser(uid: 'owner-2', email: 'owner@example.com');
      CloudSync.instance.debugFirestore = db;
      CloudSync.instance.debugUser = user;
      flow.debugSignIn = () async => user;

      await reachSignInStep(name: 'Draft Shop');
      expect(await flow.finishNewStoreSetup(), AppRoutes.home);
      expect(StoreProfileState.current.name, 'Cloud Shop');
      final cloud = (await db.collection('users').doc('owner-2').get()).data();
      expect((cloud?['storeProfile'] as Map)['name'], 'Cloud Shop');
    });

    test('signing in to an account without a store goes through the steps',
        () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      final User user = MockUser(uid: 'owner-4', email: 'new@example.com');
      CloudSync.instance.debugFirestore = db;
      CloudSync.instance.debugUser = user;
      flow.debugUser = user; // signed in from the welcome screen

      expect(await flow.resolveStartRoute(), AppRoutes.setup);
      expect(flow.canOpenHome, isFalse);
      expect(
        await flow.saveStoreDetails(const StoreProfile(name: 'Fresh Shop')),
        AppRoutes.setupFirebase,
      );
      expect(StoreProfileState.current.setupComplete, isFalse);
      expect(await flow.confirmFirebaseSetup(), AppRoutes.setupSignIn);

      // Already signed in: finishing must not ask Google again.
      int googleCalls = 0;
      flow.debugSignIn = () async {
        googleCalls++;
        return user;
      };
      expect(await flow.finishNewStoreSetup(), AppRoutes.home);
      expect(googleCalls, 0);
      expect(AppData.instance.namespace, 'owner-4');
      expect(StoreProfileState.current.name, 'Fresh Shop');
      expect(StoreProfileState.current.setupComplete, isTrue);
      final cloud = (await db.collection('users').doc('owner-4').get()).data();
      expect(cloud?['storeSetupComplete'], isTrue);
    });

    test('signing in to an account with a store opens it on any device',
        () async {
      final FakeFirebaseFirestore db = FakeFirebaseFirestore();
      await db.collection('users').doc('owner-5').set({
        'storeProfile': StoreProfile(
          name: 'Shared Shop',
          setupComplete: true,
          updatedAt: DateTime(2026, 6, 1),
        ).toJson(),
        'storeSetupComplete': true,
      });
      final User user = MockUser(uid: 'owner-5');
      CloudSync.instance.debugFirestore = db;
      CloudSync.instance.debugUser = user;
      flow.debugUser = user; // second device, just signed in

      expect(await flow.resolveStartRoute(), AppRoutes.home);
      expect(StoreProfileState.current.name, 'Shared Shop');
      expect(flow.canOpenHome, isTrue);
    });

    test('a cancelled sign-in leaves the store unfinished', () async {
      flow.debugSignIn = () async =>
          throw const AuthFailure('Cancelled', cancelled: true);
      await reachSignInStep();

      await expectLater(
        flow.finishNewStoreSetup(),
        throwsA(isA<AuthFailure>()),
      );
      expect(AppData.instance.namespace, LocalStore.localNamespace);
      expect(StoreProfileState.current.setupComplete, isFalse);
      expect(flow.canOpenHome, isFalse);
      expect(flow.routeAfterAccountLoaded(), AppRoutes.setupSignIn);
    });

    test('if the cloud cannot be checked, sign-in is undone', () async {
      // No Firestore: the account's store can't be checked.
      flow.debugSignIn = () async => MockUser(uid: 'owner-3');
      await reachSignInStep();

      await expectLater(
        flow.finishNewStoreSetup(),
        throwsA(isA<AuthFailure>()),
      );
      expect(flow.currentUser, isNull);
      expect(AppData.instance.namespace, LocalStore.localNamespace);
      expect(StoreProfileState.current.name, 'Real Shop');
      expect(StoreProfileState.current.setupComplete, isFalse);
      expect(flow.routeAfterAccountLoaded(), AppRoutes.setupSignIn);
    });

    testWidgets('step 1 continues to the Firebase step, not home', (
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
      expect(find.text('Finish setup'), findsNothing);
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
      expect(find.text('Connect your Firebase'), findsOneWidget);
      expect(StoreProfileState.current.setupComplete, isFalse);
    });
  });
}
