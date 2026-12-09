import 'package:flutter/material.dart';
import 'package:shopkeeper/customer_display/customer_view_screen.dart';
import 'package:shopkeeper/screens/firebase_settings_screen.dart';
import 'package:shopkeeper/screens/login_screen.dart';
import 'package:shopkeeper/screens/printer_settings_screen.dart';
import 'package:shopkeeper/screens/setup_firebase_screen.dart';
import 'package:shopkeeper/screens/setup_sign_in_screen.dart';
import 'package:shopkeeper/screens/splash_screen.dart';
import 'package:shopkeeper/screens/store_profile_setup_screen.dart';
import 'package:shopkeeper/customer_display/pairing_widgets.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/widgets/bottom_nav_bar.dart';

class App extends StatelessWidget {
  const App({super.key});

  static bool _isCustomerView(String route) =>
      Uri.tryParse(route)?.path == AppRoutes.customerView;

  /// The app's navigator: the till's pairing dialog opens on it from above
  /// every screen.
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    // A change of light/dark or of the primary colour rebuilds the themes.
    return ListenableBuilder(
      listenable: AppTheme.changes,
      builder: (context, _) {
        final ThemeMode mode = AppTheme.mode.value;
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Shopkeeper',
          themeMode: mode,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          navigatorKey: navigatorKey,
          // Above every route and tab: a customer display asking this till
          // to pair (or unpair) gets its code dialog wherever the cashier is.
          builder: (context, child) => TillPairingHost(
            navigatorKey: navigatorKey,
            child: child ?? const SizedBox.shrink(),
          ),
          // The splash decides where to go: login, store setup or home.
          initialRoute: AppRoutes.splash,
          // Always start at the splash, even when the browser opens a deep
          // link such as /#/home after a page reload. Otherwise a reload
          // would skip loading the saved data, Firebase and the login check.
          // A Customer View link (/customer-view?tillId=…) still boots
          // through the splash, then opens the customer view.
          onGenerateInitialRoutes: (initial) => [
            MaterialPageRoute<void>(
              settings: const RouteSettings(name: AppRoutes.splash),
              builder: (_) => SplashScreen(
                continueTo: _isCustomerView(initial) ? initial : null,
              ),
            ),
          ],
          onGenerateRoute: (settings) {
            final String name = settings.name ?? '';
            if (!_isCustomerView(name)) return null;
            final String? tillId = Uri.tryParse(name)
                ?.queryParameters['tillId'];
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => AppFlow.instance.canOpenHome
                  ? CustomerViewScreen(tillId: tillId)
                  : SplashScreen(continueTo: name),
            );
          },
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
