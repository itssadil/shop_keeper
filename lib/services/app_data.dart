import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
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
/// currency) so it survives restarts.
///
/// The screens still read and write the shared lists in `lists.dart`
/// directly. This class keeps those lists in sync with local storage:
/// - screens call [saveSoon] after important changes (sale, refund, edit);
/// - a light background check every few seconds catches any other edit;
/// - everything is flushed when the app goes to the background.
class AppData with WidgetsBindingObserver {
  AppData._();
  static final AppData instance = AppData._();

  static const int _schemaVersion = 1;

  String _namespace = LocalStore.localNamespace;
  bool _initialised = false;
  bool _accountLoaded = false;
  Timer? _debounce;
  Timer? _watcher;
  String? _lastSavedFingerprint;
  bool _saving = false;
  bool _saveAgain = false;
  DateTime? _updatedAt;

  /// Seed data from `lists.dart`, kept so a first offline run still starts
  /// with the demo catalogue.
  late final List _seedProducts = _deepCopyList(Products.products);
  late final List _seedDiscounts = _deepCopyList(Discounts.discounts);

  SnapshotListener? onSnapshotSaved;
  ProfileListener? onProfileSaved;

  /// Account whose data is loaded: `local` (offline) or a Firebase user id.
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

  void notifyRemoteChange() {
    remoteChanges.value++;
    saveSoon();
  }

  /// Opens local storage, restores the saved theme and starts autosave.
  Future<void> init() async {
    if (_initialised) return;
    // Touch the seeds before anything can change the lists.
    _seedProducts;
    _seedDiscounts;

    await LocalStore.instance.init();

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
  ///   the new account (used when an offline shop signs in for the first
  ///   time, so its data moves with it);
  /// - otherwise the offline namespace starts from the demo catalogue and a
  ///   signed-in account starts empty (its cloud data is pulled afterwards).
  Future<void> useAccount(
    String namespace, {
    bool adoptCurrentIfEmpty = false,
  }) async {
    await init();
    if (_accountLoaded) await saveNow();

    final bool adopt =
        adoptCurrentIfEmpty && _namespace == LocalStore.localNamespace;
    _namespace = namespace;
    _lastSavedFingerprint = null;

    final Map<String, dynamic>? stored = LocalStore.instance.readShopData(
      namespace,
    );
    _newOnThisDevice = stored == null;
    if (!adopt) CashBook.instance.load(const []); // never mix accounts
    if (stored != null) {
      applySnapshot(stored);
    } else if (!adopt) {
      _loadDefaults(withDemoCatalogue: namespace == LocalStore.localNamespace);
    }

    final Map<String, dynamic>? profileJson = LocalStore.instance
        .readStoreProfile(namespace);
    if (profileJson != null) {
      _setProfile(StoreProfile.fromJson(profileJson));
    } else if (!adopt) {
      _setProfile(const StoreProfile());
    } else {
      // Keep the offline shop's profile and store it for this account.
      await LocalStore.instance.writeStoreProfile(
        namespace,
        StoreProfileState.current.toJson(),
      );
    }

    _restoreCart(namespace);
    _accountLoaded = true;
    await saveNow(force: stored == null);
  }

  /// Leaves the current account: saves its data, then clears it from memory.
  Future<void> closeAccount() async {
    if (_accountLoaded) {
      await saveNow();
      await saveCartNow();
    }
    _accountLoaded = false;
    _namespace = LocalStore.localNamespace;
    _lastSavedFingerprint = null;
    Cart.cart.clear();
  }

  /// Schedules a save shortly; repeated calls are merged into one write.
  void saveSoon() {
    if (!_accountLoaded) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      saveNow();
    });
  }

  /// Writes the data now if anything changed since the last save.
  Future<void> saveNow({bool force = false}) async {
    if (!_accountLoaded || !LocalStore.instance.isReady) return;
    _debounce?.cancel();
    if (_saving) {
      _saveAgain = true;
      return;
    }
    _saving = true;
    try {
      final Map<String, dynamic> content = _content();
      final String fingerprint = AppJson.encode(content);
      if (!force && fingerprint == _lastSavedFingerprint) return;

      _updatedAt = DateTime.now();
      final Map<String, dynamic> snapshot = {
        ...content,
        'schemaVersion': _schemaVersion,
        'updatedAt': _updatedAt!.toIso8601String(),
      };
      await LocalStore.instance.writeShopDataEncoded(
        _namespace,
        AppJson.encode(snapshot),
      );
      _lastSavedFingerprint = fingerprint;

      final SnapshotListener? listener = onSnapshotSaved;
      if (listener != null) {
        // Cloud upload must never block or break local saving.
        unawaited(
          listener(_namespace, snapshot).catchError((Object e) {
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
    'history': _deepCopyList(History.historyNotifier.value),
    'currencyCode': Currencies.selectedCode,
    'cashEntries': CashBook.instance.toJsonList(),
  };

  /// Replaces the in-memory data with [data] (from local storage or cloud).
  void applySnapshot(Map<String, dynamic> data) {
    final dynamic products = data['products'];
    final dynamic discounts = data['discounts'];
    final dynamic history = data['history'];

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

    _updatedAt = DateTime.tryParse(data['updatedAt']?.toString() ?? '');
  }

  // ---------------------------------------------------------------------------
  // Unfinished cart
  // ---------------------------------------------------------------------------

  Timer? _cartDebounce;

  /// Saves the current cart shortly (merged with other quick changes).
  void saveCartSoon() {
    if (!_accountLoaded) return;
    _cartDebounce?.cancel();
    _cartDebounce = Timer(const Duration(milliseconds: 300), saveCartNow);
  }

  Future<void> saveCartNow() async {
    if (!_accountLoaded || !LocalStore.instance.isReady) return;
    _cartDebounce?.cancel();
    try {
      await LocalStore.instance.writeCart(_namespace, {
        'items': _deepCopyList(Cart.cart),
        'defaultDiscountApplied': Cart.defaultDiscountApplied,
      });
    } catch (e) {
      debugPrint('AppData: could not save the cart: $e');
    }
  }

  void _restoreCart(String namespace) {
    Cart.cart.clear();
    Cart.defaultDiscountApplied = false;
    final Map<String, dynamic>? saved = LocalStore.instance.readCart(namespace);
    if (saved == null) return;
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
    await LocalStore.instance.writeStoreProfile(_namespace, profile.toJson());
  }

  void _setProfile(StoreProfile profile) {
    StoreProfileState.notifier.value = profile;
    Currencies.selectByCode(profile.currencyCode);
  }

  void _loadDefaults({required bool withDemoCatalogue}) {
    Products.products
      ..clear()
      ..addAll(withDemoCatalogue ? _deepCopyList(_seedProducts) : const []);
    Discounts.discounts
      ..clear()
      ..addAll(
        withDemoCatalogue
            ? _deepCopyList(_seedDiscounts)
            : _deepCopyList(_seedDiscounts).where(
                (d) =>
                    d is Map &&
                    d['barcode'] == Discounts.additionalDiscountBarcode,
              ),
      );
    _ensureAdditionalDiscountRow();
    History.historyNotifier.value = [];
    CashBook.instance.load(const []);
    Cart.cart.clear();
    _updatedAt = null;
  }

  /// The cart relies on the "Additional Discount" row always existing.
  void _ensureAdditionalDiscountRow() {
    final bool exists = Discounts.discounts.any(
      (d) => d is Map && d['barcode'] == Discounts.additionalDiscountBarcode,
    );
    if (exists) return;
    final dynamic seed = _seedDiscounts.firstWhere(
      (d) => d is Map && d['barcode'] == Discounts.additionalDiscountBarcode,
      orElse: () => null,
    );
    if (seed is Map) {
      Discounts.discounts.insert(0, Map<String, dynamic>.from(seed));
    }
  }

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
