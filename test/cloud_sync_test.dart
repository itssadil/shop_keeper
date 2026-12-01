import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/stock_helper.dart';

const String uid = 'shop-owner';
const String stateKey = 'sync.$uid.state.v2';

/// Everything one till keeps locally.
class Device {
  Device(this.name);
  final String name;
  List products = [];
  List discounts = [];
  List history = [];
  List cash = [];
  dynamic syncState;
}

late FakeFirebaseFirestore db;
final CloudSync sync = CloudSync.instance;

/// Loads [d]'s local data into the app and syncs it.
Future<void> runOn(Device d, [Future<void> Function()? actions]) async {
  Products.products
    ..clear()
    ..addAll(d.products);
  Discounts.discounts
    ..clear()
    ..addAll(d.discounts);
  History.historyNotifier.value = List.of(d.history);
  CashBook.instance.load(d.cash);
  await LocalStore.instance.writeJson(stateKey, d.syncState);

  await sync.syncAfterSignIn(
    sync.debugUser!,
    namespace: AppData.instance.namespace,
  );
  await pumpEventQueue();
  if (actions != null) {
    await actions();
    await sync.push();
    await pumpEventQueue();
  }
  await sync.stop();

  d.products = List.of(Products.products);
  d.discounts = List.of(Discounts.discounts);
  d.history = List.of(History.historyNotifier.value);
  d.cash = CashBook.instance.toJsonList();
  d.syncState = LocalStore.instance.readJson(stateKey);
}

CollectionReference<Map<String, dynamic>> col(String name) =>
    db.collection('users').doc(uid).collection(name);

Future<int> cloudStock(String productId) async =>
    (await col('products').doc(productId).get()).data()!['stock'] as int;

Map<String, dynamic> shoes(int stock) => {
  'name': 'Shoes',
  'barcode': 'SH1',
  'price': 50.0,
  'stock': stock,
};

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    db = FakeFirebaseFirestore();
    sync.debugFirestore = db;
    sync.debugUser = MockUser(uid: uid, email: 'owner@example.com');
  });

  tearDown(() async {
    await sync.stop();
  });

  test('two tills selling at the same time both reduce stock', () async {
    final Device a = Device('A')..products = [shoes(10)];
    final Device b = Device('B');

    await runOn(a); // uploads the product with stock 10
    final String id = (a.products.single as Map)[SyncLogic.productIdKey];
    expect(await cloudStock(id), 10);

    await runOn(b); // downloads it
    expect((b.products.single as Map)['stock'], 10);

    // Both tills sell before either syncs again.
    await runOn(b, () async {
      StockHelper.apply([
        StockMove({'barcode': 'SH1'}, -3),
      ]);
    });
    expect(await cloudStock(id), 7);

    a.products = [
      {...(a.products.single as Map), 'stock': 8}, // A sold 2 offline
    ];
    await runOn(a);
    expect(await cloudStock(id), 5, reason: '10 − 3 − 2');
    expect((a.products.single as Map)['stock'], 5);

    await runOn(b);
    expect((b.products.single as Map)['stock'], 5);
  });

  test('catalogue edits: newest edit wins, stock stays a counter', () async {
    final Device a = Device('A')..products = [shoes(10)];
    final Device b = Device('B');
    await runOn(a);
    await runOn(b);

    await runOn(a, () async {
      final Map p = Products.products.single as Map;
      Products.products[0] = {...p, 'price': 55.0};
    });
    await runOn(b);
    expect((b.products.single as Map)['price'], 55.0);
    expect((b.products.single as Map)['stock'], 10);
  });

  test('deleting a product removes it on other tills', () async {
    final Device a = Device('A')..products = [shoes(4)];
    final Device b = Device('B');
    await runOn(a);
    await runOn(b);
    expect(b.products, hasLength(1));

    await runOn(a, () async => Products.products.clear());
    await runOn(b);
    expect(b.products, isEmpty);
  });

  test('sales are never overwritten: changes become revisions', () async {
    final DateTime soldAt = DateTime(2026, 11, 30, 10);
    final Map<String, dynamic> sale = {
      'id': '1-ABCD',
      'receiptNumber': 'TCS301126-ABCD-0001',
      'completedAt': soldAt,
      'revision': 0,
      'grandTotal': 20.0,
      'items': [],
    };
    final Device a = Device('A')..history = [sale];
    final Device b = Device('B');
    await runOn(a);
    expect((await col('sales').get()).docs, hasLength(1));

    // A refunds the sale (revision 1).
    await runOn(a, () async {
      History.historyNotifier.value = [
        {
          ...sale,
          'revision': 1,
          'isRefunded': true,
          'updatedAt': DateTime(2026, 11, 30, 11).toIso8601String(),
        },
      ];
    });
    final sales = await col('sales').get();
    final revisions = await col('saleRevisions').get();
    expect(sales.docs.single.data()['revision'], 0, reason: 'not overwritten');
    expect(revisions.docs.single.data()['revision'], 1);

    await runOn(b);
    final Map synced = b.history.single as Map;
    expect(synced['isRefunded'], isTrue);
    expect(synced['completedAt'], soldAt);
  });

  test('cash book entries are uploaded once each', () async {
    final Device a = Device('A');
    await runOn(a, () async {
      CashBook.instance.openShift(50);
    });
    await runOn(a);
    expect((await col('cashEntries').get()).docs, hasLength(1));

    await runOn(Device('B')..syncState = null);
    final Device b = Device('B');
    await runOn(b);
    expect(b.cash, hasLength(1));
  });

  test('old single catalogue document is carried over', () async {
    await col('data').doc('catalog').set({
      'json': AppJson.encode({
        'products': [shoes(6)],
        'discounts': [],
        'currencyCode': 'GBP',
      }),
    });
    final Device fresh = Device('fresh');
    await runOn(fresh);
    expect(fresh.products, hasLength(1));
    // …and stored the new way on the next upload.
    await runOn(fresh);
    final docs = (await col('products').get()).docs;
    expect(docs, hasLength(1));
    expect(docs.single.data()['stock'], 6);
  });

  test('only changes since the last sync are downloaded', () async {
    final Device a = Device('A')..products = [shoes(1)];
    await runOn(a);
    final DateTime? mark = (sync.debugState.marks['products']);
    expect(mark, isNotNull);
  });
}
