import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/screens/cloud_setup_screen.dart';
import 'package:shopkeeper/screens/store_profile_setup_screen.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/storage/shop_store.dart';
import 'package:shopkeeper/storage/sqlite_shop_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';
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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    store = SqliteShopStore(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    ShopStore.instance = store;
    await AppData.instance.closeAccount();
    await LocalStore.instance.setSessionMode(SessionMode.none);
    await LocalStore.instance.setCloudSetupSkipped(false);
  });

  tearDown(() => AppData.instance.disposeForTest());

  group('Demo mode', () {
    test('starts with sample data and never saves anything', () async {
      expect(await AppFlow.instance.startDemo(), AppRoutes.home);
      expect(AppFlow.instance.isDemo, isTrue);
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
      await AppFlow.instance.startDemo();
      final String original = demoSnapshot();

      Products.products.clear();
      History.historyNotifier.value = [];
      CashBook.instance.openShift(10);
      expect(demoSnapshot(), isNot(original));

      // App restart while in demo mode: the splash resolves the start route.
      await AppData.instance.closeAccount();
      final String route = await AppFlow.instance.resolveStartRoute();
      expect(route, AppRoutes.home);
      expect(AppFlow.instance.isDemo, isTrue);
      expect(demoSnapshot(), original);
    });

    test('leaving the demo leaves nothing behind for a real store', () async {
      await AppFlow.instance.startDemo();
      CashBook.instance.openShift(10);

      expect(await AppFlow.instance.exitDemo(), AppRoutes.login);
      expect(LocalStore.instance.sessionMode, SessionMode.none);
      expect(Products.products, isEmpty);
      expect(History.historyNotifier.value, isEmpty);
      expect(CashBook.instance.entries.value, isEmpty);

      // A real store set up afterwards starts empty, not with demo data.
      expect(await AppFlow.instance.startNewStore(), AppRoutes.setup);
      expect(Products.products, isEmpty);
      expect(History.historyNotifier.value, isEmpty);
      expect(StoreProfileState.current.setupComplete, isFalse);
    });
  });

  group('New store onboarding', () {
    test('store setup is followed by cloud setup until linked', () async {
      expect(await AppFlow.instance.startNewStore(), AppRoutes.setup);
      await AppData.instance.saveStoreProfile(
        const StoreProfile(name: 'Real Shop', setupComplete: true),
      );
      // Not signed in yet, on a platform where sign-in works.
      expect(AppFlow.instance.routeAfterAccountLoaded(), AppRoutes.cloudSetup);

      // Restarting before linking comes back to the same step.
      await AppData.instance.closeAccount();
      expect(await AppFlow.instance.resolveStartRoute(), AppRoutes.cloudSetup);
      expect(StoreProfileState.current.name, 'Real Shop');
    });

    test('device-only stores (no sign-in available) can skip', () async {
      await AppFlow.instance.startNewStore();
      await AppData.instance.saveStoreProfile(
        const StoreProfile(name: 'Desk Shop', setupComplete: true),
      );
      expect(await AppFlow.instance.skipCloudSetup(), AppRoutes.home);
    });

    testWidgets('finishing store setup opens the cloud backup step', (
      tester,
    ) async {
      await tester.runAsync(() => AppFlow.instance.startNewStore());
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          routes: {
            '/': (_) => const StoreProfileSetupScreen(),
            AppRoutes.cloudSetup: (_) => const CloudSetupScreen(),
            AppRoutes.home: (_) => const Scaffold(body: Text('HOME')),
          },
        ),
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Store name *'),
        'Corner Shop',
      );
      final Finder finish = find.text('Finish setup');
      await tester.ensureVisible(finish);
      await tester.runAsync(() async {
        await tester.tap(finish);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();

      expect(find.text('Back up your store'), findsOneWidget);
      expect(find.text('"Corner Shop" is set up'), findsOneWidget);
      expect(find.text('Sign in with Google'), findsOneWidget);
      expect(find.text('Use my own Firebase project'), findsOneWidget);
    });
  });
}
