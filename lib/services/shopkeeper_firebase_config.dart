import 'package:flutter/foundation.dart';
import 'package:shopkeeper/models/firebase_user_config.dart';

/// The Shopkeeper database: the app's own Firebase project, compiled in from
/// `firebase_config.json`:
///
///     flutter run --dart-define-from-file=firebase_config.json
///
/// It holds Shopkeeper accounts (user, store profile, tills, and which store
/// database each platform connects to). A shop's products, discounts,
/// sales, cash book and payment methods live in the shop's own Firebase
/// project instead (the store database).
///
/// On Android the same project also comes from google-services.json.
class ShopkeeperFirebaseConfig {
  ShopkeeperFirebaseConfig._();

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

  /// OAuth Web client ID of the Shopkeeper project. Android Google sign-in
  /// uses it, and each store project safelists it so the same Google sign-in
  /// also opens the store database.
  static const String googleWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
  );

  static bool get isConfigured => _projectId.isNotEmpty;

  /// Options for the platform the app runs on, or null when the build has
  /// none (Android then uses google-services.json).
  static FirebaseUserConfig? forCurrentPlatform({
    TargetPlatform? platform,
    bool? isWeb,
  }) {
    if (_projectId.isEmpty) return null;
    final bool web = isWeb ?? kIsWeb;
    final TargetPlatform os = platform ?? defaultTargetPlatform;
    final bool android = !web && os == TargetPlatform.android;
    final String apiKey = android ? _androidApiKey : _webApiKey;
    final String appId = android ? _androidAppId : _webAppId;
    if (apiKey.isEmpty || appId.isEmpty) return null;
    return FirebaseUserConfig(
      apiKey: apiKey,
      appId: appId,
      messagingSenderId: _senderId,
      projectId: _projectId,
      authDomain: _authDomain,
      storageBucket: _storageBucket,
    );
  }
}
