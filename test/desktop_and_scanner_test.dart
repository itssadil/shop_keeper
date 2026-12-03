import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/models/firebase_user_config.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/screens/profile_screen.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/desktop_sign_in/desktop_google_sign_in.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/shopkeeper_accounts.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/scanner_settings.dart';
import 'package:shopkeeper/widgets/account_avatar.dart';
import 'package:shopkeeper/widgets/add_product_sheet.dart';
import 'package:shopkeeper/widgets/cart_search_bar.dart';
import 'package:shopkeeper/widgets/pos_scanner_listener.dart';

/// A browser that "signs in" by calling the app's loopback address.
Future<void> Function(Uri) fakeBrowser({
  String? error,
  bool wrongState = false,
}) {
  return (Uri authUrl) async {
    final Map<String, String> q = authUrl.queryParameters;
    final Uri back = Uri.parse(q['redirect_uri']!).replace(
      queryParameters: {
        if (error != null) 'error': error else 'code': 'the-code',
        'state': wrongState ? 'forged' : q['state']!,
      },
    );
    // Flutter tests fake HttpClient; the "browser" needs a real one to
    // reach the app's loopback server.
    await HttpOverrides.runWithHttpOverrides(() async {
      final HttpClient client = HttpClient();
      final HttpClientResponse r = await (await client.getUrl(back)).close();
      await r.drain<void>();
      client.close();
    }, _RealHttp());
  };
}

Map<String, dynamic> product({String barcode = '12345', dynamic stock = 2}) => {
  'type': 'product',
  'name': 'Tea',
  'barcode': barcode,
  'ogPrice': 1.0,
  'price': 2.5,
  'stock': stock,
  'discountType': 'percentages',
  'discountValue': 0,
};

Future<void> pumpPage(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(600, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(body: child),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

Finder field(String labelStart) => find.byWidgetPredicate(
  (w) =>
      w is TextField && (w.decoration?.labelText ?? '').startsWith(labelStart),
);

class _RealHttp extends HttpOverrides {}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    Products.products.clear();
    Discounts.discounts.clear();
    Cart.cart.clear();
    ScannerSettings.debugCameraSupported = null;
    ScannerSettings.camera.value = false;
    AuthService.instance.debugDesktopConfigured = null;
    AccountAvatar.debugClearFailures();
  });

  group('Desktop Google sign-in (Windows / macOS / Linux)', () {
    test('browser, loopback redirect, then tokens', () async {
      Map<String, String>? sent;
      final DesktopGoogleSignIn desktop = DesktopGoogleSignIn(
        clientId: 'desktop-client',
        clientSecret: 'secret',
        openBrowser: fakeBrowser(),
        exchange: (form) async {
          sent = form;
          return const DesktopGoogleTokens(idToken: 'id', accessToken: 'at');
        },
      );
      final DesktopGoogleTokens tokens = await desktop.signIn();
      expect(tokens.idToken, 'id');
      expect(sent!['code'], 'the-code');
      expect(sent!['code_verifier'], isNotEmpty, reason: 'PKCE');
      expect(sent!['redirect_uri'], startsWith('http://127.0.0.1:'));
      expect(sent!['client_id'], 'desktop-client');
    });

    test('declining on the Google page is a cancel', () async {
      final DesktopGoogleSignIn desktop = DesktopGoogleSignIn(
        clientId: 'desktop-client',
        clientSecret: '',
        openBrowser: fakeBrowser(error: 'access_denied'),
        exchange: (_) async => const DesktopGoogleTokens(idToken: 'x'),
      );
      await expectLater(
        desktop.signIn(),
        throwsA(
          isA<DesktopSignInException>().having(
            (e) => e.cancelled,
            'cancelled',
            true,
          ),
        ),
      );
    });

    test('a reply that does not match this sign-in is refused', () async {
      final DesktopGoogleSignIn desktop = DesktopGoogleSignIn(
        clientId: 'desktop-client',
        clientSecret: '',
        openBrowser: fakeBrowser(wrongState: true),
        exchange: (_) async => const DesktopGoogleTokens(idToken: 'x'),
      );
      await expectLater(
        desktop.signIn(),
        throwsA(
          isA<DesktopSignInException>().having(
            (e) => e.message,
            'message',
            contains('could not be verified'),
          ),
        ),
      );
    });

    test('Cancel stops a sign-in waiting for the browser', () async {
      late DesktopGoogleSignIn desktop;
      desktop = DesktopGoogleSignIn(
        clientId: 'desktop-client',
        clientSecret: '',
        openBrowser: (_) async => desktop.cancel(),
        exchange: (_) async => const DesktopGoogleTokens(idToken: 'x'),
      );
      await expectLater(
        desktop.signIn(),
        throwsA(
          isA<DesktopSignInException>().having(
            (e) => e.cancelled,
            'cancelled',
            true,
          ),
        ),
      );
    });

    test('without the desktop client it explains what is missing', () async {
      final DesktopGoogleSignIn desktop = DesktopGoogleSignIn(
        clientId: '',
        clientSecret: '',
      );
      await expectLater(
        desktop.signIn(),
        throwsA(
          isA<DesktopSignInException>().having(
            (e) => e.message,
            'message',
            contains('GOOGLE_DESKTOP_CLIENT_ID'),
          ),
        ),
      );
    });

    test('Windows offers sign-in only with the desktop client set up', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        final AuthService auth = AuthService.instance;
        expect(auth.signsInWithBrowser, isTrue);
        auth.debugDesktopConfigured = false;
        expect(auth.isGoogleSignInSupported, isFalse);
        expect(auth.unsupportedReason, contains('GOOGLE_DESKTOP_CLIENT_ID'));
        auth.debugDesktopConfigured = true;
        expect(auth.isGoogleSignInSupported, isTrue);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    test('Windows uses the store database settings saved for web', () {
      const FirebaseUserConfig web = FirebaseUserConfig(
        apiKey: 'AIzaSyA1234567890abcdefghijklmnopqrstuv',
        appId: '1:123:web:abc',
        messagingSenderId: '123',
        projectId: 'shop-one',
      );
      const FirebaseUserConfig windows = FirebaseUserConfig(
        apiKey: 'AIzaSyA1234567890abcdefghijklmnopqrstuv',
        appId: '1:123:web:win',
        messagingSenderId: '123',
        projectId: 'shop-one',
      );
      const ShopkeeperAccount onlyWeb = ShopkeeperAccount(
        uid: 'u',
        profile: StoreProfile(),
        storeDatabases: {'web': web},
      );
      expect(onlyWeb.storeDatabaseFor('windows'), web);
      expect(onlyWeb.storeDatabaseFor('android'), web);
      expect(onlyWeb.storeDatabaseFor('ios'), isNull);
      const ShopkeeperAccount both = ShopkeeperAccount(
        uid: 'u',
        profile: StoreProfile(),
        storeDatabases: {'web': web, 'windows': windows},
      );
      expect(both.storeDatabaseFor('windows'), windows);
    });
  });

  group('Camera scanner setting', () {
    test('off and locked on Windows; on by default on a phone', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        ScannerSettings.load();
        expect(ScannerSettings.cameraSupported, isFalse);
        expect(ScannerSettings.cameraEnabled, isFalse);
        await ScannerSettings.setCamera(true);
        expect(ScannerSettings.cameraEnabled, isFalse, reason: 'no camera');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }

      SharedPreferences.setMockInitialValues({});
      LocalStore.instance.debugReset();
      await LocalStore.instance.init();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        ScannerSettings.load();
        expect(ScannerSettings.cameraEnabled, isTrue);
        await ScannerSettings.setCamera(false);
        ScannerSettings.load(); // remembered on this device
        expect(ScannerSettings.cameraEnabled, isFalse);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('the Sell search bar shows the camera button only when on', (
      tester,
    ) async {
      await pumpPage(tester, const CartSearchBar());
      expect(find.byKey(const ValueKey('cart-camera-scan')), findsNothing);
      await pumpPage(tester, CartSearchBar(onScanPressed: () {}));
      expect(find.byKey(const ValueKey('cart-camera-scan')), findsOneWidget);
    });

    testWidgets('Profile toggle turns the camera scanner on and off', (
      tester,
    ) async {
      ScannerSettings.debugCameraSupported = true;
      ScannerSettings.camera.value = true;
      await pumpPage(tester, const ProfileScreen());
      final Finder toggle = find.byKey(const ValueKey('camera-scanner-toggle'));
      await tester.ensureVisible(toggle);
      await tester.pump();
      await tester.tap(toggle);
      await tester.pump();
      expect(ScannerSettings.cameraEnabled, isFalse);
      expect(LocalStore.instance.cameraScanner, isFalse);
    });

    testWidgets('Profile toggle is locked where there is no camera', (
      tester,
    ) async {
      ScannerSettings.debugCameraSupported = false;
      await pumpPage(tester, const ProfileScreen());
      final SwitchListTile tile = tester.widget(
        find.byKey(const ValueKey('camera-scanner-toggle')),
      );
      expect(tile.onChanged, isNull);
      expect(tile.value, isFalse);
      expect(
        find.textContaining('Not available on this computer'),
        findsOneWidget,
      );
    });
  });

  group('Google avatar', () {
    testWidgets('a photo that fails to load (e.g. HTTP 429) shows initials', (
      tester,
    ) async {
      // In tests every network image request fails, like a 429 would.
      const String url = 'https://lh3.googleusercontent.com/a/photo=s96-c';
      await pumpPage(
        tester,
        const AccountAvatar(photoUrl: url, name: 'Adil Tapadar'),
      );
      await tester.pumpAndSettle();
      expect(find.text('AT'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // The failed URL isn't requested again.
      await pumpPage(
        tester,
        const AccountAvatar(photoUrl: url, name: 'Adil Tapadar'),
      );
      expect(find.byKey(const ValueKey('avatar-photo')), findsNothing);
      expect(find.text('AT'), findsOneWidget);
    });

    test('initials come from the name, else the e-mail', () {
      expect(AccountAvatar.initialsFor('Ada', null), 'A');
      expect(AccountAvatar.initialsFor('Ada Lovelace', null), 'AL');
      expect(AccountAvatar.initialsFor('', 'zed@example.com'), 'Z');
      expect(AccountAvatar.initialsFor(null, null), '');
    });
  });

  group('Add Product with an existing barcode', () {
    Future<void> openSheet(WidgetTester tester) async {
      await pumpPage(
        tester,
        Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => AddProductSheet(
                  onAddProduct: (p) => Products.products.add(p),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    String textOf(WidgetTester tester, String label) =>
        tester.widget<TextField>(field(label)).controller!.text;

    bool discountLocked(WidgetTester tester) => tester
        .widget<IgnorePointer>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('discount-section')),
                matching: find.byType(IgnorePointer),
              )
              .first,
        )
        .ignoring;

    testWidgets('fills name and prices; stock stays editable', (tester) async {
      Products.products.add(product(stock: 5));
      await openSheet(tester);
      // A physical scanner types the code and presses Enter.
      await tester.enterText(field('Barcode'), '12345');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      expect(textOf(tester, 'Product Name'), 'Tea');
      expect(textOf(tester, 'Original Price'), '1.0');
      expect(textOf(tester, 'Selling Price'), '2.5');
      expect(textOf(tester, 'Initial Stock'), '1', reason: 'not the old stock');
      expect(discountLocked(tester), isTrue);

      await tester.enterText(field('Initial Stock'), '10');
      await tester.tap(find.text('Save Product'));
      await tester.pumpAndSettle();
      expect((Products.products.single as Map)['stock'], 15);
    });

    testWidgets('another barcode clears the fill-in and unlocks discounts', (
      tester,
    ) async {
      Products.products.add(product());
      await openSheet(tester);
      await tester.enterText(field('Barcode'), '12345');
      await tester.pump();
      expect(textOf(tester, 'Product Name'), 'Tea');

      await tester.enterText(field('Barcode'), '99999');
      await tester.pump();
      expect(textOf(tester, 'Product Name'), isEmpty);
      expect(textOf(tester, 'Selling Price'), isEmpty);
      expect(discountLocked(tester), isFalse);
    });

    testWidgets('the camera button follows the scanner setting', (
      tester,
    ) async {
      ScannerSettings.debugCameraSupported = true;
      await openSheet(tester);
      expect(find.byKey(const ValueKey('product-camera-scan')), findsNothing);
      Navigator.of(tester.element(find.byType(AddProductSheet))).pop();
      await tester.pumpAndSettle();

      ScannerSettings.camera.value = true;
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('product-camera-scan')), findsOneWidget);
    });
  });

  group('Physical POS scanner on the Sell screen', () {
    Future<void> scan(WidgetTester tester, String code) async {
      for (final String ch in code.split('')) {
        await tester.sendKeyEvent(
          LogicalKeyboardKey(LogicalKeyboardKey.digit0.keyId + int.parse(ch)),
          character: ch,
        );
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
    }

    int cartQty() => Cart.cart.isEmpty
        ? 0
        : ((Cart.cart.single as Map)['quantity'] as num).toInt();

    testWidgets('add, +1 per scan, stop at the stock, warn when unknown', (
      tester,
    ) async {
      Products.products.add(product(stock: 2));
      await pumpPage(tester, const HomeScreen());

      await scan(tester, '12345');
      expect(cartQty(), 1);
      expect(find.text('Added Tea to cart'), findsOneWidget);

      await scan(tester, '12345');
      expect(cartQty(), 2);

      await scan(tester, '12345');
      expect(cartQty(), 2, reason: 'never more than the stock');
      expect(find.byKey(const ValueKey('scan-stockLimit')), findsOneWidget);

      await scan(tester, '99999');
      expect(find.text('Product not found for barcode 99999.'), findsOneWidget);
    });

    testWidgets('an out-of-stock item is not added', (tester) async {
      Products.products.add(product(stock: 0));
      await pumpPage(tester, const HomeScreen());
      await scan(tester, '12345');
      expect(Cart.cart, isEmpty);
      expect(find.text('Tea is out of stock.'), findsOneWidget);
    });

    testWidgets('slow typing is not taken for a scan', (tester) async {
      Products.products.add(product());
      DateTime now = DateTime(2026, 12, 1);
      PosScannerListener.clock = () => now;
      addTearDown(() => PosScannerListener.clock = DateTime.now);
      await pumpPage(tester, const HomeScreen());
      for (final String ch in '12345'.split('')) {
        now = now.add(const Duration(milliseconds: 400));
        await tester.sendKeyEvent(
          LogicalKeyboardKey(LogicalKeyboardKey.digit0.keyId + int.parse(ch)),
          character: ch,
        );
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(Cart.cart, isEmpty);
    });

    testWidgets('a scanner typing into the focused search bar adds the item', (
      tester,
    ) async {
      Products.products.add(product());
      await pumpPage(tester, const HomeScreen());
      await tester.enterText(
        find.byKey(const ValueKey('cart-search')),
        '12345',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(cartQty(), 1);
      // A name search with Enter stays a search.
      await tester.enterText(find.byKey(const ValueKey('cart-search')), 'tea');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(cartQty(), 1);
    });
  });
}
