import 'package:shopkeeper/storage/shop_store.dart';
import 'package:shopkeeper/storage/sqlite_shop_store.dart';

/// Android, Windows, Linux and macOS: SQLite.
ShopStore createShopStore() => SqliteShopStore();
