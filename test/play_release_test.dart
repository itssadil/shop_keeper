// Google Play release checks: the privacy policy link in the app, the
// Android manifest, the launcher icon, and the desktop OAuth secret staying
// out of Android builds.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/screens/login_screen.dart';
import 'package:shopkeeper/screens/profile_screen.dart';
import 'package:shopkeeper/services/desktop_sign_in/desktop_google_tokens.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/widgets/privacy_policy_link.dart';

void main() {
  const String main = 'android/app/src/main';

  group('privacy policy link', () {
    Future<List<Uri>> tapLink(
      WidgetTester tester,
      Future<bool> Function() answer,
    ) async {
      final List<Uri> opened = [];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: PrivacyPolicyLink(
              launch: (url) {
                opened.add(url);
                return answer();
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Privacy policy'));
      await tester.pump();
      return opened;
    }

    testWidgets('opens the hosted policy', (tester) async {
      final List<Uri> opened = await tapLink(tester, () async => true);
      expect(opened.single.toString(), endsWith('.web.app/privacy.html'));
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('shows the address when nothing can open it', (tester) async {
      await tapLink(tester, () async => throw Exception('no browser'));
      expect(find.textContaining('privacy.html'), findsOneWidget);
    });

    for (final (String name, Widget screen) in const [
      ('welcome', LoginScreen()),
      ('profile', ProfileScreen()),
    ]) {
      for (final double width in const [320, 1280]) {
        testWidgets('is on the $name screen at ${width.toInt()} px', (
          tester,
        ) async {
          SharedPreferences.setMockInitialValues({});
          await LocalStore.instance.init();
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(body: screen),
            ),
          );
          await tester.pump(const Duration(seconds: 2));
          final Finder link = find.byKey(const Key('privacy-policy'));
          await tester.scrollUntilVisible(
            link,
            500,
            scrollable: find.byType(Scrollable).first,
          );
          expect(link, findsOneWidget);
        });
      }
    }
  });

  test('the desktop OAuth client is never read on a phone', () {
    for (final TargetPlatform os in [
      TargetPlatform.android,
      TargetPlatform.iOS,
    ]) {
      debugDefaultTargetPlatformOverride = os;
      expect(DesktopOAuthClient.clientId, isEmpty);
      expect(DesktopOAuthClient.clientSecret, isEmpty);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  test('manifest: no automatic backup, Bluetooth never for location', () {
    final String xml = File('$main/AndroidManifest.xml').readAsStringSync();
    expect(xml, contains('android:allowBackup="false"'));
    expect(xml, contains('@xml/data_extraction_rules'));
    expect(
      xml,
      matches(
        RegExp(
          r'BLUETOOTH_SCAN"\s+android:usesPermissionFlags="neverForLocation"',
        ),
      ),
    );
    expect(
      File('$main/res/xml/data_extraction_rules.xml').existsSync(),
      isTrue,
    );
  });

  test('launcher icon: adaptive, with every density', () {
    expect(
      File('$main/res/mipmap-anydpi-v26/ic_launcher.xml').readAsStringSync(),
      contains('@mipmap/ic_launcher_foreground'),
    );
    for (final String d in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      for (final String f in ['ic_launcher', 'ic_launcher_foreground']) {
        expect(File('$main/res/mipmap-$d/$f.png').existsSync(), isTrue);
      }
    }
  });

  test('the policy covers product photos in Google Drive', () {
    final String html = File('web/privacy.html').readAsStringSync();
    expect(html, contains('Google Drive'));
    expect(html, contains('anyone who has its link'));
  });

  test('the name under the launcher icon is Shopkeeper', () {
    expect(
      File('$main/AndroidManifest.xml').readAsStringSync(),
      contains('android:label="Shopkeeper"'),
    );
  });
}
