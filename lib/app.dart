import 'package:flutter/material.dart';
import 'package:shopkeeper/screens/login_screen.dart';
import 'package:shopkeeper/screens/store_profile_setup_screen.dart';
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
          themeMode: mode,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          initialRoute: '/home',
          routes: {
            '/home': (context) => const BottomNavBar(),
            '/login': (context) => const LoginScreen(),
            '/register': (context) => const StoreProfileSetupScreen(),
          },
        );
      },
    );
  }
}
