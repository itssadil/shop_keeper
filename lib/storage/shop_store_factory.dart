import 'package:shopkeeper/storage/prefs_shop_store.dart';
import 'package:shopkeeper/storage/shop_store.dart';

/// Web: one browser-storage entry per record.
ShopStore createShopStore() => PrefsShopStore();
