import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/screens/cashbook_screen.dart';
import 'package:shopkeeper/screens/firebase_settings_screen.dart';
import 'package:shopkeeper/screens/history_screen.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/screens/login_screen.dart';
import 'package:shopkeeper/screens/printer_settings_screen.dart';
import 'package:shopkeeper/screens/products_screen.dart';
import 'package:shopkeeper/screens/profile_screen.dart';
import 'package:shopkeeper/screens/store_profile_setup_screen.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// Renders [child] on a 320 × 640 phone and fails on any layout overflow.
Future<void> pumpOnSmallPhone(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(body: child),
    ),
  );
  // Let the staggered fade-in animations finish.
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  setUp(() async {
    // The app initialises local storage on the splash screen.
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
      name: 'A Rather Long Shop Name For Testing Layouts',
      receiptPrefix: 'ARLS',
      setupComplete: true,
    );
  });

  testWidgets('Profile screen fits a 320 px wide phone', (tester) async {
    await pumpOnSmallPhone(tester, const ProfileScreen());
    expect(tester.takeException(), isNull);
  });

  testWidgets('Store setup fits a 320 px wide phone', (tester) async {
    await pumpOnSmallPhone(tester, const StoreProfileSetupScreen());
    expect(tester.takeException(), isNull);
  });

  final Map<String, Widget Function()> screens = {
    'Login': () => const LoginScreen(),
    'History': () => const HistoryScreen(),
    'Home': () => const HomeScreen(),
    'Products': () => const ProductsScreen(),
    'Cash book': () => const CashbookScreen(),
    'Printer settings': () => const PrinterSettingsScreen(),
    'Firebase settings': () => const FirebaseSettingsScreen(),
  };
  screens.forEach((name, build) {
    testWidgets('$name screen fits a 320 px wide phone', (tester) async {
      await pumpOnSmallPhone(tester, build());
      expect(tester.takeException(), isNull);
    });
  });
}
