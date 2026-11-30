import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/services/json_codec.dart';

/// How the app is being used when nobody is signed in.
enum SessionMode {
  /// Nothing chosen yet: show the welcome screen.
  none,

  /// A real store kept on this device (set up but not yet linked to the
  /// cloud, or device-only where sign-in isn't available).
  local,

  /// The demo store (nothing is saved).
  demo,
}

/// Thin wrapper around [SharedPreferences].
///
/// Shop data is kept per account ("namespace"): `local` for offline use, or
/// the Firebase user id once someone signs in. That way switching Google
/// accounts never mixes one store's products and sales into another's.
class LocalStore {
  LocalStore._();
  static final LocalStore instance = LocalStore._();

  static const String localNamespace = 'local';

  // App-wide keys (not tied to an account).
  static const String _firebaseConfigKey = 'firebase.userConfig.v1';
  static const String _offlineModeKey = 'session.offlineMode';
  static const String _themeModeKey = 'settings.themeMode';

  SharedPreferences? _prefs;

  bool get isReady => _prefs != null;

  Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  SharedPreferences get _p {
    final SharedPreferences? prefs = _prefs;
    if (prefs == null) {
      throw StateError('LocalStore.init() must be awaited before use.');
    }
    return prefs;
  }

  // ---------------------------------------------------------------------------
  // Generic JSON helpers
  // ---------------------------------------------------------------------------

  dynamic readJson(String key) {
    final String? raw = _prefs?.getString(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      return AppJson.decode(raw);
    } catch (e) {
      debugPrint('LocalStore: could not read "$key": $e');
      return null;
    }
  }

  Future<void> writeJson(String key, Object? value) async {
    if (value == null) {
      await _p.remove(key);
    } else {
      await _p.setString(key, AppJson.encode(value));
    }
  }

  Future<void> writeRawString(String key, String value) =>
      _p.setString(key, value);

  // ---------------------------------------------------------------------------
  // Per-account shop data
  // ---------------------------------------------------------------------------

  static String _dataKey(String ns) => 'shop.$ns.data.v1';
  static String _profileKey(String ns) => 'shop.$ns.storeProfile.v1';

  Map<String, dynamic>? readShopData(String ns) {
    final dynamic data = readJson(_dataKey(ns));
    return data is Map<String, dynamic> ? data : null;
  }

  /// [encoded] is the already-encoded JSON (see [AppJson.encode]) so the
  /// caller can reuse it for change detection without encoding twice.
  Future<void> writeShopDataEncoded(String ns, String encoded) =>
      writeRawString(_dataKey(ns), encoded);

  /// Removes the old single-blob save once it has moved into the database.
  Future<void> removeShopData(String ns) => _p.remove(_dataKey(ns));

  static String _cartKey(String ns) => 'shop.$ns.cart.v1';

  /// The unfinished sale on this device (never synced: a cart belongs to
  /// one till).
  Map<String, dynamic>? readCart(String ns) {
    final dynamic data = readJson(_cartKey(ns));
    return data is Map<String, dynamic> ? data : null;
  }

  Future<void> writeCart(String ns, Map<String, dynamic> cart) =>
      writeJson(_cartKey(ns), cart);

  Map<String, dynamic>? readStoreProfile(String ns) {
    final dynamic data = readJson(_profileKey(ns));
    return data is Map<String, dynamic> ? data : null;
  }

  Future<void> writeStoreProfile(String ns, Map<String, dynamic> profile) =>
      writeJson(_profileKey(ns), profile);

  // ---------------------------------------------------------------------------
  // App-wide settings
  // ---------------------------------------------------------------------------

  Map<String, dynamic>? readFirebaseConfig() {
    final dynamic data = readJson(_firebaseConfigKey);
    return data is Map<String, dynamic> ? data : null;
  }

  Future<void> writeFirebaseConfig(Map<String, dynamic>? config) =>
      writeJson(_firebaseConfigKey, config);

  static const String _deviceIdKey = 'device.id';
  static const String _deviceNameKey = 'device.name';

  /// A random id for this install, created on first use. Used to keep each
  /// till's cash drawer and receipt numbers apart.
  String get deviceId {
    final SharedPreferences prefs = _p;
    String? id = prefs.getString(_deviceIdKey);
    if (id == null || id.isEmpty) {
      final Random rng = Random.secure();
      const String chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
      id = List.generate(10, (_) => chars[rng.nextInt(chars.length)]).join();
      prefs.setString(_deviceIdKey, id);
    }
    return id;
  }

  /// Friendly till name shown on receipts and reports ("Till 1").
  String get deviceName => _prefs?.getString(_deviceNameKey) ?? '';

  Future<void> setDeviceName(String name) =>
      _p.setString(_deviceNameKey, name.trim());

  static const String _sessionModeKey = 'session.mode';
  static const String _cloudSkippedKey = 'session.cloudSetupSkipped';

  /// How the app was last used when nobody is signed in. Older versions
  /// stored only "offline mode", which becomes [SessionMode.local].
  SessionMode get sessionMode {
    final String? raw = _prefs?.getString(_sessionModeKey);
    if (raw != null) {
      return SessionMode.values.firstWhere(
        (m) => m.name == raw,
        orElse: () => SessionMode.none,
      );
    }
    return (_prefs?.getBool(_offlineModeKey) ?? false)
        ? SessionMode.local
        : SessionMode.none;
  }

  Future<void> setSessionMode(SessionMode mode) async {
    await _p.setString(_sessionModeKey, mode.name);
    await _p.remove(_offlineModeKey);
  }

  /// The owner chose to keep a store on this device only (where cloud
  /// sign-in isn't available).
  bool get cloudSetupSkipped => _prefs?.getBool(_cloudSkippedKey) ?? false;

  Future<void> setCloudSetupSkipped(bool value) =>
      _p.setBool(_cloudSkippedKey, value);

  String? get themeMode => _prefs?.getString(_themeModeKey);

  Future<void> setThemeMode(String value) =>
      _p.setString(_themeModeKey, value);
}
