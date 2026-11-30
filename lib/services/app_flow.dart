import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseApp;
import 'package:shopkeeper/services/app_hardening.dart';
import 'package:flutter/foundation.dart';
import 'package:shopkeeper/printing/printer_settings.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';

/// Named routes used across the app.
class AppRoutes {
  AppRoutes._();
  static const String splash = '/splash';
  static const String login = '/login';
  static const String setup = '/register';
  static const String home = '/home';
  static const String firebaseSettings = '/firebase-settings';
  static const String printerSettings = '/printer-settings';
}

/// Decides where the app should go and runs the sign-in / sign-out steps,
/// so the splash, login, setup and profile screens all follow one flow:
///
///   splash → (signed in or offline?) → (store set up?) → home
///                     ↓ no                    ↓ no
///                   login                  store setup
class AppFlow {
  AppFlow._();
  static final AppFlow instance = AppFlow._();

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

  /// Loads the right account and returns the route to open.
  Future<String> resolveStartRoute() async {
    await start();

    final User? user = AuthService.instance.currentUser;
    if (user != null) {
      await _openSignedInAccount(user, waitForCloud: false);
      return routeAfterAccountLoaded();
    }

    if (LocalStore.instance.offlineMode) {
      await AppData.instance.useAccount(LocalStore.localNamespace);
      return routeAfterAccountLoaded();
    }
    return AppRoutes.login;
  }

  /// Home when the store is set up, otherwise the store setup screen.
  String routeAfterAccountLoaded() => StoreProfileState.current.setupComplete
      ? AppRoutes.home
      : AppRoutes.setup;

  /// Google sign-in followed by loading that account's data.
  /// Throws [AuthFailure] with a message for the login screen.
  Future<String> signInWithGoogle({bool forceAccountPicker = false}) async {
    await start();
    final User user = await AuthService.instance.signInWithGoogle(
      forceAccountPicker: forceAccountPicker,
    );
    await LocalStore.instance.setOfflineMode(false);
    await _openSignedInAccount(user, waitForCloud: true);
    return routeAfterAccountLoaded();
  }

  /// Uses the app without an account; data stays on this device only.
  Future<String> continueOffline() async {
    await start();
    await LocalStore.instance.setOfflineMode(true);
    await AppData.instance.useAccount(LocalStore.localNamespace);
    return routeAfterAccountLoaded();
  }

  /// Saves everything, signs out of Google/Firebase and closes the account.
  Future<void> signOut() async {
    // Saving uploads any last changes; then stop listening for this account.
    await AppData.instance.closeAccount();
    await CloudSync.instance.stop();
    await AuthService.instance.signOut();
    await LocalStore.instance.setOfflineMode(false);
  }

  Future<void> _openSignedInAccount(
    User user, {
    required bool waitForCloud,
  }) async {
    final bool comingFromOffline =
        AppData.instance.namespace == LocalStore.localNamespace &&
        AppData.instance.isAccountLoaded;
    await AppData.instance.useAccount(
      user.uid,
      // An offline shop signing in for the first time keeps its data.
      adoptCurrentIfEmpty: comingFromOffline,
    );

    final Future<void> sync = CloudSync.instance.syncAfterSignIn(user);
    // A fresh device needs the cloud copy (store profile!) before routing.
    // A device that already has this account's data can open straight away
    // and finish syncing in the background.
    if (waitForCloud ||
        AppData.instance.isNewOnThisDevice ||
        !StoreProfileState.current.setupComplete) {
      await sync;
    } else {
      unawaited(sync.catchError((Object e) => debugPrint('AppFlow: $e')));
    }
  }
}
