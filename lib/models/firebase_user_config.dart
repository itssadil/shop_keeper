import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Firebase settings typed in by the shop owner on the Firebase setup screen.
///
/// These are the same values Firebase shows under
/// Project settings → General → Your apps (the "SDK setup and configuration"
/// snippet). They identify the project; they are not secrets, but they are
/// still only stored on this device.
@immutable
class FirebaseUserConfig {
  const FirebaseUserConfig({
    required this.apiKey,
    required this.appId,
    required this.messagingSenderId,
    required this.projectId,
    this.authDomain = '',
    this.storageBucket = '',
    this.databaseURL = '',
    this.measurementId = '',
    this.googleWebClientId = '',
  });

  final String apiKey;
  final String appId;
  final String messagingSenderId;
  final String projectId;
  final String authDomain;
  final String storageBucket;
  final String databaseURL;
  final String measurementId;

  /// OAuth "Web client ID" (…apps.googleusercontent.com) from
  /// Authentication → Sign-in method → Google → Web SDK configuration.
  /// Android needs it for Google Sign-In when there is no
  /// google-services.json in the app.
  final String googleWebClientId;

  FirebaseUserConfig trimmed() => FirebaseUserConfig(
    apiKey: apiKey.trim(),
    appId: appId.trim(),
    messagingSenderId: messagingSenderId.trim(),
    projectId: projectId.trim(),
    authDomain: authDomain.trim(),
    storageBucket: storageBucket.trim(),
    databaseURL: databaseURL.trim(),
    measurementId: measurementId.trim(),
    googleWebClientId: googleWebClientId.trim(),
  );

  /// Problems that would stop Firebase from working, in plain language.
  /// Empty when the config looks usable on [platform].
  List<String> validate({TargetPlatform? platform, bool? isWeb}) {
    final FirebaseUserConfig c = trimmed();
    final bool web = isWeb ?? kIsWeb;
    final TargetPlatform os = platform ?? defaultTargetPlatform;
    final List<String> errors = [];

    if (c.apiKey.isEmpty) {
      errors.add('API key is required.');
    } else if (c.apiKey.contains(' ') || c.apiKey.length < 30) {
      errors.add('API key looks incomplete (it is usually 39 characters '
          'and starts with "AIza").');
    }

    if (c.projectId.isEmpty) {
      errors.add('Project ID is required.');
    } else if (!RegExp(r'^[a-z0-9][a-z0-9-]{4,29}$').hasMatch(c.projectId)) {
      errors.add('Project ID should be lowercase letters, numbers and '
          'dashes, e.g. "my-shop-1234".');
    }

    if (c.messagingSenderId.isEmpty) {
      errors.add('Messaging sender ID is required.');
    } else if (!RegExp(r'^\d+$').hasMatch(c.messagingSenderId)) {
      errors.add('Messaging sender ID should contain only digits.');
    }

    final RegExpMatch? appIdMatch = RegExp(
      r'^1:(\d+):(android|ios|web):[0-9a-f]+$',
    ).firstMatch(c.appId);
    if (c.appId.isEmpty) {
      errors.add('App ID is required.');
    } else if (appIdMatch == null) {
      errors.add('App ID should look like "1:1234567890:android:abc123…".');
    } else {
      if (c.messagingSenderId.isNotEmpty &&
          appIdMatch.group(1) != c.messagingSenderId) {
        errors.add('App ID and messaging sender ID come from different '
            'projects (the number in the App ID should match the sender ID).');
      }
      final String appPlatform = appIdMatch.group(2)!;
      final String expected = web
          ? 'web'
          : (os == TargetPlatform.android
                ? 'android'
                : (os == TargetPlatform.iOS || os == TargetPlatform.macOS)
                ? 'ios'
                : 'web');
      if (appPlatform != expected) {
        errors.add('This App ID is for a "$appPlatform" app, but this device '
            'needs the "$expected" app from your Firebase project.');
      }
    }

    if (c.googleWebClientId.isEmpty) {
      // Android's Google sign-in (Credential Manager) can't work without it.
      if (!web && os == TargetPlatform.android) {
        errors.add('Google Web client ID is required on Android '
            '(Authentication → Sign-in method → Google → Web SDK '
            'configuration).');
      }
    } else if (!c.googleWebClientId.endsWith('.apps.googleusercontent.com')) {
      errors.add('Google Web client ID should end with '
          '".apps.googleusercontent.com".');
    }
    if (c.databaseURL.isNotEmpty && !c.databaseURL.startsWith('https://')) {
      errors.add('Database URL should start with https://');
    }
    return errors;
  }

  FirebaseOptions toOptions() {
    final FirebaseUserConfig c = trimmed();
    String? opt(String v) => v.isEmpty ? null : v;
    return FirebaseOptions(
      apiKey: c.apiKey,
      appId: c.appId,
      messagingSenderId: c.messagingSenderId,
      projectId: c.projectId,
      authDomain: opt(c.authDomain) ??
          (kIsWeb ? '${c.projectId}.firebaseapp.com' : null),
      storageBucket: opt(c.storageBucket),
      databaseURL: opt(c.databaseURL),
      measurementId: opt(c.measurementId),
    );
  }

  /// Stable short id for this config, used to name the Firebase app so a
  /// changed config always gets fresh Auth/Firestore instances.
  String get fingerprint {
    final String source = [
      apiKey,
      appId,
      messagingSenderId,
      projectId,
      authDomain,
      storageBucket,
      databaseURL,
    ].map((s) => s.trim()).join('|');
    // FNV-1a 32-bit: deterministic across runs, unlike String.hashCode.
    int hash = 0x811c9dc5;
    for (final int unit in source.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(36);
  }

  Map<String, dynamic> toJson() => {
    'apiKey': apiKey,
    'appId': appId,
    'messagingSenderId': messagingSenderId,
    'projectId': projectId,
    'authDomain': authDomain,
    'storageBucket': storageBucket,
    'databaseURL': databaseURL,
    'measurementId': measurementId,
    'googleWebClientId': googleWebClientId,
  };

  factory FirebaseUserConfig.fromJson(Map<String, dynamic> json) {
    String s(String key) => json[key]?.toString() ?? '';
    return FirebaseUserConfig(
      apiKey: s('apiKey'),
      appId: s('appId'),
      messagingSenderId: s('messagingSenderId'),
      projectId: s('projectId'),
      authDomain: s('authDomain'),
      storageBucket: s('storageBucket'),
      databaseURL: s('databaseURL'),
      measurementId: s('measurementId'),
      googleWebClientId: s('googleWebClientId'),
    );
  }

  /// Reads the `firebaseConfig = {...}` snippet from the Firebase console (a
  /// JS object or JSON) so the owner can paste it instead of typing fields.
  static FirebaseUserConfig? tryParseSnippet(String text) {
    String? field(String name) {
      final RegExpMatch? m = RegExp(
        '["\']?$name["\']?\\s*:\\s*["\']([^"\']+)["\']',
      ).firstMatch(text);
      return m?.group(1);
    }

    final String? apiKey = field('apiKey');
    final String? appId = field('appId');
    final String? projectId = field('projectId');
    final String? sender = field('messagingSenderId');
    if (apiKey == null && appId == null && projectId == null) return null;
    return FirebaseUserConfig(
      apiKey: apiKey ?? '',
      appId: appId ?? '',
      messagingSenderId: sender ?? '',
      projectId: projectId ?? '',
      authDomain: field('authDomain') ?? '',
      storageBucket: field('storageBucket') ?? '',
      databaseURL: field('databaseURL') ?? '',
      measurementId: field('measurementId') ?? '',
    );
  }
}
