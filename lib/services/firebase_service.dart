import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shopkeeper/models/firebase_user_config.dart';
import 'package:shopkeeper/services/app_hardening.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/shopkeeper_firebase_config.dart';

/// Whether Firebase is running. Every shop uses its own Firebase project;
/// the app has no shared one.
enum FirebaseSource {
  /// Not connected: no settings saved on this device, or they failed.
  none,

  /// Connected with the settings the shop owner entered.
  userConfig,
}

@immutable
class FirebaseStatus {
  const FirebaseStatus({
    required this.source,
    this.projectId,
    this.message,
    this.userConfigError,
  });

  final FirebaseSource source;
  final String? projectId;

  /// Why Firebase is unavailable, when [source] is [FirebaseSource.none].
  final String? message;

  /// Set when a saved user config failed and the app fell back.
  final String? userConfigError;

  bool get isReady => source != FirebaseSource.none;
}

/// Runs the two Firebase projects the app talks to:
///
/// - the **Shopkeeper database** ([registryApp]): the app's own project,
///   the default Firebase app. Shopkeeper accounts live there;
/// - the **store database** ([app]): the shop's own project, from the
///   settings saved on this device. Products, discounts, sales and the cash
///   book live there.
///
/// The store project is started as a separately named Firebase app, named
/// after the config's fingerprint. Changing the config starts a new app
/// instead of re-using the old one, so Auth and Firestore never keep talking
/// to the previous project (and never share its cache).
class FirebaseService {
  FirebaseService._();
  static final FirebaseService instance = FirebaseService._();

  // ---------------------------------------------------------------------------
  // Shopkeeper database
  // ---------------------------------------------------------------------------

  FirebaseApp? _registryApp;
  Future<bool>? _registryInit;

  FirebaseApp? get registryApp => _registryApp;
  bool get registryReady => _registryApp != null;

  FirebaseAuth? get registryAuth {
    final FirebaseApp? a = _registryApp;
    return a == null ? null : FirebaseAuth.instanceFor(app: a);
  }

  FirebaseFirestore? get registryFirestore {
    final FirebaseApp? a = _registryApp;
    return a == null ? null : FirebaseFirestore.instanceFor(app: a);
  }

  /// Starts the Shopkeeper project once. Returns false when this build has
  /// no Shopkeeper settings (then sign-in is unavailable; the demo works).
  Future<bool> ensureRegistry() => _registryInit ??= _startRegistry();

  Future<bool> _startRegistry() async {
    try {
      if (Firebase.apps.any((a) => a.name == defaultFirebaseAppName)) {
        _registryApp = Firebase.app();
        return true;
      }
      final FirebaseUserConfig? config =
          ShopkeeperFirebaseConfig.forCurrentPlatform();
      // Android can start from google-services.json; elsewhere the build
      // must carry the settings.
      if (config == null &&
          (kIsWeb || defaultTargetPlatform != TargetPlatform.android)) {
        return false;
      }
      _registryApp = await Firebase.initializeApp(
        options: config?.toOptions(),
      ).timeout(_initTimeout);
      return true;
    } catch (e) {
      debugPrint('FirebaseService: Shopkeeper database unavailable: $e');
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // Store database
  // ---------------------------------------------------------------------------

  static const String _appNamePrefix = 'shopkeeper-user-';
  static const Duration _initTimeout = Duration(seconds: 12);

  final ValueNotifier<FirebaseStatus> status = ValueNotifier(
    const FirebaseStatus(
      source: FirebaseSource.none,
      message: 'Firebase has not started yet.',
    ),
  );

  FirebaseApp? _app;
  Future<FirebaseStatus>? _initFuture;

  FirebaseApp? get app => _app;
  bool get isReady => _app != null;

  FirebaseAuth? get auth {
    final FirebaseApp? a = _app;
    return a == null ? null : FirebaseAuth.instanceFor(app: a);
  }

  FirebaseFirestore? get firestore {
    final FirebaseApp? a = _app;
    return a == null ? null : FirebaseFirestore.instanceFor(app: a);
  }

  /// The saved user config, if any.
  FirebaseUserConfig? get savedUserConfig {
    final Map<String, dynamic>? json = LocalStore.instance.readFirebaseConfig();
    return json == null ? null : FirebaseUserConfig.fromJson(json);
  }

  /// Starts Firebase once. Safe to call many times.
  Future<FirebaseStatus> ensureInitialized() {
    return _initFuture ??= _initialize();
  }

  Future<FirebaseStatus> _initialize() async {
    await LocalStore.instance.init();
    String? userConfigError;

    final FirebaseUserConfig? config = savedUserConfig;
    if (config != null) {
      final List<String> problems = config.validate();
      if (problems.isNotEmpty) {
        userConfigError = 'Saved Firebase settings are invalid: '
            '${problems.join(' ')}';
      } else {
        try {
          _app = await _startUserApp(config);
          return _publish(
            FirebaseStatus(
              source: FirebaseSource.userConfig,
              projectId: _app!.options.projectId,
            ),
          );
        } catch (e) {
          userConfigError = 'Could not start Firebase with your settings: '
              '${_describe(e)}';
        }
      }
    }

    // There is no shared project: each shop uses its own Firebase project.
    _app = null;
    return _publish(
      FirebaseStatus(
        source: FirebaseSource.none,
        message: notConfiguredMessage,
        userConfigError: userConfigError,
      ),
    );
  }

  static const String notConfiguredMessage =
      'Connect your store database (your own Firebase project) on this '
      'device.';

  /// The store database settings this device uses, if they're for
  /// [config]'s project and app (used to tell whether an account's store
  /// is already connected here).
  bool isConnectedTo(FirebaseUserConfig config) =>
      isReady && savedUserConfig?.fingerprint == config.trimmed().fingerprint;

  Future<FirebaseApp> _startUserApp(FirebaseUserConfig config) async {
    final String name = '$_appNamePrefix${config.fingerprint}';
    for (final FirebaseApp existing in List.of(Firebase.apps)) {
      if (existing.name == name) return existing;
      if (existing.name.startsWith(_appNamePrefix)) {
        // A previous user config; remove it so only one is active.
        try {
          await existing.delete();
        } catch (_) {}
      }
    }
    return Firebase.initializeApp(
      name: name,
      options: config.toOptions(),
    ).timeout(_initTimeout);
  }

  /// Validates and saves [config], then restarts Firebase with it.
  /// Pass null to disconnect this device (signs out and forgets the
  /// settings; data saved on the device is kept).
  ///
  /// Returns an error message, or null on success. On error nothing is
  /// saved and the current Firebase app keeps running.
  Future<String?> applyUserConfig(FirebaseUserConfig? config) async {
    await LocalStore.instance.init();

    if (config == null) {
      await _signOutQuietly();
      await LocalStore.instance.writeFirebaseConfig(null);
      final FirebaseApp? previous = _app;
      _app = null;
      try {
        await previous?.delete();
      } catch (_) {}
      _initFuture = null;
      await ensureInitialized();
      return null;
    }

    final FirebaseUserConfig cleaned = config.trimmed();
    final List<String> problems = cleaned.validate();
    if (problems.isNotEmpty) return problems.join('\n');

    final FirebaseApp? previous = _app;
    try {
      final FirebaseApp started = await _startUserApp(cleaned);
      if (previous != null && previous.name != started.name) {
        await _signOutQuietly();
      }
      _app = started;
    } catch (e) {
      return 'Firebase rejected these settings: ${_describe(e)}';
    }

    await LocalStore.instance.writeFirebaseConfig(cleaned.toJson());
    unawaited(AppHardening.afterFirebaseStarted(_app!));
    _initFuture = Future.value(
      _publish(
        FirebaseStatus(
          source: FirebaseSource.userConfig,
          projectId: _app!.options.projectId,
        ),
      ),
    );
    return null;
  }

  Future<void> _signOutQuietly() async {
    try {
      await auth?.signOut();
    } catch (_) {}
  }

  FirebaseStatus _publish(FirebaseStatus value) {
    status.value = value;
    if (value.userConfigError != null) {
      debugPrint('FirebaseService: ${value.userConfigError}');
    }
    return value;
  }

  static String _describe(Object e) {
    if (e is FirebaseException) return e.message ?? e.code;
    if (e is TimeoutException) return 'timed out while starting.';
    return e.toString();
  }
}
