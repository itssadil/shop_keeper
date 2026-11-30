import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/storage/shop_store.dart';
import 'package:shopkeeper/storage/sqlite_shop_store.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Counts what each save writes.
class CountingStore implements ShopStore {
  CountingStore(this.inner);
  final ShopStore inner;
  final List<StoreChanges> applied = [];

  @override
  Future<void> open() => inner.open();
  @override
  Future<List<StoredRow>> readTable(String ns, String table) =>
      inner.readTable(ns, table);
  @override
  Future<Map<String, String>> readMeta(String ns) => inner.readMeta(ns);
  @override
  Future<bool> hasData(String ns) => inner.hasData(ns);
  @override
  Future<void> apply(String ns, StoreChanges changes) {
    applied.add(changes);
    return inner.apply(ns, changes);
  }

  @override
  Future<void> close() => inner.close();

  int rowsWritten(String table) =>
      applied.fold(0, (n, c) => n + (c.upserts[table]?.length ?? 0));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late CountingStore store;
  final AppData data = AppData.instance;
  const String ns = 'local';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    store = CountingStore(
      SqliteShopStore(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfiNoIsolate,
      ),
    );
    ShopStore.instance = store;
    await data.closeAccount();
  });

  tearDown(() => data.disposeForTest());

  test('SQLite store: upsert, read in order, delete, meta', () async {
    final ShopStore s = SqliteShopStore(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    await s.open();
    final StoreChanges c = StoreChanges()
      ..upsert('products', const StoredRow('b', '{"n":2}', sort: 1))
      ..upsert('products', const StoredRow('a', '{"n":1}', sort: 0))
      ..meta['currencyCode'] = 'GBP';
    await s.apply('shop1', c);
    expect((await s.readTable('shop1', 'products')).map((r) => r.id), [
      'a',
      'b',
    ]);
    expect(await s.hasData('other'), isFalse);
    expect((await s.readMeta('shop1'))['currencyCode'], 'GBP');

    await s.apply('shop1', StoreChanges()..delete('products', 'a'));
    expect((await s.readTable('shop1', 'products')).single.id, 'b');
    await s.close();
  });

  test('shop data survives a reload through the database', () async {
    await data.useAccount(ns); // a new store starts empty
    expect(Products.products, isEmpty);
    Products.products.addAll(sampleProducts());

    final int productCount = Products.products.length;
    History.historyNotifier.value = [
      {
        'id': 's1',
        'receiptNumber': 'R1',
        'completedAt': DateTime(2026, 11, 30, 10),
        'grandTotal': 12.5,
      },
    ];
    CashBook.instance.openShift(40);
    await data.saveNow();

    await data.closeAccount();
    Products.products.clear();
    History.historyNotifier.value = [];
    CashBook.instance.load(const []);

    await data.useAccount(ns);
    expect(Products.products, hasLength(productCount));
    final Map sale = History.historyNotifier.value.single as Map;
    expect(sale['completedAt'], DateTime(2026, 11, 30, 10));
    expect(CashBook.instance.entries.value, hasLength(1));
  });

  test('a save writes only the records that changed', () async {
    await data.useAccount(ns);
    Products.products
      ..clear()
      ..addAll(sampleProducts());
    History.historyNotifier.value = [
      for (int i = 0; i < 200; i++)
        {
          'id': 's$i',
          'completedAt': DateTime(2026, 1, 1).add(Duration(hours: i)),
          'grandTotal': i.toDouble(),
        },
    ];
    await data.saveNow();
    store.applied.clear();

    // One new sale and one stock change.
    History.historyNotifier.value = [
      {'id': 'new', 'completedAt': DateTime(2026, 12, 1), 'grandTotal': 1.0},
      ...History.historyNotifier.value,
    ];
    final Map first = Products.products.first as Map;
    Products.products[0] = {...first, 'stock': 99};
    await data.saveNow();

    expect(store.rowsWritten(ShopStore.sales), 1);
    expect(store.rowsWritten(ShopStore.products), 1);

    store.applied.clear();
    await data.saveNow();
    expect(store.applied, isEmpty, reason: 'nothing changed');
  });

  test('old single-blob saves move into the database', () async {
    await LocalStore.instance.writeRawString(
      'shop.legacy-shop.data.v1',
      AppJson.encode({
        'products': [
          {'name': 'Kept item', 'barcode': 'K1', 'price': 3.0, 'stock': 7},
        ],
        'discounts': [],
        'history': [],
        'currencyCode': 'EUR',
      }),
    );
    const String legacyNs = 'legacy-shop';
    await data.useAccount(legacyNs);
    expect((Products.products.single as Map)['name'], 'Kept item');
    expect(await store.hasData(legacyNs), isTrue);
    expect(
      LocalStore.instance.readShopData(legacyNs),
      isNull,
      reason: 'the old blob is removed after moving',
    );
  });
}

List<Map<String, dynamic>> sampleProducts() => [
  for (int i = 0; i < 4; i++)
    {'name': 'Item $i', 'barcode': 'B$i', 'price': 2.0 + i, 'stock': 10},
];
