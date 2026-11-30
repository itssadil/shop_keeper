import 'package:flutter/material.dart';
import 'package:shopkeeper/app.dart';
import 'package:shopkeeper/services/error_reporter.dart';

void main() {
  // Plugins (local database, Firebase) are started by the splash screen
  // through AppFlow, so the first frame appears immediately.
  WidgetsFlutterBinding.ensureInitialized();
  // Catch every uncaught error: kept on the device (Profile → Error log) and
  // sent to Crashlytics on Android once Firebase is running.
  ErrorReporter.instance.install();
  runApp(const App());
}
