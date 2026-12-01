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
import 'package:shopkeeper/tills/till_service.dart';

/// Named routes used across the app.
class AppRoutes {
  AppRoutes._();
  static const String splash = '/splash';
  static const String login = '/login';

  /// New-store setup, step 1 of 3: store details.
  static const String setup = '/register';

  /// New-store setup, step 2 of 3: Firebase project.
  static const String setupFirebase = '/setup/firebase';

  /// New-store setup, step 3 of 3: Google sign-in (finishes setup).
  static const String setupSignIn = '/setup/sign-in';

  static const String home = '/home';
  static const String firebaseSettings = '/firebase-settings';
  static const String printerSettings = '/printer-settings';
}

/// Decides where the app goes and runs sign-in, store setup and demo mode,
/// so the splash, welcome, setup and profile screens all follow one flow:
///
///     welcome ─┬─ Set up a new store:
///              │     1 store details → 2 own Firebase project → 3 Google
///              │     sign-in → home  (the store is only "set up" after 3)
///              ├─ Sign in with Google: own Firebase project (if this device
///              │     has none yet) → Google → existing store? home
///              │     : the same 3 steps (2 and 3 already done)
///              └─ Try the demo → demo (nothing saved; resets every time)
///
/// Every device of a shop connects to the shop's own Firebase project and
/// signs in with the same Google account, so they all share one store.
///
/// Guardrails:
/// - a store is marked set up ([StoreProfile.setupComplete]) only by
///   [finishNewStoreSetup], after a verified Google sign-in;
/// - each step checks the ones before it, and the step reached is saved,
///   so a restart resumes there;
/// - home opens only for the demo or a signed-in, set-up store
///   ([canOpenHome]).
class AppFlow {
  AppFlow._();
  static final AppFlow instance = AppFlow._();

  /// Longest the app waits for the cloud store profile after sign-in
  /// before opening anyway (the rest of the data syncs in the background).
  static const Duration profileWait = Duration(seconds: 12);

  bool _started = false;

  /// Test hooks: replace Google sign-in, the signed-in user and the
  /// Firebase status.
  @visibleForTesting
  Future<User> Function()? debugSignIn;
  @visibleForTesting
  User? debugUser;
  @visibleForTesting
  bool? debugFirebaseReady;

  /// Everything the app needs before the first real screen. Never throws.
  Future<void> start() async {
    if (_started) return;
    await AppData.instance.init();
    PrinterSettingsStore.load();
    CloudSync.instance.attach();
    await AppHardening.startCrashReporting();
    await FirebaseService.instance.ensureInitialized();
    final FirebaseApp? app = FirebaseService.instance.app;
    if (app != null) await AppHardening.afterFirebaseStarted(app);
    _started = true;
  }

  bool get isDemo => AppData.instance.namespace == AppData.demoNamespace;

  User? get currentUser => debugUser ?? AuthService.instance.currentUser;

  /// True when Google sign-in works on this device (web, Android, iOS).
  /// Without it a new store can't be finished here.
  bool get canLinkToCloud =>
      debugSignIn != null || AuthService.instance.isGoogleSignInSupported;

  /// Firebase is running with either the built-in or the owner's project.
  bool get firebaseReady =>
      debugFirebaseReady ?? FirebaseService.instance.status.value.isReady;

  /// The store currently loaded belongs to the signed-in Google account.
  bool get _signedInAccountLoaded {
    final User? user = currentUser;
    return user != null &&
        AppData.instance.isAccountLoaded &&
        AppData.instance.namespace == user.uid;
  }

  /// The main app may open only for the demo or a signed-in, set-up store.
  bool get canOpenHome {
    if (!AppData.instance.isAccountLoaded) return false;
    if (isDemo) return true;
    return _signedInAccountLoaded && StoreProfileState.current.setupComplete;
  }

  /// Loads the right account and returns the route to open.
  Future<String> resolveStartRoute() async {
    await start();

    final User? user = currentUser;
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
    if (currentUser != null && StoreProfileState.current.setupComplete) {
      return AppRoutes.home;
    }
    // A store that isn't finished yet: a new store on this device, or a
    // signed-in account that has no store. Both go through the same steps.
    return routeForStep(reachableStep);
  }

  /// The saved setup step, moved back when an earlier step isn't done
  /// (the details were never saved, or Firebase stopped working).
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
  // New store setup: details → Firebase → Google sign-in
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
  /// yet) and Firebase setup comes next.
  Future<String> saveStoreDetails(StoreProfile details) async {
    await AppData.instance.saveStoreProfile(
      details.copyWith(setupComplete: false),
    );
    return goToStep(OnboardingStep.firebase);
  }

  /// Step 2 done: Firebase must be running (built-in or own project).
  /// Throws [AuthFailure] when it isn't.
  Future<String> confirmFirebaseSetup() async {
    if (!hasStoreDetails) return goToStep(OnboardingStep.storeDetails);
    if (!firebaseReady) {
      throw const AuthFailure(
        'Firebase is not connected yet. Choose the built-in project or '
        'enter your own Firebase settings first.',
      );
    }
    return goToStep(OnboardingStep.signIn);
  }

  /// Goes back (or on) to [step] of the setup.
  Future<String> goToStep(OnboardingStep step) async {
    await LocalStore.instance.setOnboardingStep(step);
    return routeForStep(step);
  }

  /// Step 3: Google sign-in, which finishes the setup.
  ///
  /// The store is marked set up only after the sign-in succeeded and the
  /// account's cloud data was checked. If that Google account already has
  /// a store, that store opens instead (nothing is overwritten). On any
  /// failure the user is signed out again and stays on this step.
  /// Throws [AuthFailure] with a message for the screen.
  Future<String> finishNewStoreSetup() async {
    await start();
    if (!hasStoreDetails) {
      throw const AuthFailure('Enter your store details first (step 1).');
    }
    if (!firebaseReady) {
      throw const AuthFailure('Finish Firebase setup first (step 2).');
    }
    if (!canLinkToCloud) {
      throw const AuthFailure(
        'Google sign-in is not available on this device. Set up the store '
        'in the Android or web app.',
      );
    }
    final StoreProfile draft = StoreProfileState.current;

    // Came in through "Sign in with Google" with an account that has no
    // store: the sign-in is already done and verified.
    if (_signedInAccountLoaded) {
      if (!CloudSync.instance.profileLoaded) {
        // The first check of the cloud failed (offline); try again.
        unawaited(CloudSync.instance.syncAfterSignIn(currentUser!));
        await CloudSync.instance.profileReady.timeout(
          profileWait,
          onTimeout: () {},
        );
        if (!CloudSync.instance.profileLoaded) {
          throw const AuthFailure(
            'Your cloud store could not be checked. Check the internet '
            'connection and try again.',
          );
        }
      }
      return _completeSetup(draft);
    }

    final User user =
        await (debugSignIn ?? AuthService.instance.signInWithGoogle)();
    if (debugSignIn != null) debugUser = user;
    if (user.isAnonymous) {
      await _undoSignIn();
      throw const AuthFailure('Sign in with a Google account to continue.');
    }

    try {
      await _openSignedInAccount(user, waitForProfile: true);
    } catch (_) {
      await _undoSignIn();
      rethrow;
    }
    if (!CloudSync.instance.profileLoaded) {
      // Without the cloud profile we can't tell whether this account
      // already has a store, so don't risk overwriting it.
      await _undoSignIn();
      throw const AuthFailure(
        'Signed in, but your cloud store could not be checked. Check the '
        'internet connection and try again.',
      );
    }
    return _completeSetup(draft);
  }

  Future<String> _completeSetup(StoreProfile draft) async {
    if (!StoreProfileState.current.setupComplete) {
      // New account: this store becomes the account's store, with its
      // first till (a store always has at least one).
      await AppData.instance.saveStoreProfile(
        draft.copyWith(
          setupComplete: true,
          tills: draft.tills.isEmpty ? [TillService.firstTill()] : null,
        ),
      );
    }
    // This device uses the first till when it needs no PIN.
    await TillService.instance.ensureReady();
    await LocalStore.instance.setSessionMode(SessionMode.none);
    await LocalStore.instance.setOnboardingStep(OnboardingStep.storeDetails);
    return routeAfterAccountLoaded();
  }

  /// Back to the unfinished store on this device, signed out.
  Future<void> _undoSignIn() async {
    await AppData.instance.closeAccount();
    await CloudSync.instance.stop();
    await _authSignOut();
    await AppData.instance.useAccount(LocalStore.localNamespace);
  }

  Future<void> _authSignOut() async {
    if (debugUser != null) {
      debugUser = null;
    } else if (AuthService.instance.currentUser != null) {
      await AuthService.instance.signOut();
    }
  }

  // ---------------------------------------------------------------------------
  // Existing stores
  // ---------------------------------------------------------------------------

  /// Google sign-in for an existing store (welcome screen, switch account).
  /// Throws [AuthFailure] with a message for the screen.
  Future<String> signInWithGoogle({bool forceAccountPicker = false}) async {
    await start();
    if (isDemo) await _leaveDemo();
    // Never carry a half-finished new store into another account: that
    // only happens through step 3 of the setup.
    if (AppData.instance.namespace == LocalStore.localNamespace) {
      await AppData.instance.closeAccount();
    }
    final User user = await AuthService.instance.signInWithGoogle(
      forceAccountPicker: forceAccountPicker,
    );
    await LocalStore.instance.setSessionMode(SessionMode.none);
    await _openSignedInAccount(user, waitForProfile: true);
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
    await _authSignOut();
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
