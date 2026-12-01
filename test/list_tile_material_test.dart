import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/screens/printer_settings_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/tills/tills_card.dart';

/// "ListTile background color or ink splashes may be invisible" is reported
/// when a tappable tile sits in a coloured box without its own Material.
void main() {
  Future<void> pump(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
  });

  testWidgets('control: a coloured box without a Material is reported', (
    tester,
  ) async {
    await pump(
      tester,
      DecoratedBox(
        decoration: const BoxDecoration(color: Colors.white),
        child: ListTile(title: const Text('Hidden ink'), onTap: () {}),
      ),
    );
    expect(tester.takeException().toString(), contains('may be invisible'));
  });

  testWidgets('tiles inside a SurfaceCard paint on its Material', (
    tester,
  ) async {
    bool switched = false;
    await pump(
      tester,
      SurfaceCard(
        child: Column(
          children: [
            ListTile(title: const Text('Tap me'), onTap: () {}),
            SwitchListTile(
              value: switched,
              onChanged: (v) => switched = v,
              title: const Text('Switch'),
            ),
            CheckboxListTile(
              value: false,
              onChanged: (_) {},
              title: const Text('Check'),
            ),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('printer settings show no tile warnings', (tester) async {
    await pump(
      tester,
      const SizedBox(height: 1400, child: PrinterSettingsScreen()),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the tills card shows no tile warnings', (tester) async {
    StoreProfileState.notifier.value = StoreProfile(
      name: 'Shop',
      tills: [
        Till.create('Till 1'),
        Till.create('Back', pin: '1234'),
      ],
    );
    await pump(tester, const TillsCard());
    expect(find.text('Till 1'), findsOneWidget);
    expect(find.text('Back'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
