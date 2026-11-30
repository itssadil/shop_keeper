import 'package:flutter/material.dart';
import 'package:shopkeeper/app.dart';

void main() {
  // Plugins (SharedPreferences, Firebase) are started by the splash screen
  // through AppFlow, so the first frame appears immediately.
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const App());
}
