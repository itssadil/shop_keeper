import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shopkeeper/services/desktop_sign_in/desktop_google_sign_in.dart';
import 'package:shopkeeper/services/error_reporter.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/shopkeeper_firebase_config.dart';

/// A sign-in problem with a message that can be shown to the shop owner.
class AuthFailure implements Exception {
  const AuthFailure(this.message, {this.cancelled = false});

  final String message;

  /// True when the user closed the Google account picker themselves.
  final bool cancelled;

  @override
  String toString() => message;
}

/// A finished Google sign-in: the Shopkeeper account and the Google
/// credential, which also opens the store database.
class GoogleLogin {
  const GoogleLogin(this.user, this.credential);

  /// The user in the Shopkeeper database (the account identity).
  final User user;

  /// The Google credential, reused to sign in to the store database (the
  /// store project safelists Shopkeeper's client ID). Valid for about an
  /// hour.
  final AuthCredential credential;
}

/// Google sign-in, once, into both projects:
///
/// 1. the Shopkeeper database (the app's project) with Google: web uses
///    Firebase's popup, Android/iOS get an ID token from google_sign_in
///    (Shopkeeper's Web client ID); Windows / macOS / Linux use the
///    browser with a local redirect ([DesktopGoogleSignIn], Shopkeeper's
///    desktop OAuth client);
/// 2. the store database (the shop's project) with the same credential.
class AuthService {
  AuthService._();
  static final AuthService instance = AuthService._();

  Future<void>? _googleInit;

  /// The desktop browser sign-in (Windows, macOS, Linux).
  @visibleForTesting
  DesktopGoogleSignIn desktop = DesktopGoogleSignIn(
    clientId: DesktopOAuthClient.clientId,
    clientSecret: DesktopOAuthClient.clientSecret,
  );

  /// Test hook: whether the desktop OAuth client is set up.
  @visibleForTesting
  bool? debugDesktopConfigured;

  bool get _isDesktop =>
      !_onWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  /// The Shopkeeper account signed in on this device.
  User? get currentUser => FirebaseService.instance.registryAuth?.currentUser;

  /// The user signed in to the store database on this device.
  User? get storeUser => FirebaseService.instance.auth?.currentUser;

  bool get isGoogleSignInSupported {
    if (_onWeb) return true;
    if (_isDesktop) return desktopSignInConfigured;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  /// Desktop builds can sign in once the desktop OAuth client is in
  /// firebase_config.json (GOOGLE_DESKTOP_CLIENT_ID).
  bool get desktopSignInConfigured =>
      debugDesktopConfigured ?? DesktopOAuthClient.isConfigured;

  /// Sign-in happens in the browser (desktop): the screen should say so
  /// and offer [cancelPendingSignIn].
  bool get signsInWithBrowser => _isDesktop;

  /// Stops a desktop sign-in that is waiting for the browser.
  void cancelPendingSignIn() => desktop.cancel();

  /// Explains why sign-in isn't offered on this device.
  String get unsupportedReason => _isDesktop
      ? 'Google sign-in on this computer needs the desktop OAuth client '
            '(GOOGLE_DESKTOP_CLIENT_ID in firebase_config.json, see SETUP).'
      : 'Available in the Android and web apps.';

  /// Signs in to the Shopkeeper database with Google. Throws [AuthFailure]
  /// with a readable message.
  ///
  /// Set [forceAccountPicker] to let the owner choose a different Google
  /// account (used by "Switch account").
  Future<GoogleLogin> signInWithGoogle({bool forceAccountPicker = false}) {
    return _guard(() async {
      final FirebaseAuth auth = await _registryAuth();
      if (!isGoogleSignInSupported) {
        throw const AuthFailure(
          'Google Sign-In is not available on this platform. '
          'Use the Android or web app.',
        );
      }
      final (UserCredential result, AuthCredential credential) = kIsWeb
          ? await _signInWeb(auth, forceAccountPicker)
          : _isDesktop
          ? await _signInDesktop(auth, forceAccountPicker)
          : await _signInMobile(auth, forceAccountPicker);
      final User? user = result.user;
      if (user == null) {
        throw const AuthFailure('Google Sign-In did not return a user.');
      }
      return GoogleLogin(user, credential);
    });
  }

  /// Signs in to the Shopkeeper database again with a credential from an
  /// earlier [signInWithGoogle] (no Google prompt).
  Future<User> signInAgain(AuthCredential credential) {
    return _guard(() async {
      final FirebaseAuth auth = await _registryAuth();
      final User? user = (await auth.signInWithCredential(credential)).user;
      if (user == null) {
        throw const AuthFailure('Google Sign-In did not return a user.');
      }
      return user;
    });
  }

  /// Opens the store database with the same Google sign-in. The store
  /// project must safelist Shopkeeper's client ID (Firebase settings guide).
  Future<User> signInToStore(AuthCredential credential) async {
    final FirebaseAuth? auth = FirebaseService.instance.auth;
    if (auth == null) {
      throw const AuthFailure('Connect your store database first.');
    }
    try {
      final User? user = (await auth.signInWithCredential(credential)).user;
      if (user == null) throw const AuthFailure(storeSignInMessage);
      return user;
    } on FirebaseAuthException catch (e, st) {
      final AuthFailure failure = switch (e.code) {
        'invalid-credential' ||
        'invalid-idp-response' ||
        'invalid-provider-id' => const AuthFailure(storeSignInMessage),
        _ => _fromFirebaseAuthException(e),
      };
      _logFailure(failure, e, st);
      throw failure;
    }
  }

  // ---------------------------------------------------------------------------
  // Google Drive (product images)
  // ---------------------------------------------------------------------------

  /// Only the files Shopkeeper itself creates in the owner's Drive (Google
  /// lists it as a non-sensitive scope).
  static const String driveFileScope =
      'https://www.googleapis.com/auth/drive.file';

  String? _driveToken;
  DateTime? _driveTokenExpiry;

  /// Test hook: replaces the platform token step.
  @visibleForTesting
  Future<String?> Function({required bool interactive})? debugDriveToken;

  /// A Drive access token is held for this run (no prompt needed).
  bool get hasDriveToken =>
      _driveToken != null &&
      (_driveTokenExpiry?.isAfter(DateTime.now()) ?? false);

  /// Forgets the Drive token (after Google rejected it).
  void clearDriveToken() {
    _driveToken = null;
    _driveTokenExpiry = null;
  }

  /// An access token for the signed-in Google account's Drive, limited to
  /// [driveFileScope]. Kept in memory only, for under an hour.
  ///
  /// With [interactive] false it never shows anything: a held token, or on
  /// Android / iOS a silent authorization, else null. With [interactive]
  /// true Google may ask once to allow Drive access (web: a popup, which
  /// must start from a tap; desktop: the browser). Throws [AuthFailure].
  Future<String?> driveAccessToken({bool interactive = true}) async {
    if (hasDriveToken) return _driveToken;
    final String? token;
    if (debugDriveToken != null) {
      token = await debugDriveToken!(interactive: interactive);
    } else {
      token = await _guard(() => _platformDriveToken(interactive));
    }
    if (token != null && token.isNotEmpty) {
      _driveToken = token;
      _driveTokenExpiry = DateTime.now().add(const Duration(minutes: 50));
      return token;
    }
    return null;
  }

  Future<String?> _platformDriveToken(bool interactive) async {
    final User? user = currentUser ?? storeUser;
    if (user == null) {
      throw const AuthFailure('Sign in to your store to use Google Drive.');
    }
    final String email = user.email ?? '';
    if (_onWeb) {
      if (!interactive) return null;
      // Firebase's popup again for the same account, now also asking for
      // Drive; the user stays signed in as before.
      final GoogleAuthProvider provider = GoogleAuthProvider()
        ..addScope(driveFileScope)
        ..setCustomParameters({if (email.isNotEmpty) 'login_hint': email});
      final UserCredential result = await user.reauthenticateWithPopup(
        provider,
      );
      final AuthCredential? google = result.credential;
      return google is OAuthCredential ? google.accessToken : null;
    }
    if (_isDesktop) {
      if (!interactive) return null;
      try {
        final DesktopGoogleTokens tokens = await desktop.signIn(
          extraScopes: const [driveFileScope],
          loginHint: email,
        );
        return tokens.accessToken;
      } on DesktopSignInException catch (e) {
        throw AuthFailure(e.message, cancelled: e.cancelled);
      }
    }
    await _ensureGoogleInitialized();
    final GoogleSignInAuthorizationClient client =
        GoogleSignIn.instance.authorizationClient;
    final GoogleSignInClientAuthorization? silent = await client
        .authorizationForScopes(const [driveFileScope]);
    if (silent != null) return silent.accessToken;
    if (!interactive) return null;
    return (await client.authorizeScopes(const [driveFileScope])).accessToken;
  }

  /// Waits (briefly) until saved sign-ins are restored after a restart; on
  /// the web Firebase restores them asynchronously.
  Future<void> restoreSessions() async {
    for (final FirebaseAuth? auth in [
      FirebaseService.instance.registryAuth,
      FirebaseService.instance.auth,
    ]) {
      if (auth == null) continue;
      try {
        await auth.authStateChanges().first.timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
  }

  /// Shown when the store project doesn't accept the Shopkeeper sign-in.
  static const String storeSignInMessage =
      'Your store database did not accept this Google sign-in. In your '
      'Firebase project: Authentication → Sign-in method → Google → enable '
      'it and add the Shopkeeper client ID under "Safelist client IDs from '
      'external projects" (Firebase settings → First time? step 2).';

  Future<FirebaseAuth> _registryAuth() async {
    await FirebaseService.instance.ensureRegistry();
    final FirebaseAuth? auth = FirebaseService.instance.registryAuth;
    if (auth == null) {
      throw const AuthFailure(
        'Shopkeeper sign-in is not available in this build (the Shopkeeper '
        'database settings are missing).',
      );
    }
    return auth;
  }

  /// Runs a sign-in step, turning every error into a logged [AuthFailure].
  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on AuthFailure catch (e, st) {
      _logFailure(e, e, st);
      rethrow;
    } on GoogleSignInException catch (e, st) {
      final AuthFailure failure = _fromGoogleException(e);
      _logFailure(failure, e, st);
      throw failure;
    } on FirebaseAuthException catch (e, st) {
      final AuthFailure failure = _fromFirebaseAuthException(e);
      _logFailure(failure, e, st);
      throw failure;
    } catch (e, st) {
      final AuthFailure failure = AuthFailure('Sign-in failed: $e');
      _logFailure(failure, e, st);
      throw failure;
    }
  }

  /// Keeps a record of failed sign-ins (Profile → Error log, and Crashlytics
  /// on Android) with the readable message and the technical cause.
  void _logFailure(AuthFailure failure, Object cause, StackTrace stack) {
    if (failure.cancelled) return;
    final String technical = cause is GoogleSignInException
        ? 'GoogleSignInException(${cause.code.name}): ${cause.description}'
        : (cause is FirebaseAuthException
              ? 'FirebaseAuthException(${cause.code}): ${cause.message}'
              : '');
    ErrorReporter.instance.report(
      technical.isEmpty ? failure.message : '${failure.message} [$technical]',
      stack,
      context: 'Google sign-in',
    );
  }

  Future<(UserCredential, AuthCredential)> _signInWeb(
    FirebaseAuth auth,
    bool forceAccountPicker,
  ) async {
    final GoogleAuthProvider provider = GoogleAuthProvider()
      ..addScope('email')
      ..setCustomParameters({
        if (forceAccountPicker) 'prompt': 'select_account',
      });
    final UserCredential result = await auth.signInWithPopup(provider);
    // The popup's Google tokens open the store database too.
    final AuthCredential? google = result.credential;
    if (google is! OAuthCredential ||
        (google.idToken == null && google.accessToken == null)) {
      throw const AuthFailure(
        'Google did not return a sign-in token. Please try again.',
      );
    }
    return (
      result,
      GoogleAuthProvider.credential(
        idToken: google.idToken,
        accessToken: google.accessToken,
      ),
    );
  }

  /// Windows / macOS / Linux: Google in the browser, then Firebase with
  /// the returned tokens.
  Future<(UserCredential, AuthCredential)> _signInDesktop(
    FirebaseAuth auth,
    bool forceAccountPicker,
  ) async {
    final DesktopGoogleTokens tokens;
    try {
      tokens = await desktop.signIn(forceAccountPicker: forceAccountPicker);
    } on DesktopSignInException catch (e) {
      throw AuthFailure(e.message, cancelled: e.cancelled);
    }
    final AuthCredential credential = GoogleAuthProvider.credential(
      idToken: tokens.idToken,
      accessToken: tokens.accessToken,
    );
    return (await auth.signInWithCredential(credential), credential);
  }

  Future<(UserCredential, AuthCredential)> _signInMobile(
    FirebaseAuth auth,
    bool forceAccountPicker,
  ) async {
    await _ensureGoogleInitialized();
    final GoogleSignIn google = GoogleSignIn.instance;
    if (forceAccountPicker) {
      // Forget the last account so the picker is shown again.
      try {
        await google.signOut();
      } catch (_) {}
    }
    final GoogleSignInAccount account = await _pickGoogleAccount(google);
    final String? idToken = account.authentication.idToken;
    if (idToken == null || idToken.isEmpty) {
      throw const AuthFailure(
        'Google did not return an ID token. Please try again.',
      );
    }
    final AuthCredential credential = GoogleAuthProvider.credential(
      idToken: idToken,
    );
    return (await auth.signInWithCredential(credential), credential);
  }

  /// Shows the Google account picker.
  ///
  /// Android's Credential Manager first gets the "Sign in with Google"
  /// button flow. On some phones that flow reports "No credentials
  /// available" even though Google accounts exist; the standard account
  /// chooser (unfiltered, so it lists every account on the phone) then
  /// still works, so it's tried before giving up.
  Future<GoogleSignInAccount> _pickGoogleAccount(GoogleSignIn google) async {
    try {
      return await google.authenticate(scopeHint: const ['email']);
    } on GoogleSignInException catch (e) {
      if (!isNoCredentialError(e)) rethrow;
      debugPrint(
        'AuthService: button flow found no credentials; '
        'trying the account chooser.',
      );
      GoogleSignInAccount? account;
      try {
        account = await google.attemptLightweightAuthentication(
          reportAllExceptions: true,
        );
      } on GoogleSignInException catch (fallbackError) {
        if (fallbackError.code == GoogleSignInExceptionCode.canceled) {
          throw const AuthFailure('Sign-in was cancelled.', cancelled: true);
        }
        if (!isNoCredentialError(fallbackError)) rethrow;
      }
      if (account != null) return account;
      throw const AuthFailure(noGoogleAccountMessage);
    }
  }

  /// Shown when Android finds no Google account it can use.
  static const String noGoogleAccountMessage =
      'No Google account is available on this phone. Add one in '
      'Settings → Passwords & accounts (or Accounts) → Add account → Google, '
      'make sure Google Play services is up to date, then try again.';

  /// Credential Manager's "nothing to offer" error (no matching account).
  static bool isNoCredentialError(GoogleSignInException e) {
    final String text = '${e.description ?? ''} ${e.details ?? ''}'
        .toLowerCase();
    return text.contains('no credential');
  }

  /// The Shopkeeper project's OAuth Web client ID (from
  /// firebase_config.json); replaced in tests.
  @visibleForTesting
  String webClientId = ShopkeeperFirebaseConfig.googleWebClientId;

  /// Test hook: pretend to run on the web (or not).
  @visibleForTesting
  bool? debugIsWeb;

  bool get _onWeb => debugIsWeb ?? kIsWeb;

  /// Shown when the web build has no OAuth Web client ID.
  static const String webClientIdMissingMessage =
      'Google Sign-In on the web needs the OAuth Web client ID '
      '(GOOGLE_WEB_CLIENT_ID in firebase_config.json, see SETUP).';

  /// google_sign_in's client IDs for this platform, or null when the web
  /// build has none (initialising without one fails with "ClientID not
  /// set").
  ///
  /// * web: the Web client ID is the app's own `clientId` (the web plugin
  ///   needs one and does not support `serverClientId`);
  /// * Android / iOS: it is the `serverClientId`, so the ID token is issued
  ///   for the Shopkeeper database (store projects safelist this client).
  static ({String? clientId, String? serverClientId})? googleClientIds({
    required bool isWeb,
    required String webClientId,
  }) {
    final String id = webClientId.trim();
    if (isWeb) {
      return id.isEmpty ? null : (clientId: id, serverClientId: null);
    }
    return (clientId: null, serverClientId: id.isEmpty ? null : id);
  }

  /// True when google_sign_in can start here: always off the web, and on
  /// the web only with a Web client ID.
  bool get googleSignInReady =>
      googleClientIds(isWeb: _onWeb, webClientId: webClientId) != null;

  /// google_sign_in must be initialised exactly once per client ID.
  Future<void> _ensureGoogleInitialized() {
    final ids = googleClientIds(isWeb: _onWeb, webClientId: webClientId);
    if (ids == null) {
      return Future.error(const AuthFailure(webClientIdMissingMessage));
    }
    return _googleInit ??= GoogleSignIn.instance
        .initialize(clientId: ids.clientId, serverClientId: ids.serverClientId)
        .catchError((Object e) {
          _googleInit = null; // allow a retry
          throw AuthFailure('Google Sign-In could not start: $e');
        });
  }

  /// Signs out of both databases and Google, so the next sign-in can pick
  /// any account.
  Future<void> signOut() async {
    clearDriveToken();
    for (final FirebaseAuth? auth in [
      FirebaseService.instance.auth,
      FirebaseService.instance.registryAuth,
    ]) {
      try {
        await auth?.signOut();
      } catch (e) {
        debugPrint('AuthService: Firebase sign-out failed: $e');
      }
    }
    if (!kIsWeb && isGoogleSignInSupported && _googleInit != null) {
      try {
        await GoogleSignIn.instance.signOut();
      } catch (e) {
        debugPrint('AuthService: Google sign-out failed: $e');
      }
    }
  }

  AuthFailure _fromGoogleException(GoogleSignInException e) {
    switch (e.code) {
      case GoogleSignInExceptionCode.canceled:
        return const AuthFailure('Sign-in was cancelled.', cancelled: true);
      case GoogleSignInExceptionCode.interrupted:
        return const AuthFailure('Sign-in was interrupted. Please try again.');
      case GoogleSignInExceptionCode.clientConfigurationError:
      case GoogleSignInExceptionCode.providerConfigurationError:
        return AuthFailure(
          'Google Sign-In is not set up for this app. Check the Web client '
          'ID in Firebase settings and that this app\'s SHA-1 fingerprint is '
          'added in the Firebase console. (${e.description ?? e.code.name})',
        );
      case GoogleSignInExceptionCode.uiUnavailable:
        return const AuthFailure(
          'The Google account picker could not be shown. Please try again.',
        );
      default:
        if (isNoCredentialError(e)) {
          return const AuthFailure(noGoogleAccountMessage);
        }
        return AuthFailure(
          'Google Sign-In failed: ${e.description ?? e.code.name}',
        );
    }
  }

  AuthFailure _fromFirebaseAuthException(FirebaseAuthException e) {
    switch (e.code) {
      case 'user-mismatch':
        return const AuthFailure(
          'Choose the same Google account this store is signed in with.',
        );
      case 'popup-closed-by-user':
      case 'cancelled-popup-request':
        return const AuthFailure('Sign-in was cancelled.', cancelled: true);
      case 'popup-blocked':
        return const AuthFailure(
          'The browser blocked the sign-in popup. Allow popups and try again.',
        );
      case 'operation-not-allowed':
        return const AuthFailure(
          'Google sign-in is turned off for this Firebase project. Enable it '
          'under Authentication → Sign-in method.',
        );
      case 'unauthorized-domain':
        return const AuthFailure(
          'This web address is not allowed to sign in. Add it under '
          'Authentication → Settings → Authorized domains.',
        );
      case 'invalid-api-key':
      case 'api-key-not-valid.-please-pass-a-valid-api-key.':
        return const AuthFailure(
          'Firebase rejected the API key. Check your Firebase settings.',
        );
      case 'network-request-failed':
        return const AuthFailure(
          'No connection to Firebase. Check the internet and try again.',
        );
      case 'invalid-credential':
        return const AuthFailure(
          'Google sign-in was rejected. Make sure the Web client ID belongs '
          'to the same Firebase project.',
        );
      default:
        return AuthFailure(e.message ?? 'Sign-in failed (${e.code}).');
    }
  }
}
