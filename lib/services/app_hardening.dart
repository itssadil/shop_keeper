import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:shopkeeper/services/error_reporter.dart';

/// Forwards errors to Firebase Crashlytics (Android).
class CrashlyticsSink implements CrashSink {
  CrashlyticsSink(this.crashlytics);
  final FirebaseCrashlytics crashlytics;

  @override
  Future<void> record(Object error, StackTrace? stack, {required bool fatal}) =>
      crashlytics.recordError(error, stack, fatal: fatal);

  @override
  Future<void> log(String message) => crashlytics.log(message);
}

/// App Check and crash reporting, started once Firebase is running.
class AppHardening {
  AppHardening._();

  /// reCAPTCHA v3 site key for App Check on the web
  /// (`APP_CHECK_WEB_SITE_KEY` in firebase_config.json). Without it, web
  /// requests are sent without App Check tokens.
  static const String _webSiteKey = String.fromEnvironment(
    'APP_CHECK_WEB_SITE_KEY',
  );

  static final Set<String> _started = {};

  /// App Check for the shop's own Firebase project.
  static Future<void> afterFirebaseStarted(FirebaseApp app) async {
    if (!_started.add(app.name)) return;
    await _startAppCheck(app);
  }

  /// Proves requests come from this app. Debug builds use the debug
  /// provider (its token is printed in the log; add it in the Firebase
  /// console). Not enforced until switched on in the console.
  static Future<void> _startAppCheck(FirebaseApp app) async {
    if (kIsWeb && _webSiteKey.isEmpty) return;
    if (!kIsWeb &&
        defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.windows) {
      return;
    }
    try {
      await FirebaseAppCheck.instanceFor(app: app).activate(
        providerWeb: _webSiteKey.isEmpty ? null : ReCaptchaV3Provider(_webSiteKey),
        providerAndroid: kDebugMode
            ? const AndroidDebugProvider()
            : const AndroidPlayIntegrityProvider(),
        providerWindows: const WindowsDebugProvider(),
      );
    } catch (e, st) {
      await ErrorReporter.instance.report(e, st, context: 'App Check');
    }
  }

  /// App crash reports (Android): Crashlytics runs on the app's own default
  /// Firebase app from google-services.json. It only receives crash and
  /// error reports, never shop data, which stays in the shop's own project.
  static Future<void> startCrashReporting() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!_started.add(defaultFirebaseAppName)) return;
    try {
      if (!Firebase.apps.any((a) => a.name == defaultFirebaseAppName)) {
        await Firebase.initializeApp().timeout(const Duration(seconds: 10));
      }
      final FirebaseCrashlytics crashlytics = FirebaseCrashlytics.instance;
      // Debug builds keep errors on the device only.
      await crashlytics.setCrashlyticsCollectionEnabled(!kDebugMode);
      ErrorReporter.instance.sink = CrashlyticsSink(crashlytics);
    } catch (e, st) {
      await ErrorReporter.instance.report(e, st, context: 'Crashlytics');
    }
  }
}
