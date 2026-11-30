import 'package:flutter/foundation.dart';
import 'package:shopkeeper/models/firebase_user_config.dart';

/// The app's own Firebase project, compiled in from `firebase_config.json`:
///
///     flutter run --dart-define-from-file=firebase_config.json
///
/// The file is kept out of git (see `firebase_config.example.json`). When it
/// isn't passed, these are empty and the app falls back to settings entered
/// on the Firebase settings screen, or runs offline.
class BuiltInFirebaseConfig {
  BuiltInFirebaseConfig._();

  static const String _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  static const String _senderId = String.fromEnvironment(
    'FIREBASE_MESSAGING_SENDER_ID',
  );
  static const String _authDomain = String.fromEnvironment(
    'FIREBASE_AUTH_DOMAIN',
  );
  static const String _storageBucket = String.fromEnvironment(
    'FIREBASE_STORAGE_BUCKET',
  );
  static const String _webApiKey = String.fromEnvironment('FIREBASE_WEB_API_KEY');
  static const String _webAppId = String.fromEnvironment('FIREBASE_WEB_APP_ID');
  static const String _androidApiKey = String.fromEnvironment(
    'FIREBASE_ANDROID_API_KEY',
  );
  static const String _androidAppId = String.fromEnvironment(
    'FIREBASE_ANDROID_APP_ID',
  );

  /// OAuth Web client ID; Android Google Sign-In needs it as serverClientId.
  static const String googleWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
  );

  /// Config for the platform the app is running on, or null when the app was
  /// built without one (or the platform isn't registered in Firebase).
  static FirebaseUserConfig? forCurrentPlatform({
    TargetPlatform? platform,
    bool? isWeb,
  }) {
    if (_projectId.isEmpty) return null;
    final bool web = isWeb ?? kIsWeb;
    final TargetPlatform os = platform ?? defaultTargetPlatform;

    final String apiKey;
    final String appId;
    if (web) {
      apiKey = _webApiKey;
      appId = _webAppId;
    } else if (os == TargetPlatform.android) {
      apiKey = _androidApiKey;
      appId = _androidAppId;
    } else if (os == TargetPlatform.windows || os == TargetPlatform.linux) {
      // Desktop uses the web app registration.
      apiKey = _webApiKey;
      appId = _webAppId;
    } else {
      return null; // iOS/macOS aren't registered in this project yet
    }
    if (apiKey.isEmpty || appId.isEmpty) return null;

    return FirebaseUserConfig(
      apiKey: apiKey,
      appId: appId,
      messagingSenderId: _senderId,
      projectId: _projectId,
      authDomain: _authDomain,
      storageBucket: _storageBucket,
      googleWebClientId: googleWebClientId,
    );
  }
}
