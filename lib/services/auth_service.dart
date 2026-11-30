import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shopkeeper/services/builtin_firebase_config.dart';
import 'package:shopkeeper/services/error_reporter.dart';
import 'package:shopkeeper/services/firebase_service.dart';

/// A sign-in problem with a message that can be shown to the shop owner.
class AuthFailure implements Exception {
  const AuthFailure(this.message, {this.cancelled = false});

  final String message;

  /// True when the user closed the Google account picker themselves.
  final bool cancelled;

  @override
  String toString() => message;
}

/// Google Sign-In through Firebase Auth.
///
/// - Web: Firebase's own Google popup (no extra client ID needed).
/// - Android / iOS: the google_sign_in package gets a Google ID token, which
///   is exchanged for a Firebase user.
/// - Windows / Linux / macOS desktop: not supported by Google Sign-In, so
///   the app offers offline mode instead.
class AuthService {
  AuthService._();
  static final AuthService instance = AuthService._();

  Future<void>? _googleInit;
  String? _googleInitClientId;

  User? get currentUser => FirebaseService.instance.auth?.currentUser;

  bool get isGoogleSignInSupported {
    if (kIsWeb) return true;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  Stream<User?> authStateChanges() {
    final FirebaseAuth? auth = FirebaseService.instance.auth;
    return auth == null ? Stream<User?>.value(null) : auth.authStateChanges();
  }

  /// Signs in with Google. Throws [AuthFailure] with a readable message.
  ///
  /// Set [forceAccountPicker] to let the owner choose a different Google
  /// account (used by "Switch account").
  Future<User> signInWithGoogle({bool forceAccountPicker = false}) async {
    final FirebaseStatus status =
        await FirebaseService.instance.ensureInitialized();
    final FirebaseAuth? auth = FirebaseService.instance.auth;
    if (!status.isReady || auth == null) {
      throw AuthFailure(
        status.userConfigError ??
            status.message ??
            'Firebase is not configured. Add your Firebase settings first.',
      );
    }
    if (!isGoogleSignInSupported) {
      throw const AuthFailure(
        'Google Sign-In is not available on this platform. '
        'Use the Android or web app, or continue offline.',
      );
    }

    try {
      final UserCredential credential = kIsWeb
          ? await _signInWeb(auth, forceAccountPicker)
          : await _signInMobile(auth, forceAccountPicker);
      final User? user = credential.user;
      if (user == null) {
        throw const AuthFailure('Google Sign-In did not return a user.');
      }
      return user;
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

  Future<UserCredential> _signInWeb(
    FirebaseAuth auth,
    bool forceAccountPicker,
  ) {
    final GoogleAuthProvider provider = GoogleAuthProvider()
      ..addScope('email')
      ..setCustomParameters({
        if (forceAccountPicker) 'prompt': 'select_account',
      });
    return auth.signInWithPopup(provider);
  }

  Future<UserCredential> _signInMobile(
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
        'Google did not return an ID token. Check the Google "Web client ID" '
        'in your Firebase settings.',
      );
    }
    return auth.signInWithCredential(
      GoogleAuthProvider.credential(idToken: idToken),
    );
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
      debugPrint('AuthService: button flow found no credentials; '
          'trying the account chooser.');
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

  /// google_sign_in must be initialised exactly once per client ID.
  Future<void> _ensureGoogleInitialized() {
    // The user's own config wins; otherwise the app's built-in Web client ID.
    final String? userClientId = FirebaseService.instance.savedUserConfig
        ?.googleWebClientId
        .trim();
    final String clientId = (userClientId != null && userClientId.isNotEmpty)
        ? userClientId
        : BuiltInFirebaseConfig.googleWebClientId;
    final String? serverClientId = clientId.isEmpty ? null : clientId;
    if (_googleInit != null && _googleInitClientId == serverClientId) {
      return _googleInit!;
    }
    _googleInitClientId = serverClientId;
    return _googleInit = GoogleSignIn.instance
        .initialize(serverClientId: serverClientId)
        .catchError((Object e) {
          _googleInit = null; // allow a retry after fixing the settings
          throw AuthFailure('Google Sign-In could not start: $e');
        });
  }

  /// Signs out of Firebase and Google, so the next sign-in can pick any
  /// account.
  Future<void> signOut() async {
    try {
      await FirebaseService.instance.auth?.signOut();
    } catch (e) {
      debugPrint('AuthService: Firebase sign-out failed: $e');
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
