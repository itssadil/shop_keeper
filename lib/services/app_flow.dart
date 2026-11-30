import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseApp;
import 'package:flutter/foundation.dart';
import 'package:shopkeeper/printing/printer_settings.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/app_hardening.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/error_reporter.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';

/// Named routes used across the app.
class AppRoutes {
  AppRoutes._();
  static const String splash = '/splash';
  static const String login = '/login';
  static const String setup = '/register';
  static const String cloudSetup = '/cloud-setup';
  static const String home = '/home';
  static const String firebaseSettings = '/firebase-settings';
  static const String printerSettings = '/printer-settings';
}

/// Decides where the app goes and runs sign-in, store setup and demo mode,
/// so the splash, welcome, setup and profile screens all follow one flow:
///
///     splash ─┬─ signed in ──────────────→ (store set up? home : setup)
///             ├─ demo ───────────────────→ fresh demo → home
///             ├─ new store, not linked ──→ cloud setup (back up the store)
///             └─ otherwise ──────────────→ welcome
///
///     welcome ─┬─ Sign in with Google → store setup if new → home
///              ├─ Set up a new store → store setup → cloud setup → home
///              └─ Try the demo → demo (nothing saved; resets every time)
class AppFlow {
  AppFlow._();
  static final AppFlow instance = AppFlow._();

  /// Longest the app waits for the cloud store profile after sign-in
  /// before opening anyway (the rest of the data syncs in the background).
  static const Duration profileWait = Duration(seconds: 12);

  bool _started = false;

  /// Everything the app needs before the first real screen. Never throws.
  Future<void> start() async {
    if (_started) return;
    await AppData.instance.init();
    PrinterSettingsStore.load();
    CloudSync.instance.attach();
    await FirebaseService.instance.ensureInitialized();
    final FirebaseApp? app = FirebaseService.instance.app;
    if (app != null) await AppHardening.afterFirebaseStarted(app);
    _started = true;
  }

  bool get isDemo => AppData.instance.namespace == AppData.demoNamespace;

  /// True when the device can link a store to the cloud (Google sign-in
  /// works here). On Windows it can't, so device-only use is allowed.
  bool get canLinkToCloud => AuthService.instance.isGoogleSignInSupported;

  /// Loads the right account and returns the route to open.
  Future<String> resolveStartRoute() async {
    await start();

    final User? user = AuthService.instance.currentUser;
    if (user != null) {
      await LocalStore.instance.setSessionMode(SessionMode.none);
      await _openSignedInAccount(user);
      return routeAfterAccountLoaded();
    }

    switch (LocalStore.instance.sessionMode) {
      case SessionMode.demo:
        // Restarting the app always starts the demo again from scratch.
        return startDemo();
      case SessionMode.local:
        await AppData.instance.useAccount(LocalStore.localNamespace);
        return routeAfterAccountLoaded();
      case SessionMode.none:
        return AppRoutes.login;
    }
  }

  /// Where to go once an account's data is loaded:
  /// store setup → (not linked to the cloud yet? cloud setup) → home.
  String routeAfterAccountLoaded() {
    if (!StoreProfileState.current.setupComplete) return AppRoutes.setup;
    if (needsCloudSetup) return AppRoutes.cloudSetup;
    return AppRoutes.home;
  }

  /// A real store that isn't backed up yet (and could be).
  bool get needsCloudSetup =>
      !isDemo &&
      AuthService.instance.currentUser == null &&
      canLinkToCloud &&
      !LocalStore.instance.cloudSetupSkipped;

  // ---------------------------------------------------------------------------
  // Real stores
  // ---------------------------------------------------------------------------

  /// Google sign-in followed by loading that account's data. Coming from a
  /// new store (set up on this device), the store moves into the account.
  /// Throws [AuthFailure] with a message for the screen.
  Future<String> signInWithGoogle({bool forceAccountPicker = false}) async {
    await start();
    if (isDemo) await _leaveDemo();
    final User user = await AuthService.instance.signInWithGoogle(
      forceAccountPicker: forceAccountPicker,
    );
    await LocalStore.instance.setSessionMode(SessionMode.none);
    await _openSignedInAccount(user, waitForProfile: true);
    return routeAfterAccountLoaded();
  }

  /// Starts a brand-new store on this device: store setup comes next, then
  /// linking it to the cloud.
  Future<String> startNewStore() async {
    await start();
    if (isDemo) await _leaveDemo();
    await LocalStore.instance.setSessionMode(SessionMode.local);
    await AppData.instance.useAccount(LocalStore.localNamespace);
    return routeAfterAccountLoaded();
  }

  /// Keeps the store on this device only (only offered where cloud sign-in
  /// isn't available, e.g. Windows).
  Future<String> skipCloudSetup() async {
    await LocalStore.instance.setCloudSetupSkipped(true);
    return routeAfterAccountLoaded();
  }

  /// Saves everything, signs out of Google/Firebase and closes the account.
  Future<void> signOut() async {
    if (isDemo) {
      await _leaveDemo();
      return;
    }
    // Saving uploads any last changes; then stop listening for this account.
    await AppData.instance.closeAccount();
    await CloudSync.instance.stop();
    await AuthService.instance.signOut();
    await LocalStore.instance.setSessionMode(SessionMode.none);
  }

  // ---------------------------------------------------------------------------
  // Demo mode
  // ---------------------------------------------------------------------------

  /// Opens the demo store: sample products, discounts and sales, kept in
  /// memory only. Nothing is saved or synced, and every start begins from
  /// the same original demo data.
  Future<String> startDemo() async {
    await start();
    await LocalStore.instance.setSessionMode(SessionMode.demo);
    await AppData.instance.useAccount(AppData.demoNamespace);
    return AppRoutes.home;
  }

  /// Leaves the demo; all demo changes are thrown away.
  Future<String> exitDemo() async {
    await _leaveDemo();
    return AppRoutes.login;
  }

  Future<void> _leaveDemo() async {
    await AppData.instance.closeAccount();
    await LocalStore.instance.setSessionMode(SessionMode.none);
  }

  // ---------------------------------------------------------------------------

  Future<void> _openSignedInAccount(
    User user, {
    bool waitForProfile = false,
  }) async {
    final bool comingFromLocalStore =
        AppData.instance.namespace == LocalStore.localNamespace &&
        AppData.instance.isAccountLoaded;
    await AppData.instance.useAccount(
      user.uid,
      // A store set up on this device moves into the account.
      adoptCurrentIfEmpty: comingFromLocalStore,
    );
    if (comingFromLocalStore) {
      // The store now lives in the account; the device-only copy is done.
      await LocalStore.instance.setCloudSetupSkipped(false);
    }

    unawaited(
      CloudSync.instance.syncAfterSignIn(user).catchError((Object e, st) {
        ErrorReporter.instance.report(e, st, context: 'Cloud sync');
      }),
    );
    // A device that doesn't have this account's store yet needs the cloud
    // store profile to decide between store setup and home. Everything else
    // syncs in the background, so the screen changes straight away.
    if (waitForProfile ||
        AppData.instance.isNewOnThisDevice ||
        !StoreProfileState.current.setupComplete) {
      await CloudSync.instance.profileReady.timeout(
        profileWait,
        onTimeout: () => debugPrint('AppFlow: store profile still loading'),
      );
    }
  }
}
