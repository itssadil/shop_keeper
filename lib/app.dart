import 'package:flutter/material.dart';
import 'package:shopkeeper/widgets/bottom_nav_bar.dart';
import 'package:shopkeeper/screens/login_screen.dart';
import 'package:shopkeeper/screens/store_profile_setup_screen.dart';
import 'package:shopkeeper/utils/custom_colors.dart';

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.light,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: CustomColors.primaryColor),
        textTheme: TextTheme(
          bodyMedium: TextStyle(color: CustomColors.primaryColor),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: CustomColors.primaryColor,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(5),
            )
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 0),
          labelStyle: TextStyle(color: CustomColors.primaryColor),
          enabledBorder: OutlineInputBorder(
            borderSide: BorderSide(color: CustomColors.primaryColor),
          ),
          focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(color: CustomColors.primaryColor.withBlue(155)),
          ),
          errorBorder:OutlineInputBorder(
            borderSide: BorderSide(color: Colors.red),
          ),
        ),
      ),
      initialRoute: '/home',
      routes: {
        '/home': (context) => BottomNavBar(),
        '/login': (context) => LoginScreen(),
        '/register': (context) => StoreProfileSetupScreen(),
      },
    );
  }
}
