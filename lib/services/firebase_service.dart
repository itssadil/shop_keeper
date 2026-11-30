import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shopkeeper/models/firebase_user_config.dart';
import 'package:shopkeeper/services/builtin_firebase_config.dart';
import 'package:shopkeeper/services/local_store.dart';

/// Where the running Firebase app got its settings from.
enum FirebaseSource {
  /// Firebase is not available; the app runs offline only.
  none,

  /// Settings the shop owner entered on the Firebase setup screen.
  userConfig,

  /// The app's built-in settings (google-services.json on Android, or the
  /// platform's default Firebase configuration).
  builtIn,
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

/// Starts Firebase, preferring the owner's own config when one is saved.
///
/// A user config is started as a separately named Firebase app, named after
/// the config's fingerprint. Changing the config starts a new app instead of
/// re-using the old one, so Auth and Firestore never keep talking to the
/// previous project.
class FirebaseService {
  FirebaseService._();
  static final FirebaseService instance = FirebaseService._();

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

    // Fall back to the app's built-in configuration: the project compiled in
    // with --dart-define-from-file, else the platform's native config files.
    try {
      final FirebaseUserConfig? builtIn =
          BuiltInFirebaseConfig.forCurrentPlatform();
      _app = Firebase.apps.any((a) => a.name == defaultFirebaseAppName)
          ? Firebase.app()
          : await Firebase.initializeApp(
              options: builtIn?.toOptions(),
            ).timeout(_initTimeout);
      return _publish(
        FirebaseStatus(
          source: FirebaseSource.builtIn,
          projectId: _app!.options.projectId,
          userConfigError: userConfigError,
        ),
      );
    } catch (e) {
      _app = null;
      return _publish(
        FirebaseStatus(
          source: FirebaseSource.none,
          message: 'Firebase is not configured on this device yet. '
              'Add your Firebase settings to enable sign-in and cloud backup.',
          userConfigError: userConfigError,
        ),
      );
    }
  }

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
  /// Pass null to forget the user config and use the built-in one.
  ///
  /// Returns an error message, or null on success. On error nothing is
  /// saved and the current Firebase app keeps running.
  Future<String?> applyUserConfig(FirebaseUserConfig? config) async {
    await LocalStore.instance.init();

    if (config == null) {
      await _signOutQuietly();
      await LocalStore.instance.writeFirebaseConfig(null);
      _app = null;
      _initFuture = null;
      final FirebaseStatus result = await ensureInitialized();
      return result.isReady ? null : result.message;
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
