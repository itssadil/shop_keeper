import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shopkeeper/cart/parked_carts.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/services/data_schema.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/demo_data.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/storage/shop_store.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Receives every saved snapshot so it can be mirrored to the cloud.
typedef SnapshotListener = Future<void> Function(
  String namespace,
  Map<String, dynamic> snapshot,
);

typedef ProfileListener = Future<void> Function(
  String namespace,
  StoreProfile profile,
);

/// Loads and saves the shop's data (products, discounts, sales history,
/// cash book, currency) so it survives restarts.
///
/// The screens still read and write the shared lists in `lists.dart`
/// directly. This class keeps those lists in sync with the local database
/// ([ShopStore], one row per record):
/// - screens call [saveSoon] after important changes (sale, refund, edit);
/// - a light background check every few seconds catches any other edit;
/// - everything is flushed when the app goes to the background.
///
/// Only records that changed are written. Sales are compared by identity
/// first (a changed sale is always a new map), so a long history costs
/// almost nothing to check.
class AppData with WidgetsBindingObserver {
  AppData._();
  static final AppData instance = AppData._();

  static const int _schemaVersion = DataSchema.current;

  /// The schema version of this account's saved data when a newer app saved
  /// it (null normally). While set, nothing is written over that data.
  final ValueNotifier<int?> newerSchema = ValueNotifier<int?>(null);

  /// Account name used by demo mode. Its data lives in memory only.
  static const String demoNamespace = 'demo';

  /// Where the store's payment methods are kept on this device.
  static const String paymentMethodsMetaKey = 'paymentMethods';

  /// Where the store's membership policy is kept on this device.
  static const String membershipPolicyMetaKey = 'membershipPolicy';

  /// The product category records (synced on their own; see
  /// ProductCategories).
  static const String productCategoriesMetaKey = 'productCategories';

  /// Demo data is never written to the database, preferences or cloud.
  bool get _persistent => _namespace != demoNamespace;

  /// The demo store, built from the original sample data every time.
  void _loadDemo() {
    // The demo's payment methods, in memory only like everything else.
    PaymentMethods.load(
      PaymentMethods.starterList(const ['Bank Transfer', 'Mobile Wallet']),
      PaymentMethods.unsetStamp,
    );
    final DemoStore demo = DemoStore.build(
      products: DemoStore.sampleProducts(),
      discounts: DemoStore.sampleDiscounts(),
    );
    Products.products
      ..clear()
      ..addAll(demo.products);
    Discounts.discounts
      ..clear()
      ..addAll(demo.discounts);
    _ensureAdditionalDiscountRow();
    History.historyNotifier.value = demo.sales;
    Members.members.clear();
    Membership.policy.value = const MembershipPolicy();
    ProductCategories.load(null);
    Cart.member = null;
    CashBook.instance.load(const []);
    Cart.cart.clear();
    Cart.defaultDiscountApplied = false;
    ParkedCarts.load(const []);
    _newOnThisDevice = false;
    _updatedAt = null;
    _setProfile(demo.profile);
  }

  String _namespace = LocalStore.localNamespace;
  bool _initialised = false;
  bool _accountLoaded = false;
  Timer? _debounce;
  Timer? _watcher;
  bool _saving = false;

  // What is already in the database, to write only what changed.
  final Map<String, Map<String, String>> _savedJson = {};
  final Map<String, Map<String, int>> _savedSort = {};
  final Map<String, Object> _savedSaleObjects = {};
  final Map<String, String> _savedMeta = {};

  void _resetSavedState() {
    _savedJson.clear();
    _savedSort.clear();
    _savedSaleObjects.clear();
    _savedMeta.clear();
  }

  bool _saveAgain = false;
  DateTime? _updatedAt;

  SnapshotListener? onSnapshotSaved;
  ProfileListener? onProfileSaved;

  /// Account whose data is loaded: `local` (a new store being set up), `demo`, or a
  /// Firebase user id.
  String get namespace => _namespace;
  bool get isAccountLoaded => _accountLoaded;
  DateTime? get updatedAt => _updatedAt;

  /// True when this account had no saved data on this device when it was
  /// loaded. Cloud sync then prefers the cloud catalogue over local data.
  bool get isNewOnThisDevice => _newOnThisDevice;
  bool _newOnThisDevice = false;

  void markSynced() => _newOnThisDevice = false;

  /// Bumped whenever data arrives from another device, so screens that show
  /// products, discounts or sales can refresh.
  final ValueNotifier<int> remoteChanges = ValueNotifier<int>(0);

  /// Bumped after every save that changed something, so views of the
  /// whole store (e.g. the storage estimate) can refresh.
  final ValueNotifier<int> dataSaved = ValueNotifier<int>(0);

  /// The Primary color (Profile): restored from this device, and saved
  /// here whenever it changes, like light/dark. Safe to call again.
  static void bindPrimaryColor() {
    AppTheme.accent.removeListener(_savePrimaryColor);
    AppTheme.accent.value = AccentColors.byId(LocalStore.instance.primaryColor);
    AppTheme.accent.addListener(_savePrimaryColor);
  }

  static void _savePrimaryColor() =>
      LocalStore.instance.setPrimaryColor(AppTheme.accent.value.id);

  void notifyRemoteChange() {
    remoteChanges.value++;
    saveSoon();
  }

  /// Opens local storage, restores the saved theme and starts autosave.
  Future<void> init() async {
    if (_initialised) return;
    // Editing payment methods saves the store (and syncs it).
    PaymentMethods.onChanged = saveSoon;
    ParkedCarts.onChanged = saveCartSoon;
    await LocalStore.instance.init();
    await ShopStore.instance.open();

    final String? savedTheme = LocalStore.instance.themeMode;
    if (savedTheme != null) {
      AppTheme.mode.value = ThemeMode.values.firstWhere(
        (m) => m.name == savedTheme,
        orElse: () => ThemeMode.system,
      );
    }
    AppTheme.mode.addListener(() {
      LocalStore.instance.setThemeMode(AppTheme.mode.value.name);
    });
    bindPrimaryColor();

    History.historyNotifier.addListener(saveSoon);
    CashBook.instance.entries.addListener(saveSoon);
    WidgetsBinding.instance.addObserver(this);
    _watcher = Timer.periodic(const Duration(seconds: 5), (_) => saveSoon());
    _initialised = true;
  }

  /// Loads the data saved for [namespace] into the shared lists.
  ///
  /// When the account has no local data yet:
  /// - [adoptCurrentIfEmpty] keeps whatever is loaded now and saves it under
  ///   the new account (used when a new store finishes setup by signing
  ///   in, so its details move with it);
  /// - otherwise the store starts empty (a signed-in account's cloud data
  ///   is pulled afterwards).
  Future<void> useAccount(
    String namespace, {
    bool adoptCurrentIfEmpty = false,
  }) async {
    await init();
    await ShopStore.instance.open(); // no-op when already open
    if (_accountLoaded) await saveNow();

    final bool adopt =
        adoptCurrentIfEmpty && _namespace == LocalStore.localNamespace;
    _namespace = namespace;
    _resetSavedState();
    newerSchema.value = null;

    if (namespace == demoNamespace) {
      // The demo always starts from the same original data and is never
      // written anywhere, so nothing from a demo session survives.
      _loadDemo();
      _accountLoaded = true;
      return;
    }

    // Saved in the database, or (older versions) in one JSON blob that is
    // moved into the database on this first load.
    final bool inDatabase = await ShopStore.instance.hasData(namespace);
    final Map<String, dynamic>? legacy = inDatabase
        ? null
        : LocalStore.instance.readShopData(namespace);
    final bool stored = inDatabase || legacy != null;
    _newOnThisDevice = !stored;
    if (!adopt) CashBook.instance.load(const []); // never mix accounts
    if (inDatabase) {
      await _loadFromStore(namespace);
    } else if (legacy != null) {
      applySnapshot(legacy);
    } else if (!adopt) {
      // A new real store starts empty (the demo has its own sample data).
      _loadDefaults();
    }

    final Map<String, dynamic>? profileJson = LocalStore.instance
        .readStoreProfile(namespace);
    if (profileJson != null) {
      _setProfile(StoreProfile.fromJson(profileJson));
    } else if (!adopt) {
      _setProfile(const StoreProfile());
    } else {
      // Keep the new store's profile and store it for this account.
      await LocalStore.instance.writeStoreProfile(
        namespace,
        StoreProfileState.current.toJson(),
      );
    }

    _restoreCart(namespace);
    _accountLoaded = true;
    // Bronze / Gold cards past their expiry go back to Blue.
    Membership.expireDue();
    await _adoptLegacyCategories();
    await saveNow(force: !stored);
    if (legacy != null && await ShopStore.instance.hasData(namespace)) {
      await LocalStore.instance.removeShopData(namespace);
    }
  }

  /// Reads [namespace]'s records from the database into the shared lists.
  Future<void> _loadFromStore(String namespace) async {
    final ShopStore store = ShopStore.instance;

    Future<List<Map<String, dynamic>>> rows(String table) async {
      final List<Map<String, dynamic>> out = [];
      final Map<String, String> json = _savedJson.putIfAbsent(table, () => {});
      final Map<String, int> sort = _savedSort.putIfAbsent(table, () => {});
      for (final StoredRow row in await store.readTable(namespace, table)) {
        final dynamic value = AppJson.decode(row.json);
        if (value is! Map<String, dynamic>) continue;
        out.add(value);
        json[row.id] = row.json;
        sort[row.id] = row.sort;
      }
      return out;
    }

    final List<Map<String, dynamic>> products = await rows(ShopStore.products);
    final List<Map<String, dynamic>> discounts = await rows(
      ShopStore.discounts,
    );
    final List<Map<String, dynamic>> members = await rows(ShopStore.members);
    final List<Map<String, dynamic>> sales = await rows(ShopStore.sales);
    final List<Map<String, dynamic>> cash = await rows(ShopStore.cashEntries);
    final Map<String, String> meta = await store.readMeta(namespace);
    if (DataSchema.isNewer(meta[DataSchema.key])) {
      newerSchema.value = DataSchema.versionOf(meta[DataSchema.key]);
      debugPrint('AppData: data saved by a newer app; not writing over it.');
    }

    Products.products
      ..clear()
      ..addAll(products.map(_cleanCatalogueRow));
    Discounts.discounts
      ..clear()
      ..addAll(discounts.map(_cleanCatalogueRow));
    _ensureAdditionalDiscountRow();
    Members.members
      ..clear()
      ..addAll(members);
    Membership.policy.value =
        MembershipPolicy.decode(meta[membershipPolicyMetaKey]) ??
        const MembershipPolicy();
    ProductCategories.load(meta[productCategoriesMetaKey]);

    DateTime soldAt(Map s) {
      final dynamic v = s['completedAt'] ?? s['originalDate'];
      return v is DateTime
          ? v
          : (DateTime.tryParse(v?.toString() ?? '') ?? DateTime(2000));
    }

    sales.sort((a, b) => soldAt(b).compareTo(soldAt(a)));
    History.historyNotifier.value = sales;
    for (final Map<String, dynamic> sale in sales) {
      _savedSaleObjects[SyncLogic.saleId(sale)] = sale;
    }
    CashBook.instance.load(cash);

    // Payment methods are kept with the store (and synced to its store
    // database). Older stores start from what their sales used; that list
    // is stamped "unset", so a list already in the store database wins.
    final (List<PaymentMethod>, DateTime)? methods = PaymentMethods.decode(
      meta[paymentMethodsMetaKey],
    );
    if (methods != null) {
      PaymentMethods.load(methods.$1, methods.$2);
    } else {
      PaymentMethods.load(
        _paymentMethodsFromSales(),
        PaymentMethods.unsetStamp,
      );
    }

    _savedMeta.addAll(meta);
    final String? currency = meta['currencyCode'];
    if (currency != null) Currencies.selectByCode(currency);
    _updatedAt = DateTime.tryParse(meta['updatedAt'] ?? '');
  }

  /// Leaves the current account: saves its data, then clears it from memory.
  Future<void> closeAccount() async {
    final bool wasDemo = _namespace == demoNamespace;
    if (_accountLoaded && !wasDemo) {
      await saveNow();
      await saveCartNow();
    }
    // Nothing of this account stays in memory: the next account (or the
    // demo) never sees its products, sales, cash book or settings.
    _loadDefaults();
    _setProfile(const StoreProfile());
    PaymentMethods.reset();
    _accountLoaded = false;
    _namespace = LocalStore.localNamespace;
    _resetSavedState();
    Cart.cart.clear();
    ParkedCarts.load(const []);
    newerSchema.value = null;
  }

  /// Schedules a save shortly; repeated calls are merged into one write.
  void saveSoon() {
    if (!_accountLoaded || !_persistent) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      saveNow();
    });
  }

  /// Writes every record that changed since the last save.
  Future<void> saveNow({bool force = false}) async {
    if (!_accountLoaded || !_persistent || !LocalStore.instance.isReady) {
      return;
    }
    // Never overwrite data a newer app saved with this app's older shape.
    if (newerSchema.value != null) return;
    _debounce?.cancel();
    if (_saving) {
      _saveAgain = true;
      return;
    }
    _saving = true;
    try {
      final StoreChanges changes = StoreChanges();
      final _PendingCache cache = _PendingCache();

      SyncLogic.ensureIds(Products.products, SyncLogic.productIdKey, 'p');
      SyncLogic.ensureIds(Members.members, Membership.idKey, 'm');
      SyncLogic.ensureIds(Discounts.discounts, SyncLogic.discountIdKey, 'd');
      _diffCatalogue(
        changes,
        cache,
        ShopStore.products,
        Products.products,
        SyncLogic.productIdKey,
      );
      _diffCatalogue(
        changes,
        cache,
        ShopStore.discounts,
        Discounts.discounts,
        SyncLogic.discountIdKey,
      );
      _diffCatalogue(
        changes,
        cache,
        ShopStore.members,
        Members.members,
        Membership.idKey,
      );
      _diffSales(changes, cache);
      _diffCash(changes, cache);

      final String currency = Currencies.selectedCode;
      if (_savedMeta['currencyCode'] != currency) {
        changes.meta['currencyCode'] = currency;
      }
      final String methods = PaymentMethods.encode();
      if (_savedMeta[paymentMethodsMetaKey] != methods) {
        changes.meta[paymentMethodsMetaKey] = methods;
      }
      final String policy = Membership.policy.value.encode();
      if (_savedMeta[membershipPolicyMetaKey] != policy) {
        changes.meta[membershipPolicyMetaKey] = policy;
      }
      final String categories = ProductCategories.encode();
      if (_savedMeta[productCategoriesMetaKey] != categories) {
        changes.meta[productCategoriesMetaKey] = categories;
      }
      if (changes.isEmpty && !force) return;

      _updatedAt = DateTime.now();
      changes.meta['updatedAt'] = _updatedAt!.toIso8601String();
      changes.meta['schemaVersion'] = '$_schemaVersion';
      await ShopStore.instance.apply(_namespace, changes);
      cache.commitTo(this, changes);
      dataSaved.value++;

      final SnapshotListener? listener = onSnapshotSaved;
      if (listener != null) {
        // Cloud upload must never block or break local saving.
        unawaited(
          listener(_namespace, const {}).catchError((Object e) {
            debugPrint('AppData: cloud sync failed: $e');
          }),
        );
      }
    } catch (e) {
      debugPrint('AppData: save failed: $e');
    } finally {
      _saving = false;
      if (_saveAgain) {
        _saveAgain = false;
        saveSoon();
      }
    }
  }

  void _diffCatalogue(
    StoreChanges changes,
    _PendingCache cache,
    String table,
    List rows,
    String idKey,
  ) {
    final Map<String, String> savedJson = _savedJson[table] ?? const {};
    final Map<String, int> savedSort = _savedSort[table] ?? const {};
    final Set<String> seen = {};
    for (int i = 0; i < rows.length; i++) {
      final dynamic row = rows[i];
      if (row is! Map) continue;
      final String id = row[idKey]?.toString() ?? '';
      if (id.isEmpty || !seen.add(id)) continue;
      final String json = AppJson.encode(row);
      if (savedJson[id] != json || savedSort[id] != i) {
        changes.upsert(table, StoredRow(id, json, sort: i));
        cache.json(table)[id] = json;
        cache.sort(table)[id] = i;
      }
    }
    for (final String id in savedJson.keys) {
      if (!seen.contains(id)) changes.delete(table, id);
    }
  }

  void _diffSales(StoreChanges changes, _PendingCache cache) {
    final Map<String, String> savedJson =
        _savedJson[ShopStore.sales] ?? const {};
    final Set<String> seen = {};
    for (final dynamic sale in History.historyNotifier.value) {
      if (sale is! Map) continue;
      final String id = SyncLogic.saleId(sale);
      if (!seen.add(id)) continue;
      // A changed sale is always a new map, so an identical object is
      // unchanged and needs no encoding at all.
      if (identical(_savedSaleObjects[id], sale)) continue;
      final String json = AppJson.encode(sale);
      cache.saleObjects[id] = sale;
      if (savedJson[id] != json) {
        changes.upsert(ShopStore.sales, StoredRow(id, json));
        cache.json(ShopStore.sales)[id] = json;
      }
    }
    for (final String id in savedJson.keys) {
      if (!seen.contains(id)) changes.delete(ShopStore.sales, id);
    }
  }

  void _diffCash(StoreChanges changes, _PendingCache cache) {
    final Map<String, String> savedJson =
        _savedJson[ShopStore.cashEntries] ?? const {};
    final Set<String> seen = {};
    for (final entry in CashBook.instance.entries.value) {
      seen.add(entry.id);
      if (savedJson.containsKey(entry.id)) continue; // entries never change
      final String json = AppJson.encode(entry.toJson());
      changes.upsert(ShopStore.cashEntries, StoredRow(entry.id, json));
      cache.json(ShopStore.cashEntries)[entry.id] = json;
    }
    for (final String id in savedJson.keys) {
      if (!seen.contains(id)) changes.delete(ShopStore.cashEntries, id);
    }
  }

  /// The current data as a JSON-safe map (DateTimes are kept as DateTime and
  /// tagged by [AppJson] when encoded).
  Map<String, dynamic> snapshot() => {
    ..._content(),
    'schemaVersion': _schemaVersion,
    'updatedAt': (_updatedAt ?? DateTime.now()).toIso8601String(),
  };

  Map<String, dynamic> _content() => {
    'products': _deepCopyList(Products.products),
    'discounts': _deepCopyList(Discounts.discounts),
    'members': _deepCopyList(Members.members),
    'history': _deepCopyList(History.historyNotifier.value),
    'currencyCode': Currencies.selectedCode,
    'cashEntries': CashBook.instance.toJsonList(),
    productCategoriesMetaKey: ProductCategories.encode(),
  };

  /// Categories kept in the store profile by an earlier version: moved
  /// into the synced category records once, then cleared from the profile
  /// (so a category deleted later never comes back from it).
  Future<void> _adoptLegacyCategories() async {
    final List<String> legacy = StoreProfileState.current.productCategories;
    if (legacy.isEmpty) return;
    ProductCategories.adoptLegacy(legacy);
    await saveStoreProfile(
      StoreProfileState.current.copyWith(productCategories: const []),
    );
  }

  /// Replaces the in-memory data with [data] (from local storage or cloud).
  void applySnapshot(Map<String, dynamic> raw) {
    final Map<String, dynamic> data;
    try {
      data = DataSchema.migrate(raw);
    } on SchemaTooNewException catch (e) {
      newerSchema.value = e.version;
      debugPrint('AppData: $e');
      return;
    }
    final dynamic products = data['products'];
    final dynamic discounts = data['discounts'];
    final dynamic history = data['history'];
    final dynamic members = data['members'];
    if (members is List) {
      Members.members
        ..clear()
        ..addAll(members.whereType<Map>().map(Map<String, dynamic>.from));
    }

    if (products is List) {
      Products.products
        ..clear()
        ..addAll(products.whereType<Map>().map(_cleanCatalogueRow));
    }
    if (discounts is List) {
      Discounts.discounts
        ..clear()
        ..addAll(discounts.whereType<Map>().map(_cleanCatalogueRow));
      _ensureAdditionalDiscountRow();
    }
    if (history is List) {
      History.historyNotifier.value = history
          .whereType<Map>()
          .map((s) => Map<String, dynamic>.from(s))
          .toList();
    }
    final String? currency = data['currencyCode']?.toString();
    if (currency != null) Currencies.selectByCode(currency);
    if (data.containsKey('cashEntries')) {
      CashBook.instance.load(data['cashEntries']);
    }
    if (data.containsKey(productCategoriesMetaKey)) {
      ProductCategories.load(data[productCategoriesMetaKey]?.toString());
    }

    _updatedAt = DateTime.tryParse(data['updatedAt']?.toString() ?? '');
  }

  // ---------------------------------------------------------------------------
  // Unfinished cart
  // ---------------------------------------------------------------------------

  Timer? _cartDebounce;

  /// Saves the current cart shortly (merged with other quick changes).
  void saveCartSoon() {
    if (!_accountLoaded || !_persistent) return;
    _cartDebounce?.cancel();
    _cartDebounce = Timer(const Duration(milliseconds: 300), saveCartNow);
  }

  Future<void> saveCartNow() async {
    if (!_accountLoaded || !_persistent || !LocalStore.instance.isReady) return;
    _cartDebounce?.cancel();
    try {
      await LocalStore.instance.writeCart(_namespace, {
        DataSchema.key: DataSchema.current,
        'items': _deepCopyList(Cart.cart),
        'defaultDiscountApplied': Cart.defaultDiscountApplied,
        'parked': ParkedCarts.toJsonList(),
      });
    } catch (e) {
      debugPrint('AppData: could not save the cart: $e');
    }
  }

  void _restoreCart(String namespace) {
    Cart.cart.clear();
    Cart.defaultDiscountApplied = false;
    ParkedCarts.load(const []);
    final Map<String, dynamic>? stored = LocalStore.instance.readCart(
      namespace,
    );
    if (stored == null) return;
    final Map<String, dynamic> saved;
    try {
      saved = DataSchema.migrate(stored);
    } on SchemaTooNewException catch (e) {
      debugPrint('AppData: saved cart skipped: $e');
      return;
    }
    ParkedCarts.load(saved['parked']);
    final dynamic items = saved['items'];
    if (items is List) {
      Cart.cart.addAll(items.whereType<Map>().map(Map<String, dynamic>.from));
    }
    Cart.defaultDiscountApplied = saved['defaultDiscountApplied'] == true;
  }

  /// Saves the store profile locally (and to the cloud when signed in).
  Future<void> saveStoreProfile(StoreProfile profile) async {
    final StoreProfile stamped = profile.copyWith(updatedAt: DateTime.now());
    _setProfile(stamped);
    if (!_persistent) return; // demo: in memory only
    await LocalStore.instance.writeStoreProfile(_namespace, stamped.toJson());
    saveSoon(); // currency may have changed

    final ProfileListener? listener = onProfileSaved;
    if (listener != null) {
      try {
        await listener(_namespace, stamped);
      } catch (e) {
        debugPrint('AppData: cloud profile save failed: $e');
      }
    }
  }

  /// Applies a profile that came from the cloud, keeping a local copy.
  Future<void> applyRemoteProfile(StoreProfile profile) async {
    _setProfile(profile);
    // From a device on an older version (categories in the profile).
    if (ProductCategories.adoptLegacy(profile.productCategories)) saveSoon();
    if (!_persistent) return;
    await LocalStore.instance.writeStoreProfile(_namespace, profile.toJson());
  }

  void _setProfile(StoreProfile profile) {
    StoreProfileState.notifier.value = profile;
    Currencies.selectByCode(profile.currencyCode);
  }

  /// An empty store: no products, only the Additional Discount row.
  void _loadDefaults() {
    PaymentMethods.reset(); // a new store starts with Cash and Card
    Products.products.clear();
    Discounts.discounts
      ..clear()
      ..add(Discounts.additionalDiscountRow());
    _ensureAdditionalDiscountRow();
    History.historyNotifier.value = [];
    CashBook.instance.load(const []);
    Cart.cart.clear();
    Cart.member = null;
    ParkedCarts.load(const []);
    Members.members.clear();
    Membership.policy.value = const MembershipPolicy();
    ProductCategories.load(null);
    _updatedAt = null;
  }

  /// The cart relies on the "Additional Discount" row always existing.
  void _ensureAdditionalDiscountRow() {
    final bool exists = Discounts.discounts.any(
      (d) => d is Map && d['barcode'] == Discounts.additionalDiscountBarcode,
    );
    if (!exists) {
      Discounts.discounts.insert(0, Discounts.additionalDiscountRow());
    }
  }

  /// Payment methods for a store saved before they were kept with the
  /// store: the starter methods plus every method its past sales used.
  List<PaymentMethod> _paymentMethodsFromSales() => PaymentMethods.starterList([
    for (final dynamic s in History.historyNotifier.value)
      if (s is Map && (s['paymentMethod']?.toString().trim() ?? '').isNotEmpty)
        s['paymentMethod'].toString(),
  ]);

  /// Saved catalogue rows should not come back looking selected in a cart.
  Map<String, dynamic> _cleanCatalogueRow(Map row) {
    final Map<String, dynamic> copy = Map<String, dynamic>.from(row);
    copy['isSelected'] = false;
    if (copy.containsKey('quantity')) copy['quantity'] = 1;
    return copy;
  }

  static List _deepCopyList(List source) {
    final dynamic copy = AppJson.fromJsonSafe(AppJson.toJsonSafe(source));
    return copy is List ? copy : <dynamic>[];
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      saveNow();
      saveCartNow();
    }
  }

  /// Only for tests.
  @visibleForTesting
  void disposeForTest() {
    _watcher?.cancel();
    _debounce?.cancel();
  }
}

/// Changes computed during a save, recorded as "saved" only after the
/// database write succeeds.
class _PendingCache {
  final Map<String, Map<String, String>> _json = {};
  final Map<String, Map<String, int>> _sort = {};
  final Map<String, Object> saleObjects = {};

  Map<String, String> json(String table) => _json.putIfAbsent(table, () => {});
  Map<String, int> sort(String table) => _sort.putIfAbsent(table, () => {});

  void commitTo(AppData data, StoreChanges changes) {
    _json.forEach((t, m) => data._savedJson.putIfAbsent(t, () => {}).addAll(m));
    _sort.forEach((t, m) => data._savedSort.putIfAbsent(t, () => {}).addAll(m));
    data._savedSaleObjects.addAll(saleObjects);
    changes.deletes.forEach((table, ids) {
      for (final String id in ids) {
        data._savedJson[table]?.remove(id);
        data._savedSort[table]?.remove(id);
        if (table == ShopStore.sales) data._savedSaleObjects.remove(id);
      }
    });
    changes.meta.forEach((k, v) {
      if (v == null) {
        data._savedMeta.remove(k);
      } else {
        data._savedMeta[k] = v;
      }
    });
  }
}
