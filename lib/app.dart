import 'package:flutter/material.dart';
import 'package:shopkeeper/screens/firebase_settings_screen.dart';
import 'package:shopkeeper/screens/login_screen.dart';
import 'package:shopkeeper/screens/printer_settings_screen.dart';
import 'package:shopkeeper/screens/setup_firebase_screen.dart';
import 'package:shopkeeper/screens/setup_sign_in_screen.dart';
import 'package:shopkeeper/screens/splash_screen.dart';
import 'package:shopkeeper/screens/store_profile_setup_screen.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/widgets/bottom_nav_bar.dart';

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppTheme.mode,
      builder: (context, mode, _) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Shopkeeper',
          themeMode: mode,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          // The splash decides where to go: login, store setup or home.
          initialRoute: AppRoutes.splash,
          // Always start at the splash, even when the browser opens a deep
          // link such as /#/home after a page reload. Otherwise a reload
          // would skip loading the saved data, Firebase and the login check.
          onGenerateInitialRoutes: (_) => [
            MaterialPageRoute<void>(
              settings: const RouteSettings(name: AppRoutes.splash),
              builder: (_) => const SplashScreen(),
            ),
          ],
          routes: {
            AppRoutes.splash: (context) => const SplashScreen(),
            // Guard: home opens only for the demo or a signed-in, set-up
            // store. Anything else goes back through the splash, which
            // sends the user to the right setup step.
            AppRoutes.home: (context) => AppFlow.instance.canOpenHome
                ? const BottomNavBar()
                : const SplashScreen(),
            AppRoutes.login: (context) => const LoginScreen(),
            AppRoutes.setup: (context) => const StoreProfileSetupScreen(),
            AppRoutes.setupFirebase: (context) => const SetupFirebaseScreen(),
            AppRoutes.setupSignIn: (context) => const SetupSignInScreen(),
            AppRoutes.firebaseSettings: (context) =>
                const FirebaseSettingsScreen(),
            AppRoutes.printerSettings: (context) =>
                const PrinterSettingsScreen(),
          },
        );
      },
    );
  }
}
