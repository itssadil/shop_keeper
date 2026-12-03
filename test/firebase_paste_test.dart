import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/screens/firebase_settings_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<void> pumpSettings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(body: FirebaseSettingsScreen()),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
  }

  testWidgets('paste falls back to a box when the clipboard is refused', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.getData') {
            throw PlatformException(code: 'denied');
          }
          return null;
        });
    await pumpSettings(tester);

    await tester.ensureVisible(find.text('Paste config snippet'));
    await tester.tap(find.text('Paste config snippet'));
    await tester.pumpAndSettle();
    // No crash: the paste box opens instead.
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('firebase-paste-dialog')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('firebase-paste-box')),
      '{ "projectId": "my-shop-1234", "appId": "1:42:web:abc", '
      '"apiKey": "test-key", "messagingSenderId": "42" }',
    );
    await tester.tap(find.byKey(const Key('firebase-paste-use')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('firebase-paste-dialog')), findsNothing);
    final List<String> values = [
      for (final f in tester.widgetList<TextField>(find.byType(TextField)))
        f.controller?.text ?? '',
    ];
    expect(values, containsAll(['my-shop-1234', '1:42:web:abc', '42']));
    expect(find.textContaining('Filled in'), findsOneWidget);
  });
}
