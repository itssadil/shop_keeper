import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart' show FirebaseApp;
import 'package:flutter/foundation.dart';
import 'package:shopkeeper/branding/brand.dart';
import 'package:shopkeeper/models/firebase_user_config.dart';
import 'package:shopkeeper/printing/printer_settings.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/app_hardening.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/error_reporter.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/shopkeeper_accounts.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/tills/till_service.dart';
import 'package:shopkeeper/utils/scanner_settings.dart';
import 'package:shopkeeper/payments/payment_methods.dart';

/// Named routes used across the app.
class AppRoutes {
  AppRoutes._();
  static const String splash = '/splash';
  static const String login = '/login';

  /// New-store setup, step 1 of 3: store details.
  static const String setup = '/register';

  /// New-store setup, step 2 of 3: the store database (own Firebase
  /// project). Also used to connect a signed-in account's store database
  /// on a new device.
  static const String setupFirebase = '/setup/firebase';

  /// New-store setup, step 3 of 3: Google sign-in (finishes setup).
  static const String setupSignIn = '/setup/sign-in';

  static const String home = '/home';

  /// The read-only customer display of a till: `/customer-view?tillId=…`.
  static const String customerView = '/customer-view';
  static const String firebaseSettings = '/firebase-settings';
  static const String printerSettings = '/printer-settings';
}

/// Decides where the app goes and runs sign-in, store setup and demo mode.
///
/// Two databases:
/// - the **Shopkeeper database** (the app's project): the account, store
///   profile, tills and which store database to use;
/// - the **store database** (the shop's own project): products, discounts,
///   sales, the cash book and payment methods.
///
/// One Google sign-in opens both.
///
///     welcome ─┬─ Sign in with Google → account in the Shopkeeper database?
///              │     yes → connect its store database → home
///              │     no  → set up a new store (below)
///              ├─ Set up a new store:
///              │     1 store details → 2 store database → 3 Google sign-in
///              │     → registered → home. A Google account that already has
///              │     a store is never registered twice: setup stops with a
///              │     warning and offers to open that store instead.
///              └─ Try the demo → demo (nothing saved; resets every time)
///
/// Guardrails: a store is marked set up only by [finishNewStoreSetup]; each
/// setup step checks the ones before it and is remembered across restarts;
/// home opens only for the demo or a signed-in account whose store database
/// is connected ([canOpenHome]).
class AppFlow {
  AppFlow._();
  static final AppFlow instance = AppFlow._();

  /// A Google sign-in is reused (to open the store database or the existing
  /// store after a duplicate warning) only while it is fresh.
  static const Duration loginLifetime = Duration(minutes: 45);

  bool _started = false;

  /// Test hooks: Google sign-in, the signed-in users and Firebase status.
  @visibleForTesting
  Future<GoogleLogin> Function()? debugGoogleSignIn;
  @visibleForTesting
  Future<User> Function(AuthCredential credential)? debugStoreSignIn;
  @visibleForTesting
  User? debugUser;
  @visibleForTesting
  User? debugStoreUser;
  @visibleForTesting
  bool? debugFirebaseReady;

  GoogleLogin? _login;
  DateTime? _loginAt;
  GoogleLogin? _duplicateLogin;
  DateTime? _duplicateAt;
  ShopkeeperAccount? _account;
  String? _notice;

  /// Everything the app needs before the first real screen. Never throws.
  Future<void> start() async {
    if (_started) return;
    await AppData.instance.init();
    PrinterSettingsStore.load();
    ScannerSettings.load();
    CloudSync.instance.attach();
    // Store details are saved to the Shopkeeper database.
    AppData.instance.onProfileSaved = ShopkeeperAccounts.instance.onProfileSaved;
    await FirebaseService.instance.ensureRegistry();
    await AppHardening.startCrashReporting();
    await FirebaseService.instance.ensureInitialized();
    final FirebaseApp? app = FirebaseService.instance.app;
    if (app != null) await AppHardening.afterFirebaseStarted(app);
    await AuthService.instance.restoreSessions();
    // The brand name can be overridden in the Shopkeeper database
    // (config/brand); never waits on it.
    unawaited(Brand.load(FirebaseService.instance.registryFirestore));
    _started = true;
  }

  bool get isDemo => AppData.instance.namespace == AppData.demoNamespace;

  /// The Shopkeeper account signed in on this device.
  User? get currentUser => debugUser ?? AuthService.instance.currentUser;

  /// The user signed in to the store database on this device.
  User? get storeUser => debugStoreUser ?? AuthService.instance.storeUser;

  /// The loaded Shopkeeper account (null offline or when none is open).
  ShopkeeperAccount? get account => _account;

  /// True when Google sign-in works on this device (web, Android, iOS).
  bool get canLinkToCloud =>
      debugGoogleSignIn != null || AuthService.instance.isGoogleSignInSupported;

  /// The store database (the shop's own project) is running on this device.
  bool get firebaseReady =>
      debugFirebaseReady ?? FirebaseService.instance.status.value.isReady;

  /// A message for the store setup screen (e.g. why sign-in led there).
  String? takeNotice() {
    final String? n = _notice;
    _notice = null;
    return n;
  }

  /// The store currently loaded belongs to the signed-in account.
  bool get _signedInAccountLoaded {
    final User? user = currentUser;
    return user != null &&
        AppData.instance.isAccountLoaded &&
        AppData.instance.namespace == user.uid;
  }

  /// A signed-in account whose store database still has to be connected on
  /// this device (the Firebase step then connects instead of setting up).
  bool get connectingExistingStore =>
      _signedInAccountLoaded && StoreProfileState.current.setupComplete;

  /// The main app opens only for the demo or a signed-in, set-up account
  /// whose store database is connected.
  bool get canOpenHome {
    if (!AppData.instance.isAccountLoaded) return false;
    if (isDemo) return true;
    return connectingExistingStore && storeUser != null;
  }

  /// Debug builds only: `--dart-define=SHOPKEEPER_START_DEMO=true` opens the
  /// in-memory demo at start without signing out or changing the saved
  /// session, to try the app on a device that has a real store. Ignored in
  /// release builds.
  static const bool debugStartDemo =
      kDebugMode && bool.fromEnvironment('SHOPKEEPER_START_DEMO');

  /// Loads the right account and returns the route to open.
  Future<String> resolveStartRoute() async {
    await start();

    if (debugStartDemo) {
      await AppData.instance.useAccount(AppData.demoNamespace);
      return AppRoutes.home;
    }

    final User? user = currentUser;
    if (user != null) {
      await LocalStore.instance.setSessionMode(SessionMode.none);
      try {
        final String? route = await _openAccount(user);
        if (route != null) return route;
      } on AuthFailure {
        // Can't check the account (offline) and it was never opened here.
        await _signOutAll();
        return AppRoutes.login;
      }
      // Signed in, but no store (setup was interrupted): start again.
      await _signOutAll();
      return AppRoutes.login;
    }

    switch (LocalStore.instance.sessionMode) {
      case SessionMode.demo:
        // Restarting the app always starts the demo again from scratch.
        return startDemo();
      case SessionMode.local:
        // A new store part-way through setup: resume at its step.
        await AppData.instance.useAccount(LocalStore.localNamespace);
        return routeAfterAccountLoaded();
      case SessionMode.none:
        return AppRoutes.login;
    }
  }

  /// Where to go once an account's data is loaded.
  String routeAfterAccountLoaded() {
    if (isDemo) return AppRoutes.home;
    if (connectingExistingStore) {
      return storeUser != null ? AppRoutes.home : AppRoutes.setupFirebase;
    }
    return routeForStep(reachableStep);
  }

  /// The saved setup step, moved back when an earlier step isn't done
  /// (the details were never saved, or the store database stopped working).
  OnboardingStep get reachableStep {
    final OnboardingStep saved = LocalStore.instance.onboardingStep;
    if (!hasStoreDetails) return OnboardingStep.storeDetails;
    if (saved == OnboardingStep.signIn && !firebaseReady) {
      return OnboardingStep.firebase;
    }
    return saved;
  }

  static String routeForStep(OnboardingStep step) => switch (step) {
    OnboardingStep.storeDetails => AppRoutes.setup,
    OnboardingStep.firebase => AppRoutes.setupFirebase,
    OnboardingStep.signIn => AppRoutes.setupSignIn,
  };

  /// Step 1 has been saved at least once.
  bool get hasStoreDetails =>
      AppData.instance.isAccountLoaded &&
      StoreProfileState.current.name.trim().isNotEmpty &&
      StoreProfileState.current.updatedAt != null;

  // ---------------------------------------------------------------------------
  // Sign in with Google (existing account)
  // ---------------------------------------------------------------------------

  /// Welcome screen / switch account. An account registered in the
  /// Shopkeeper database opens (home); one that isn't goes to store setup.
  /// Throws [AuthFailure] with a message for the screen.
  Future<String> signInWithGoogle({bool forceAccountPicker = false}) async {
    await start();
    if (isDemo) await _leaveDemo();
    // Never carry a half-finished new store into another account.
    if (AppData.instance.namespace == LocalStore.localNamespace) {
      await AppData.instance.closeAccount();
    }
    final GoogleLogin login = await _googleSignIn(forceAccountPicker);
    final ShopkeeperAccount? found = await _fetchOrSignOut(login.user);
    if (found == null || !found.isRegistered) {
      final String email = login.user.email ?? 'this Google account';
      await _signOutAll();
      _notice =
          'No Shopkeeper store is registered for $email yet. Set up your '
          'store: details, your store database, then sign in with Google.';
      return startNewStore();
    }
    await LocalStore.instance.setSessionMode(SessionMode.none);
    return (await _openAccount(login.user, known: found, login: login))!;
  }

  /// After a duplicate warning in setup: opens the store the Google
  /// account already has (no second Google prompt while the sign-in is
  /// fresh).
  Future<String> openExistingStoreInstead() async {
    await start();
    final GoogleLogin? login = _freshLogin(_duplicateLogin);
    _duplicateLogin = null;
    if (login == null) return signInWithGoogle();
    final User user = debugGoogleSignIn != null
        ? login.user
        : await AuthService.instance.signInAgain(login.credential);
    if (debugGoogleSignIn != null) debugUser = user;
    _remember(login);
    if (AppData.instance.namespace == LocalStore.localNamespace) {
      await AppData.instance.closeAccount();
    }
    await LocalStore.instance.setSessionMode(SessionMode.none);
    final ShopkeeperAccount? found = await _fetchOrSignOut(user);
    if (found == null || !found.isRegistered) {
      await _signOutAll();
      return startNewStore();
    }
    return (await _openAccount(user, known: found, login: login))!;
  }

  /// Opens [user]'s registered account: its store profile from the
  /// Shopkeeper database, then its store database. Returns null when the
  /// account has no store. Throws [AuthFailure] when it can't be checked
  /// and this device has no copy.
  Future<String?> _openAccount(
    User user, {
    ShopkeeperAccount? known,
    GoogleLogin? login,
  }) async {
    ShopkeeperAccount? found = known;
    if (found == null) {
      try {
        found = await ShopkeeperAccounts.instance.fetch(user.uid);
      } on AuthFailure {
        // Offline: use this device's copy if the account was opened here.
        await AppData.instance.useAccount(user.uid);
        if (!StoreProfileState.current.setupComplete) rethrow;
        ShopkeeperAccounts.instance.start(user.uid);
        return _connectStoreDatabase(user, login: login);
      }
    }
    if (found == null || !found.isRegistered) return null;

    _account = found;
    await AppData.instance.useAccount(user.uid);
    final StoreProfile local = StoreProfileState.current;
    final bool remoteNewer = (found.profile.updatedAt ?? DateTime(2000))
        .isAfter(local.updatedAt ?? DateTime(2000));
    if (!local.setupComplete || remoteNewer) {
      await AppData.instance.applyRemoteProfile(
        found.profile.copyWith(setupComplete: true),
      );
    }
    await _moveLegacyPaymentMethods(found);
    ShopkeeperAccounts.instance.start(user.uid);

    // This account's store database: switch this device to it, so data of
    // another account's store never mixes in.
    final FirebaseUserConfig? config = found.storeDatabaseHere;
    if (config != null &&
        !FirebaseService.instance.isConnectedTo(config) &&
        debugFirebaseReady == null) {
      final String? error = await FirebaseService.instance.applyUserConfig(
        config,
      );
      if (error != null) _notice = error;
    }
    return _connectStoreDatabase(user, login: login);
  }

  /// An older version kept payment methods in the Shopkeeper account. They
  /// belong to the store database now: take them over (unless this store
  /// already has its own list) and remove them from the account.
  Future<void> _moveLegacyPaymentMethods(ShopkeeperAccount found) async {
    if (found.legacyPaymentMethods.isEmpty) return;
    if (PaymentMethods.updatedAt == PaymentMethods.unsetStamp) {
      PaymentMethods.load(
        [for (final String m in found.legacyPaymentMethods) PaymentMethod.named(m)],
        DateTime.now().toUtc(),
      );
      AppData.instance.saveSoon(); // saved here, then synced
    }
    try {
      await ShopkeeperAccounts.instance.clearLegacyPaymentMethods(found.uid);
    } catch (e, st) {
      ErrorReporter.instance.report(e, st, context: 'Shopkeeper account');
    }
  }

  // ---------------------------------------------------------------------------
  // Store database connection
  // ---------------------------------------------------------------------------

  /// Signs in to the store database (same Google sign-in) and starts
  /// syncing. Returns home, or the Firebase step when the store database
  /// isn't connected on this device yet.
  Future<String> _connectStoreDatabase(User user, {GoogleLogin? login}) async {
    if (!firebaseReady) return AppRoutes.setupFirebase;
    User? store = storeUser;
    // A store session of another Google account never carries over.
    if (store != null && store.email != user.email) {
      await _signOutStore();
      store = null;
    }
    if (store == null) {
      final GoogleLogin? fresh = _freshLogin(login ?? _login);
      if (fresh == null || fresh.user.uid != user.uid) {
        return AppRoutes.setupFirebase;
      }
      try {
        store = await _storeSignIn(fresh.credential);
      } on AuthFailure catch (e) {
        _notice = e.message;
        return AppRoutes.setupFirebase;
      }
    }
    await _rememberStoreDatabase(user);
    _startStoreSync(store, user.uid);
    await TillService.instance.ensureReady();
    return AppRoutes.home;
  }

  /// Firebase step for a signed-in account on a new device: connect its
  /// store database. Signs in with Google again when needed. Throws
  /// [AuthFailure].
  Future<String> connectStore() async {
    final User? user = currentUser;
    if (user == null) return AppRoutes.login;
    if (!firebaseReady) {
      throw const AuthFailure('Enter your store database settings first.');
    }
    GoogleLogin? login = _freshLogin(_login);
    if (login == null || login.user.uid != user.uid) {
      login = await _googleSignIn(false);
      if (login.user.uid != user.uid) {
        await _signOutAll();
        throw const AuthFailure(
          'That was a different Google account. Sign in again from the '
          'welcome screen.',
        );
      }
    }
    final User store = await _storeSignIn(login.credential);
    await _rememberStoreDatabase(user);
    _startStoreSync(store, user.uid);
    await TillService.instance.ensureReady();
    return AppRoutes.home;
  }

  /// After the owner changed this device's store database settings while
  /// signed in: keep them with the account (e.g. Android's own settings
  /// overriding the web fallback).
  Future<void> rememberThisDeviceStoreDatabase() async {
    final User? user = currentUser;
    if (user != null) await _rememberStoreDatabase(user);
  }

  /// Saves this platform's store database settings with the account, so the
  /// shop's other devices connect on their own.
  Future<void> _rememberStoreDatabase(User user) async {
    final FirebaseUserConfig? saved = FirebaseService.instance.savedUserConfig;
    if (saved == null) return;
    final FirebaseUserConfig? known = _account?.storeDatabaseHere;
    if (known?.fingerprint == saved.fingerprint) return;
    try {
      await ShopkeeperAccounts.instance.saveStoreDatabase(user.uid, saved);
    } catch (e, st) {
      ErrorReporter.instance.report(e, st, context: 'Shopkeeper account');
    }
  }

  void _startStoreSync(User store, String namespace) {
    final String? photo = currentUser?.photoURL ?? store.photoURL;
    unawaited(syncGooglePhoto(photo));
    unawaited(
      CloudSync.instance
          .syncAfterSignIn(store, namespace: namespace)
          .catchError((Object e, st) {
            ErrorReporter.instance.report(e, st, context: 'Cloud sync');
          })
          // The store's profile may just have come from the cloud: make
          // sure it has this sign-in's photo too.
          .whenComplete(() => syncGooglePhoto(photo)),
    );
  }

  /// Keeps the owner's Google profile picture with the store profile, where
  /// it is the store logo unless they set their own. Nothing in the demo.
  Future<void> syncGooglePhoto(String? photoUrl) async {
    if (isDemo || !AppData.instance.isAccountLoaded) return;
    final StoreProfile? updated = StoreProfileState.current.withGooglePhoto(
      photoUrl,
    );
    if (updated == null) return;
    try {
      await AppData.instance.saveStoreProfile(updated);
    } catch (e, st) {
      ErrorReporter.instance.report(e, st, context: 'Store logo');
    }
  }

  // ---------------------------------------------------------------------------
  // New store setup: details → store database → Google sign-in
  // ---------------------------------------------------------------------------

  /// Starts (or resumes) setting up a brand-new store on this device.
  Future<String> startNewStore() async {
    await start();
    if (isDemo) await _leaveDemo();
    await LocalStore.instance.setSessionMode(SessionMode.local);
    await AppData.instance.useAccount(LocalStore.localNamespace);
    return routeAfterAccountLoaded();
  }

  /// Step 1 done: the details are kept as a draft (the store is NOT set up
  /// yet) and the store database step comes next.
  Future<String> saveStoreDetails(StoreProfile details) async {
    await AppData.instance.saveStoreProfile(
      details.copyWith(setupComplete: false),
    );
    return goToStep(OnboardingStep.firebase);
  }

  /// Step 2 done: the store database must be running. Throws [AuthFailure]
  /// when it isn't.
  Future<String> confirmFirebaseSetup() async {
    if (connectingExistingStore) return connectStore();
    if (!hasStoreDetails) return goToStep(OnboardingStep.storeDetails);
    if (!firebaseReady) {
      throw const AuthFailure(
        'Your store database is not connected yet. Enter your Firebase '
        'project settings first.',
      );
    }
    return goToStep(OnboardingStep.signIn);
  }

  /// Goes back (or on) to [step] of the setup.
  Future<String> goToStep(OnboardingStep step) async {
    await LocalStore.instance.setOnboardingStep(step);
    return routeForStep(step);
  }

  /// Step 3: Google sign-in, which registers the store and finishes setup.
  ///
  /// The account and store profile go to the Shopkeeper database; the store
  /// database is opened with the same sign-in. A Google account that is
  /// already registered is never registered again: this throws
  /// [DuplicateAccountFailure] (signed out, the draft kept) and
  /// [openExistingStoreInstead] can open that store. On any failure the user
  /// is signed out and stays on this step.
  Future<String> finishNewStoreSetup() async {
    await start();
    if (!hasStoreDetails) {
      throw const AuthFailure('Enter your store details first (step 1).');
    }
    if (!firebaseReady) {
      throw const AuthFailure('Connect your store database first (step 2).');
    }
    if (!canLinkToCloud) {
      throw const AuthFailure(
        'Google sign-in is not available on this device. Set up the store '
        'in the Android or web app.',
      );
    }
    final StoreProfile draft = StoreProfileState.current;

    final GoogleLogin login = await _googleSignIn(false);
    final ShopkeeperAccount? existing = await _fetchOrSignOut(
      login.user,
      reloadDraft: true,
    );
    if (existing != null && existing.isRegistered) {
      await _refuseDuplicate(login, existing);
    }

    // Open the store database first: if the project doesn't accept the
    // sign-in, nothing is registered.
    final User store;
    try {
      store = await _storeSignIn(login.credential);
    } on AuthFailure {
      await _undoSignIn();
      rethrow;
    }

    final StoreProfile profile = draft.copyWith(
      setupComplete: true,
      tills: draft.tills.isEmpty ? [TillService.firstTill()] : null,
      updatedAt: DateTime.now(),
    );
    try {
      await ShopkeeperAccounts.instance.register(
        user: login.user,
        profile: profile,
        storeDatabase: FirebaseService.instance.savedUserConfig,
      );
    } on DuplicateAccountFailure {
      // Registered from another device a moment ago.
      final ShopkeeperAccount? now = await _fetchOrSignOut(login.user);
      await _refuseDuplicate(login, now ?? existing!);
    } catch (e) {
      await _undoSignIn();
      throw AuthFailure('Your store could not be registered: $e');
    }

    // The draft moves into the account on this device.
    await AppData.instance.useAccount(
      login.user.uid,
      adoptCurrentIfEmpty: true,
    );
    await AppData.instance.applyRemoteProfile(profile);
    _account = ShopkeeperAccount(
      uid: login.user.uid,
      email: login.user.email ?? '',
      profile: profile,
      storeSetupComplete: true,
      storeDatabases: {
        if (FirebaseService.instance.savedUserConfig != null)
          ShopkeeperAccounts.platformKey:
              FirebaseService.instance.savedUserConfig!,
      },
    );
    ShopkeeperAccounts.instance.start(login.user.uid);
    _startStoreSync(store, login.user.uid);
    await TillService.instance.ensureReady();
    await LocalStore.instance.setSessionMode(SessionMode.none);
    await LocalStore.instance.setOnboardingStep(OnboardingStep.storeDetails);
    return AppRoutes.home;
  }

  Future<Never> _refuseDuplicate(
    GoogleLogin login,
    ShopkeeperAccount existing,
  ) async {
    final DateTime? signedInAt = _loginAt;
    await _undoSignIn();
    _duplicateLogin = login;
    _duplicateAt = signedInAt;
    throw DuplicateAccountFailure(
      email: login.user.email ?? existing.email,
      storeName: existing.profile.name,
    );
  }

  /// Back to the unfinished store on this device, signed out.
  Future<void> _undoSignIn() async {
    await AppData.instance.closeAccount();
    await _signOutAll();
    await AppData.instance.useAccount(LocalStore.localNamespace);
  }

  // ---------------------------------------------------------------------------
  // Sign-out and demo
  // ---------------------------------------------------------------------------

  /// Saves everything, signs out of both databases and closes the account.
  Future<void> signOut() async {
    if (isDemo) {
      await _leaveDemo();
      return;
    }
    // Saving uploads any last changes; then stop listening for this account.
    await AppData.instance.closeAccount();
    await _signOutAll();
    await LocalStore.instance.setSessionMode(SessionMode.none);
  }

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
  // Helpers
  // ---------------------------------------------------------------------------

  Future<GoogleLogin> _googleSignIn(bool forceAccountPicker) async {
    final GoogleLogin login = debugGoogleSignIn != null
        ? await debugGoogleSignIn!()
        : await AuthService.instance.signInWithGoogle(
            forceAccountPicker: forceAccountPicker,
          );
    if (debugGoogleSignIn != null) debugUser = login.user;
    _remember(login);
    return login;
  }

  void _remember(GoogleLogin login) {
    _login = login;
    _loginAt = DateTime.now();
  }

  GoogleLogin? _freshLogin(GoogleLogin? login) {
    if (login == null) return null;
    final DateTime? at = identical(login, _duplicateLogin)
        ? _duplicateAt
        : (identical(login, _login) ? _loginAt : null);
    if (at == null || DateTime.now().difference(at) > loginLifetime) {
      return null;
    }
    return login;
  }

  Future<User> _storeSignIn(AuthCredential credential) async {
    final User user = debugStoreSignIn != null
        ? await debugStoreSignIn!(credential)
        : await AuthService.instance.signInToStore(credential);
    if (debugStoreSignIn != null) debugStoreUser = user;
    return user;
  }

  /// The account of [user], signing out again when it can't be checked.
  Future<ShopkeeperAccount?> _fetchOrSignOut(
    User user, {
    bool reloadDraft = false,
  }) async {
    try {
      return await ShopkeeperAccounts.instance.fetch(user.uid);
    } on AuthFailure {
      if (reloadDraft) {
        await _undoSignIn();
      } else {
        await _signOutAll();
      }
      rethrow;
    }
  }

  Future<void> _signOutStore() async {
    if (debugStoreUser != null) {
      debugStoreUser = null;
      return;
    }
    try {
      await FirebaseService.instance.auth?.signOut();
    } catch (_) {}
  }

  /// Signs out of both databases and forgets everything of the account.
  Future<void> _signOutAll() async {
    await CloudSync.instance.stop();
    ShopkeeperAccounts.instance.stop();
    _account = null;
    _login = null;
    _loginAt = null;
    if (debugGoogleSignIn != null || debugUser != null) {
      debugUser = null;
      debugStoreUser = null;
    } else {
      await AuthService.instance.signOut();
    }
  }
}
