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
}
