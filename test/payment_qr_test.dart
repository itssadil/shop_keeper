// A payment method's QR code: saved and synced with the method, set in
// Profile, and reported to the customer display when chosen at checkout.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shopkeeper/customer_display/customer_display_service.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/payments/payment_methods_bar.dart';
import 'package:shopkeeper/payments/payment_qr.dart';
import 'package:shopkeeper/products/drive_images.dart';
import 'package:shopkeeper/products/product_image_file.dart';
import 'package:shopkeeper/products/product_images.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/cart_summary_card.dart';

void main() {
  setUp(() {
    PaymentMethods.load([
      PaymentMethod.named('Cash'),
      PaymentMethod.named('Card'),
      PaymentMethod.named('bKash'),
    ], DateTime.utc(2026));
  });
  tearDown(PaymentMethods.reset);

  PaymentMethod method(String name) => PaymentMethods.byName(name)!;

  group('Saving', () {
    test('kept with the method, through save and sync', () {
      PaymentMethods.setQr('bkash', '  https://pay.example/shop-1 ');
      expect(method('bKash').qr, 'https://pay.example/shop-1');
      expect(method('bKash').hasQr, isTrue);
      final (List<PaymentMethod>, DateTime)? back = PaymentMethods.decode(
        PaymentMethods.encode(),
      );
      expect(
        back!.$1.firstWhere((m) => m.id == 'bkash').qr,
        'https://pay.example/shop-1',
      );
      // Methods without one save as before.
      expect(method('Card').toJson().containsKey('qr'), isFalse);
    });

    test('an empty value removes it', () {
      PaymentMethods.setQr('bkash', 'x');
      PaymentMethods.setQr('bkash', '');
      expect(method('bKash').hasQr, isFalse);
    });

    test('not for Cash; not too long', () {
      expect(PaymentMethods.canHaveQr('Cash'), isFalse);
      expect(PaymentMethods.canHaveQr('Due Payment'), isFalse);
      expect(PaymentMethods.canHaveQr('bKash'), isTrue);
      expect(
        () => PaymentMethods.setQr('cash', 'x'),
        throwsA(isA<PaymentMethodException>()),
      );
      expect(
        () => PaymentMethods.setQr(
          'bkash',
          'x' * (PaymentMethod.maxQrLength + 1),
        ),
        throwsA(isA<PaymentMethodException>()),
      );
      expect(method('bKash').hasQr, isFalse);
    });

    test('renaming or turning a method off keeps its QR code', () {
      PaymentMethods.setQr('bkash', 'bkash:0171');
      PaymentMethods.rename('bkash', 'bKash Merchant');
      PaymentMethods.setEnabled('bkash', false);
      expect(method('bKash Merchant').qr, 'bkash:0171');
    });
  });

  group('Profile', () {
    Future<void> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: PaymentMethodsBar()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a method\'s menu adds, shows and removes its QR code', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('method-cash')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('method-qr')), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('method-bkash')));
      await tester.pumpAndSettle();
      expect(find.text('Add payment QR code'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('method-qr')));
      await tester.pumpAndSettle();

      // Nothing typed: asks for it.
      await tester.tap(find.byKey(const ValueKey('payment-qr-save')));
      await tester.pump();
      expect(find.text('Paste the QR code\'s text or link.'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('payment-qr-text')),
        'bkash:01700000000',
      );
      await tester.pump();
      expect(find.byType(PaymentQrCode), findsOneWidget); // preview
      await tester.tap(find.byKey(const ValueKey('payment-qr-save')));
      await tester.pumpAndSettle();
      expect(method('bKash').qr, 'bkash:01700000000');

      await tester.tap(find.byKey(const ValueKey('method-bkash')));
      await tester.pumpAndSettle();
      expect(find.text('Change payment QR code'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('method-qr')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('payment-qr-remove')));
      await tester.pumpAndSettle();
      expect(method('bKash').hasQr, isFalse);
    });

    group('QR photo', () {
      late List<String> calls;
      int? failUpload;

      Uint8List pngQr({bool transparent = false}) {
        final img.Image image = img.Image(
          width: 1600,
          height: 1600,
          numChannels: transparent ? 4 : 3,
        );
        if (!transparent) image.clear(img.ColorRgb8(255, 255, 255));
        img.fillRect(
          image,
          x1: 100,
          y1: 100,
          x2: 500,
          y2: 500,
          color: img.ColorRgb8(0, 0, 0),
        );
        return img.encodePng(image);
      }

      setUp(() {
        calls = [];
        failUpload = null;
        ProductImages.debugAvailable = true;
        PaymentQrPhoto.inIsolate = false;
        ProductImages.debugDrive = DriveImages(
          token: () async => 'token',
          client: MockClient((http.Request r) async {
            calls.add('${r.method} ${r.url.path}');
            final String path = r.url.path;
            if (path.startsWith('/upload/') && failUpload != null) {
              return http.Response(
                jsonEncode({
                  'error': {
                    'code': failUpload,
                    'message':
                        'Request had insufficient authentication scopes.',
                  },
                }),
                failUpload!,
              );
            }
            if (r.method == 'GET' && path == '/drive/v3/files') {
              return http.Response(jsonEncode({'files': []}), 200);
            }
            if (r.method == 'POST' && path == '/drive/v3/files') {
              return http.Response(jsonEncode({'id': 'folder-1'}), 200);
            }
            if (r.method == 'POST' && path == '/upload/drive/v3/files') {
              return http.Response(
                jsonEncode({'id': 'qr-file-1', 'name': 'payment-qr-bkash.jpg'}),
                200,
              );
            }
            if (path.startsWith('/upload/drive/v3/files/')) {
              return http.Response(
                jsonEncode({'id': path.split('/').last, 'trashed': false}),
                200,
              );
            }
            if (path.endsWith('/permissions')) {
              return http.Response(jsonEncode({'id': 'anyone'}), 200);
            }
            if (r.method == 'DELETE') return http.Response('', 204);
            return http.Response('{}', 404);
          }),
        );
      });
      tearDown(() {
        ProductImages.debugAvailable = null;
        ProductImages.debugDrive = null;
        PaymentQrPhoto.debugPick = null;
        PaymentQrPhoto.inIsolate = true;
      });

      test('a PNG (even a transparent one) becomes a white-backed JPEG', () {
        for (final bool transparent in [false, true]) {
          final PreparedImage out = PaymentQrPhoto.prepare((
            name: 'qr.png',
            bytes: pngQr(transparent: transparent),
          ));
          expect(ProductImageFile.hasJpegBytes(out.bytes), isTrue);
          expect(out.width, PaymentQrPhoto.maxDimension);
          expect(out.resized, isTrue);
          final img.Image back = img.decodeJpg(out.bytes)!;
          // The corner (no QR there) is white, not black.
          expect(back.getPixel(990, 990).r, greaterThan(240));
        }
        expect(
          () => PaymentQrPhoto.prepare((
            name: 'qr.gif',
            bytes: Uint8List.fromList(utf8.encode('GIF89a')),
          )),
          throwsA(isA<ProductImageException>()),
        );
      });

      testWidgets('upload saves it to Drive, shared by link, on the method', (
        tester,
      ) async {
        PaymentQrPhoto.debugPick = () async => (name: 'qr.png', bytes: pngQr());
        await pump(tester);
        await tester.tap(find.byKey(const ValueKey('method-bkash')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('method-qr')));
        await tester.pumpAndSettle();
        expect(find.text('Upload QR photo'), findsOneWidget);
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const ValueKey('payment-qr-upload')));
          for (int i = 0; i < 20 && !method('bKash').hasQrImage; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        });
        await tester.pumpAndSettle();
        expect(method('bKash').qrImageId, 'qr-file-1');
        expect(method('bKash').qrImageVersion, greaterThan(0));
        expect(method('bKash').qr, isEmpty);
        expect(calls, contains('POST /upload/drive/v3/files'));
        expect(calls, contains('POST /drive/v3/files/qr-file-1/permissions'));
        expect(find.textContaining('QR photo saved'), findsOneWidget);
        // Saved and synced with the method.
        final PaymentMethod back = PaymentMethods.decode(
          PaymentMethods.encode(),
        )!.$1.firstWhere((m) => m.id == 'bkash');
        expect(back.qrImageId, 'qr-file-1');

        // Reopened: the photo, "Replace QR photo"; text replaces it.
        await tester.tap(find.byKey(const ValueKey('method-bkash')));
        await tester.pumpAndSettle();
        expect(find.text('Change payment QR code'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('method-qr')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('payment-qr-image')), findsOneWidget);
        expect(find.text('Replace QR photo'), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('payment-qr-text')),
          'bkash:0171',
        );
        await tester.tap(find.byKey(const ValueKey('payment-qr-save')));
        await tester.pumpAndSettle();
        expect(method('bKash').qr, 'bkash:0171');
        expect(method('bKash').hasQrImage, isFalse);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        expect(calls, contains('DELETE /drive/v3/files/qr-file-1'));
      });

      testWidgets('Drive refusing the upload: a clear message, nothing saved', (
        tester,
      ) async {
        failUpload = 403;
        PaymentQrPhoto.debugPick = () async => (name: 'qr.png', bytes: pngQr());
        await pump(tester);
        await tester.tap(find.byKey(const ValueKey('method-bkash')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('method-qr')));
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const ValueKey('payment-qr-upload')));
          await Future<void>.delayed(const Duration(milliseconds: 400));
        });
        await tester.pumpAndSettle();
        expect(
          find.textContaining('couldn\'t be saved to Google Drive'),
          findsOneWidget,
        );
        expect(method('bKash').hasQr, isFalse);
      });

      testWidgets(
        'no Drive here (signed out, demo): upload is off, text works',
        (tester) async {
          ProductImages.debugAvailable = false;
          await pump(tester);
          await tester.tap(find.byKey(const ValueKey('method-bkash')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('method-qr')));
          await tester.pumpAndSettle();
          final OutlinedButton upload = tester.widget<OutlinedButton>(
            find.ancestor(
              of: find.text('Upload QR photo'),
              matching: find.byType(OutlinedButton),
            ),
          );
          expect(upload.onPressed, isNull);
          expect(
            find.textContaining('paste the QR text instead'),
            findsOneWidget,
          );
        },
      );
    });
  });

  testWidgets('checkout reports the chosen method to the customer display', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Cart.cart
      ..clear()
      ..add({'name': 'Tea', 'price': 5.0, 'quantity': 1, 'isSelected': true});
    addTearDown(Cart.cart.clear);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: CartSummaryCard(
              subtotal: 5,
              discounts: 0,
              tax: 0,
              grandTotal: 5,
              onCompleteSale: (_, _) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final CustomerDisplay hub = CustomerDisplay.instance;
    expect(hub.payMethod, 'Cash');
    await tester.tap(find.text('bKash'));
    await tester.pump();
    expect(hub.payMethod, 'bKash');
    // The checkout panel closes (the sale is done): nothing chosen.
    await tester.pumpWidget(const SizedBox());
    expect(hub.payMethod, isEmpty);
  });
}
