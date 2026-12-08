import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/storage/shop_store.dart';
import 'package:shopkeeper/storage/sqlite_shop_store.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Map<String, dynamic> product(String name, String barcode) => {
  'type': 'product',
  'name': name,
  'barcode': barcode,
  'ogPrice': 1.0,
  'price': 2.0,
  'stock': 5,
  'quantity': 1,
  'discountType': 'percentages',
  'discountValue': 0,
  'isSelected': false,
};

Map? productNamed(String name) {
  for (final dynamic p in Products.products) {
    if (p is Map && p['name'] == name) return p;
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late FakeFirebaseFirestore storeDb;
  const String storeUid = 'store-user';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    ShopStore.instance = SqliteShopStore(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    await AppData.instance.closeAccount();
    storeDb = FakeFirebaseFirestore();
    CloudSync.instance.debugFirestore = storeDb;
    CloudSync.instance.debugUser = MockUser(uid: storeUid);
  });

  tearDown(() async {
    await CloudSync.instance.stop();
    CloudSync.instance.debugFirestore = null;
    CloudSync.instance.debugUser = null;
    AppData.instance.disposeForTest();
  });

  // Each device has its own preferences (sync state, profile copy): kept
  // per device while another one is open.
  final Map<String, Map<String, Object>> prefsOf = {};
  String? open;
  int run = 0;
  setUp(() {
    prefsOf.clear();
    open = null;
    run++;
  });

  Future<void> switchPrefs(String ns) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    if (open != null) {
      prefsOf[open!] = {
        for (final String k in prefs.getKeys()) k: prefs.get(k)!,
      };
    }
    SharedPreferences.setMockInitialValues(prefsOf[ns] ?? {});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    open = ns;
  }

  /// Opens the store on a device ([ns]: that device; its own local copy
  /// and sync state); [before] runs before it syncs (offline edits);
  /// [profile] is a store profile already on it.
  Future<void> device(
    String name, {
    Future<void> Function()? before,
    StoreProfile? profile,
  }) async {
    final String ns = 'run$run-$name';
    await CloudSync.instance.stop();
    await AppData.instance.closeAccount();
    await switchPrefs(ns);
    if (profile != null) {
      await LocalStore.instance.writeStoreProfile(ns, profile.toJson());
    }
    await AppData.instance.useAccount(ns);
    if (before != null) await before();
    await CloudSync.instance.syncAfterSignIn(
      CloudSync.instance.debugUser!,
      namespace: ns,
    );
    await pumpEventQueue();
  }

  /// Saves on this device and uploads.
  Future<void> upload() async {
    await AppData.instance.saveNow();
    await CloudSync.instance.push();
    await pumpEventQueue();
  }

  Future<Map<String, Map<String, dynamic>>> cloudCategories() async {
    final snap = await storeDb
        .collection('users')
        .doc(storeUid)
        .collection('productCategories')
        .get();
    return {for (final d in snap.docs) d.id: d.data()};
  }

  Future<void> settle() async {
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await pumpEventQueue();
  }

  test('categories made on the desktop are in the store database and '
      'reach the mobile, with the products in them', () async {
    await device('desktop');
    Products.products.addAll([product('Tea', 'T1'), product('Crisps', 'C1')]);
    expect(await ProductCategories.add('Drinks'), isNull);
    expect(await ProductCategories.add('Snacks'), isNull);
    ProductCategories.assign('Drinks', {productNamed('Tea')!});
    await upload();

    final Map<String, Map<String, dynamic>> cloud = await cloudCategories();
    expect(cloud.keys, containsAll(['c_drinks', 'c_snacks']));
    expect(cloud['c_drinks']!['deleted'], isFalse);

    // The mobile: its own local copy, nothing on it yet.
    await device('mobile');
    expect(ProductCategories.all, ['Drinks', 'Snacks']);
    expect(ProductCategories.of(productNamed('Tea')), ['Drinks']);
    expect(ProductCategories.of(productNamed('Crisps')), isEmpty);

    // Kept on the mobile too (after a restart, offline).
    await CloudSync.instance.stop();
    await AppData.instance.closeAccount();
    ProductCategories.load(null);
    await AppData.instance.useAccount('run$run-mobile');
    expect(ProductCategories.all, ['Drinks', 'Snacks']);
  });

  test(
    'changes from another device arrive live: new, renamed, deleted',
    () async {
      await device('mobile');
      expect(ProductCategories.all, isEmpty);
      int bumps = 0;
      void onChange() => bumps++;
      AppData.instance.remoteChanges.addListener(onChange);
      addTearDown(
        () => AppData.instance.remoteChanges.removeListener(onChange),
      );

      final col = storeDb
          .collection('users')
          .doc(storeUid)
          .collection('productCategories');
      final String now = DateTime.now().toIso8601String();
      Future<void> put(String name, String createdAt) =>
          col.doc(ProductCategories.idFor(name)).set({
            'json':
                '{"categoryId":"${ProductCategories.idFor(name)}",'
                '"name":"$name","createdAt":"$createdAt"}',
            'updatedAt': now,
            'deleted': false,
            'serverUpdatedAt': DateTime.now(),
          });

      await put('Drinks', '2026-12-01T10:00:00.000');
      await put('Bakery', '2026-12-01T11:00:00.000');
      await settle();
      expect(ProductCategories.all, ['Bakery', 'Drinks']);
      expect(bumps, greaterThan(0), reason: 'screens are told to refresh');

      // Renamed there: the old record is marked deleted, the new one added.
      await col.doc(ProductCategories.idFor('Bakery')).set({
        'deleted': true,
        'updatedAt': now,
        'serverUpdatedAt': DateTime.now(),
      });
      await put('Bread', '2026-12-01T11:00:00.000');
      await settle();
      expect(ProductCategories.all, ['Bread', 'Drinks']);
    },
  );

  test('two devices adding categories offline keep both; deleting on one '
      'removes it on the other', () async {
    await device(
      'desktop',
      before: () async {
        await ProductCategories.add('Drinks');
      },
    );
    await upload();

    // The mobile made "Snacks" before it synced: nothing is overwritten.
    await device(
      'mobile',
      before: () async {
        await ProductCategories.add('Snacks');
      },
    );
    await upload();
    expect(ProductCategories.all, containsAll(['Drinks', 'Snacks']));
    expect(
      (await cloudCategories()).keys,
      containsAll(['c_drinks', 'c_snacks']),
    );

    // The same name made on both devices is one category.
    await ProductCategories.add('drinks'); // refused: already there
    expect(
      ProductCategories.all.where((c) => c.toLowerCase() == 'drinks'),
      hasLength(1),
    );

    // Deleted on the mobile: gone in the store database ...
    await ProductCategories.delete('Drinks');
    await upload();
    expect((await cloudCategories())['c_drinks']!['deleted'], isTrue);

    // ... and on the desktop at its next sync.
    await device('desktop');
    expect(ProductCategories.all, ['Snacks']);
  });

  test('a newer store profile without categories never wipes them', () async {
    await device('mobile');
    await ProductCategories.add('Drinks');
    await upload();
    // Store details saved on another device (whole profile, no categories).
    await AppData.instance.applyRemoteProfile(
      StoreProfileState.current.copyWith(
        name: 'Renamed shop',
        updatedAt: DateTime.now().add(const Duration(minutes: 5)),
      ),
    );
    expect(ProductCategories.all, ['Drinks']);
  });

  test('categories kept in the profile by the earlier version move into '
      'the store database once', () async {
    await device(
      'desktop',
      profile: const StoreProfile(
        name: 'Shop',
        setupComplete: true,
      ).copyWith(productCategories: ['Drinks', 'Snacks']),
    );
    expect(ProductCategories.all, ['Drinks', 'Snacks']);
    expect(StoreProfileState.current.productCategories, isEmpty);
    await upload();
    expect(
      (await cloudCategories()).keys,
      containsAll(['c_drinks', 'c_snacks']),
    );

    // Deleted later: the old profile list doesn't bring it back.
    await ProductCategories.delete('Snacks');
    await upload();
    await device('desktop');
    expect(ProductCategories.all, ['Drinks']);
  });
}
