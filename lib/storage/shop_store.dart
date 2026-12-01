import 'package:shopkeeper/storage/shop_store_factory.dart'
    if (dart.library.io) 'package:shopkeeper/storage/shop_store_factory_io.dart';

/// One saved record (a product, discount, sale or cash book entry).
class StoredRow {
  const StoredRow(this.id, this.json, {this.sort = 0});

  final String id;
  final String json;

  /// Position in its list (products keep the order the owner sees).
  final int sort;
}

/// Changes to save in one atomic step.
class StoreChanges {
  final Map<String, List<StoredRow>> upserts = {};
  final Map<String, List<String>> deletes = {};
  final Map<String, String?> meta = {};

  bool get isEmpty =>
      upserts.values.every((l) => l.isEmpty) &&
      deletes.values.every((l) => l.isEmpty) &&
      meta.isEmpty;

  void upsert(String table, StoredRow row) =>
      upserts.putIfAbsent(table, () => []).add(row);

  void delete(String table, String id) =>
      deletes.putIfAbsent(table, () => []).add(id);
}

/// Local database for shop data, one row per record.
///
/// Only changed records are written, so saving stays fast however long the
/// sales history gets. Data is kept per account ("namespace").
///
/// - Android / Windows / Linux / macOS: SQLite.
/// - Web: the browser's storage, one entry per record.
abstract class ShopStore {
  static ShopStore? _instance;

  /// The store for this platform.
  static ShopStore get instance => _instance ??= createShopStore();

  /// Replaces the store (tests).
  static set instance(ShopStore store) => _instance = store;

  static const String products = 'products';
  static const String discounts = 'discounts';
  static const String members = 'members';
  static const String sales = 'sales';
  static const String cashEntries = 'cashEntries';

  Future<void> open();

  /// All rows of [table] for account [ns], ordered by `sort`.
  Future<List<StoredRow>> readTable(String ns, String table);

  Future<Map<String, String>> readMeta(String ns);

  /// True when anything is saved for [ns].
  Future<bool> hasData(String ns);

  /// Writes [changes] for [ns] all together (or not at all).
  Future<void> apply(String ns, StoreChanges changes);

  Future<void> close();
}
