import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/screens/store_profile_setup_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/widgets/google_mark.dart';

void main() {
  testWidgets('"Sign in with Google" shows the Google mark', (tester) async {
    int taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Center(child: GoogleSignInButton(onPressed: () => taps++)),
        ),
      ),
    );
    expect(find.byType(GoogleMark), findsOneWidget);
    expect(find.text('Sign in with Google'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == 'Google',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Sign in with Google'));
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the shop prefix field takes at most 2 characters', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const StoreProfileSetupScreen(isEditing: true),
      ),
    );
    final Finder prefix = find.widgetWithText(
      TextFormField,
      'Shop prefix (max 2)',
    );
    expect(prefix, findsOneWidget);
    await tester.enterText(prefix, 'ab-cd');
    await tester.pump();
    final TextField field = tester.widget<TextField>(
      find.descendant(of: prefix, matching: find.byType(TextField)),
    );
    // Only letters/digits, and no more than two of them.
    expect(field.controller!.text.length, lessThanOrEqualTo(2));
    expect(field.controller!.text, 'AB');
  });

  testWidgets('store setup has no e-mail field (Google sign-in gives it)', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile();
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const StoreProfileSetupScreen(),
      ),
    );
    await tester.pump();
    expect(find.text('Phone'), findsOneWidget);
    expect(find.text('E-mail'), findsNothing);
    expect(find.textContaining('mail'), findsNothing);
    final Iterable<TextField> fields = tester.widgetList<TextField>(
      find.byType(TextField),
    );
    expect(
      fields.where((f) => f.keyboardType == TextInputType.emailAddress),
      isEmpty,
    );
  });

  test('profiles no longer keep a store e-mail; old ones still load', () {
    final StoreProfile old = StoreProfile.fromJson({
      'name': 'Corner Shop',
      'phone': '0700',
      'email': 'shop@example.com',
    });
    expect(old.name, 'Corner Shop');
    expect(old.phone, '0700');
    expect(old.toJson().containsKey('email'), isFalse);
  });
}
