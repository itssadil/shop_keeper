import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/cart/quick_keys.dart';
import 'package:shopkeeper/data_manager/data_cleanup.dart';
import 'package:shopkeeper/data_manager/storage_usage.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/products/drive_images.dart';
import 'package:shopkeeper/products/image_storage_card.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/products/product_image_file.dart';
import 'package:shopkeeper/products/product_image_widgets.dart';
import 'package:shopkeeper/products/product_images.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/add_product_sheet.dart';
import 'package:shopkeeper/widgets/edit_product_dialog.dart';
import 'package:shopkeeper/widgets/product_list_tile_card.dart';

/// A JPEG of [w]×[h] (a gradient, or noise for a big file).
Uint8List jpeg(int w, int h, {bool noise = false, int quality = 90}) {
  final img.Image image = img.Image(width: w, height: h);
  int seed = 7;
  for (final img.Pixel px in image) {
    if (noise) {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      px.setRgb(seed & 255, (seed >> 8) & 255, (seed >> 16) & 255);
    } else {
      px.setRgb(px.x * 255 ~/ w, px.y * 255 ~/ h, 128);
    }
  }
  return img.encodeJpg(image, quality: quality);
}

Map<String, dynamic> item(String name, String barcode) => {
  'type': 'product',
  'name': name,
  'barcode': barcode,
  'ogPrice': 1.0,
  'price': 2.5,
  'stock': 5,
  'quantity': 1,
  'discountType': 'percentages',
  'discountValue': 0,
  'isSelected': false,
};

/// Google Drive, as far as Shopkeeper uses it.
class FakeDrive {
  final Map<String, String> names = {}; // id → name
  final Map<String, Uint8List> content = {};
  final Map<String, List<String>> parents = {};
  final List<String> calls = [];
  final List<String> shared = [];
  String? folder;
  int _next = 0;
  int? failWith; // every upload answers with this status
  int? failDelete; // every delete answers with this status
  final List<String> deleted = []; // permanently deleted IDs
  bool expired = false; // the next request answers 401
  int limit = 15 * 1024 * 1024 * 1024;
  int usage = 4 * 1024 * 1024 * 1024;

  late final MockClient client = MockClient((http.Request r) async {
    final String path = r.url.path;
    calls.add('${r.method} $path');
    if (expired) {
      expired = false;
      return http.Response(
        jsonEncode({
          'error': {'code': 401, 'message': 'Invalid Credentials'},
        }),
        401,
      );
    }
    if (r.headers['Authorization'] != 'Bearer good-token') {
      return http.Response('{}', 401);
    }
    if (path == '/drive/v3/about') {
      return http.Response(
        jsonEncode({
          'storageQuota': {'limit': '$limit', 'usage': '$usage'},
          'user': {'emailAddress': 'store@example.test'},
        }),
        200,
      );
    }
    if (path == '/drive/v3/files' && r.method == 'GET') {
      final String q = r.url.queryParameters['q'] ?? '';
      if (q.contains('google-apps.folder')) {
        return http.Response(
          jsonEncode({
            'files': [
              if (folder != null) {'id': folder},
            ],
          }),
          200,
        );
      }
      final String name = RegExp(r"name='([^']+)'").firstMatch(q)!.group(1)!;
      return http.Response(
        jsonEncode({
          'files': [
            for (final e in names.entries)
              if (e.value == name) {'id': e.key},
          ],
        }),
        200,
      );
    }
    if (path == '/drive/v3/files' && r.method == 'POST') {
      folder = 'folder-1';
      return http.Response(jsonEncode({'id': folder}), 200);
    }
    if (r.method == 'DELETE' && path.startsWith('/drive/v3/files/')) {
      final String id = path.split('/').last;
      if (failDelete != null) {
        return http.Response(
          jsonEncode({
            'error': {'code': failDelete, 'message': 'Not allowed'},
          }),
          failDelete!,
        );
      }
      if (names.remove(id) == null) {
        return http.Response(
          jsonEncode({
            'error': {'code': 404, 'message': 'File not found: $id.'},
          }),
          404,
        );
      }
      content.remove(id);
      deleted.add(id);
      return http.Response('', 204);
    }
    if (path.endsWith('/permissions')) {
      final Map body = jsonDecode(r.body) as Map;
      expect(body, {'role': 'reader', 'type': 'anyone'});
      shared.add(path.split('/')[4]);
      return http.Response(jsonEncode({'id': 'anyoneWithLink'}), 200);
    }
    if (path.startsWith('/upload/drive/v3/files')) {
      if (failWith != null) {
        return http.Response(
          jsonEncode({
            'error': {
              'code': failWith,
              'message': 'Nope',
              'errors': [
                {'reason': 'storageQuotaExceeded'},
              ],
            },
          }),
          failWith!,
        );
      }
      expect(r.url.queryParameters['uploadType'], 'multipart');
      expect(r.headers['Content-Type'], startsWith('multipart/related'));
      final (Map meta, Uint8List bytes) = _parts(r);
      expect(meta['mimeType'], 'image/jpeg');
      if (r.method == 'PATCH') {
        final String id = path.split('/').last;
        if (!names.containsKey(id)) {
          return http.Response(
            jsonEncode({
              'error': {'code': 404, 'message': 'File not found'},
            }),
            404,
          );
        }
        names[id] = '${meta['name']}';
        content[id] = bytes;
        return http.Response(jsonEncode({'id': id}), 200);
      }
      final String id = 'file-${++_next}';
      names[id] = '${meta['name']}';
      content[id] = bytes;
      parents[id] = [for (final p in meta['parents'] as List) '$p'];
      return http.Response(jsonEncode({'id': id, 'name': names[id]}), 200);
    }
    return http.Response('{}', 404);
  });

  static (Map, Uint8List) _parts(http.Request r) {
    final Uint8List all = r.bodyBytes;
    final String head = latin1.decode(all);
    final int jsonStart = head.indexOf('{');
    final int jsonEnd = head.indexOf('\r\n--', jsonStart);
    final Map meta = jsonDecode(head.substring(jsonStart, jsonEnd)) as Map;
    final int dataStart =
        head.indexOf('\r\n\r\n', head.indexOf('image/jpeg', jsonEnd)) + 4;
    final int dataEnd = head.lastIndexOf('\r\n--');
    return (meta, Uint8List.sublistView(all, dataStart, dataEnd));
  }

  DriveImages images() =>
      DriveImages(token: () async => 'good-token', client: client);
}

Future<void> pumpPage(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(600, 1600),
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(body: child),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Finder field(String labelStart) => find.byWidgetPredicate(
  (w) =>
      w is TextField && (w.decoration?.labelText ?? '').startsWith(labelStart),
);

Future<void> openAdd(WidgetTester tester) async {
  await pumpPage(
    tester,
    Builder(
      builder: (context) => TextButton(
        onPressed: () => showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          builder: (_) =>
              AddProductSheet(onAddProduct: (p) => Products.products.add(p)),
        ),
        child: const Text('open'),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> openEdit(WidgetTester tester) async {
  await pumpPage(
    tester,
    Builder(
      builder: (context) => TextButton(
        onPressed: () => showDialog(
          context: context,
          builder: (_) => EditProductDialog(
            index: 0,
            isForCart: false,
            products: Products.products,
            onStateChanged: () {},
          ),
        ),
        child: const Text('open edit'),
      ),
    ),
  );
  await tester.tap(find.text('open edit'));
  await tester.pumpAndSettle();
}

Future<void> tapVisible(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

String statusText(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('product-image-status'))).data!;

/// A cart line's name with one of it: a receipt row ("1x Tea") in the wide
/// till's cart panel, "Tea (x1)" on narrower screens.
String cartText(Size size, String name) =>
    size.width >= 840 ? '1x $name' : '$name (x1)';

void main() {
  late FakeDrive drive;
  late Uint8List small;

  setUpAll(() {
    small = jpeg(300, 200);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    Products.products.clear();
    Cart.cart.clear();
    Discounts.discounts.clear();
    StoreProfileState.notifier.value = const StoreProfile();
    ProductCategories.load(null);
    drive = FakeDrive();
    ProductImages.debugDrive = drive.images();
    ProductImages.debugAvailable = true;
    ProductImagePicking.prepareInIsolate = false;
    ProductImagePicking.debugPick = () async =>
        (name: 'IMG_2041.JPG', bytes: small);
    ImageStorageCard.lastQuota = null;
  });

  tearDown(() {
    ProductImages.debugDrive = null;
    ProductImages.debugAvailable = null;
    ProductImagePicking.debugPick = null;
    AuthService.instance.debugDriveToken = null;
    AuthService.instance.clearDriveToken();
  });

  group('JPEG only, card-sized', () {
    test('only .jpg / .jpeg names and real JPEG data are accepted', () {
      for (final String name in ['a.jpg', 'B.JPEG', 'c.Jpg', ' d.jpeg ']) {
        expect(ProductImageFile.hasJpegName(name), isTrue, reason: name);
      }
      for (final String name in ['a.png', 'b.webp', 'c.jpg.png', 'jpg', '']) {
        expect(ProductImageFile.hasJpegName(name), isFalse, reason: name);
      }
      expect(
        () => ProductImageFile.prepare(name: 'photo.png', bytes: small),
        throwsA(
          isA<ProductImageException>().having(
            (e) => e.message,
            'message',
            contains('Only JPEG'),
          ),
        ),
      );
      final Uint8List png = Uint8List.fromList(
        img.encodePng(img.Image(width: 4, height: 4)),
      );
      expect(
        () => ProductImageFile.prepare(name: 'renamed.jpg', bytes: png),
        throwsA(
          isA<ProductImageException>().having(
            (e) => e.message,
            'message',
            contains('not a JPEG'),
          ),
        ),
      );
    });

    test('a small JPEG is kept exactly as it is', () {
      final PreparedImage p = ProductImageFile.prepare(
        name: 'tea.jpg',
        bytes: small,
      );
      expect(p.bytes, same(small));
      expect((p.width, p.height), (300, 200));
      expect(p.resized, isFalse);
    });

    test('a big photo is scaled to 512 px and kept under 400 KB', () {
      final Uint8List big = jpeg(1600, 1200, noise: true, quality: 95);
      expect(big.length, greaterThan(ProductImageFile.maxBytes));
      final PreparedImage p = ProductImageFile.prepare(
        name: 'camera.jpeg',
        bytes: big,
      );
      expect((p.width, p.height), (512, 384));
      expect(p.resized, isTrue);
      expect(p.bytes.length, lessThanOrEqualTo(ProductImageFile.maxBytes));
      expect(ProductImageFile.hasJpegBytes(p.bytes), isTrue);

      final PreparedImage tall = ProductImageFile.prepare(
        name: 'tall.jpg',
        bytes: jpeg(400, 900),
      );
      expect((tall.width, tall.height), (228, 512));
    });

    test('a huge file is refused before it is opened', () {
      final Uint8List huge = Uint8List(ProductImageFile.maxSourceBytes + 1)
        ..setAll(0, [0xFF, 0xD8, 0xFF]);
      expect(
        () => ProductImageFile.prepare(name: 'huge.jpg', bytes: huge),
        throwsA(
          isA<ProductImageException>().having(
            (e) => e.message,
            'message',
            contains('too large'),
          ),
        ),
      );
    });

    test('the Drive name is <barcode>.jpg', () {
      expect(ProductImageFile.fileNameFor(' 890100 '), '890100.jpg');
    });
  });

  group('Google Drive upload', () {
    test(
      'first upload: a folder, <barcode>.jpg in it, shared by link',
      () async {
        final DriveImageRef ref = await drive.images().upload(
          barcode: '890100',
          bytes: small,
        );
        expect(ref.name, '890100.jpg');
        expect(drive.names[ref.id], '890100.jpg');
        expect(drive.content[ref.id], small);
        expect(drive.parents[ref.id], ['folder-1']);
        expect(drive.shared, [ref.id]);
        expect(
          drive.calls.where((c) => c == 'POST /drive/v3/files').length,
          1,
          reason: 'the folder is made once',
        );
        // A second product reuses the folder.
        final DriveImageRef other = await drive.images().upload(
          barcode: 'K1',
          bytes: small,
        );
        expect(drive.parents[other.id], ['folder-1']);
        expect(drive.calls.where((c) => c == 'POST /drive/v3/files').length, 1);
      },
    );

    test('uploading again replaces the same file (same ID and link)', () async {
      final DriveImageRef first = await drive.images().upload(
        barcode: '890100',
        bytes: small,
      );
      final Uint8List next = jpeg(200, 200);
      final DriveImageRef again = await drive.images().upload(
        barcode: '890100',
        bytes: next,
        existingId: first.id,
      );
      expect(again.id, first.id);
      expect(drive.content[first.id], next);
      expect(drive.names.length, 1);
      expect(drive.shared, [first.id], reason: 'shared once');
      expect(drive.calls.last, 'PATCH /upload/drive/v3/files/${first.id}');
    });

    test(
      'a photo deleted from Drive is uploaded again as a new file',
      () async {
        final DriveImageRef ref = await drive.images().upload(
          barcode: '890100',
          bytes: small,
          existingId: 'deleted-in-drive',
        );
        expect(ref.id, isNot('deleted-in-drive'));
        expect(drive.names[ref.id], '890100.jpg');
      },
    );

    test('an older <barcode>.jpg in the folder is reused', () async {
      drive.folder = 'folder-1';
      drive.names['old-1'] = '890100.jpg';
      final DriveImageRef ref = await drive.images().upload(
        barcode: '890100',
        bytes: small,
      );
      expect(ref.id, 'old-1');
      expect(drive.names.length, 1);
    });

    test('Drive full and expired access give readable errors', () async {
      drive.failWith = 403;
      await expectLater(
        drive.images().upload(barcode: '1', bytes: small),
        throwsA(
          isA<DriveImageException>().having(
            (e) => e.message,
            'message',
            contains('Drive is full'),
          ),
        ),
      );
      drive
        ..failWith = null
        ..expired = true;
      await expectLater(
        drive.images().quota(),
        throwsA(
          isA<DriveImageException>().having(
            (e) => e.authExpired,
            'authExpired',
            isTrue,
          ),
        ),
      );
    });

    test('an expired token is replaced once and the upload retried', () async {
      int asked = 0;
      AuthService.instance.debugDriveToken = ({required interactive}) async {
        asked++;
        return 'good-token';
      };
      ProductImages.debugDrive = DriveImages(
        token: () async => (await AuthService.instance.driveAccessToken())!,
        client: drive.client,
      );
      drive.expired = true;
      final DriveImageRef ref = await ProductImages.upload(
        barcode: '42',
        image: ProductImageFile.prepare(name: 'x.jpg', bytes: small),
      );
      expect(ref.name, '42.jpg');
      expect(asked, 2, reason: 'the rejected token was forgotten');
    });

    test('the product keeps the Drive ID, name and version', () {
      final Map<String, dynamic> p = item('Tea', '890100');
      expect(ProductImages.has(p), isFalse);
      expect(ProductImages.thumbnailUrl(p), isNull);
      ProductImages.set(
        p,
        const DriveImageRef(id: 'abc', name: '890100.jpg'),
        at: DateTime.fromMillisecondsSinceEpoch(1000),
      );
      expect(p['imageId'], 'abc');
      expect(p['imageName'], '890100.jpg');
      expect(p['imageVersion'], 1000);
      final Uri url = Uri.parse(ProductImages.thumbnailUrl(p, width: 96)!);
      expect(url.host, 'drive.google.com');
      expect(url.queryParameters, {'id': 'abc', 'sz': 'w96', 'v': '1000'});
    });
  });

  group('Add Product photo', () {
    Future<void> fill(WidgetTester tester, String barcode) async {
      await tester.enterText(field('Product Name'), 'Green Tea');
      await tester.enterText(
        find.byKey(const ValueKey('product-barcode')),
        barcode,
      );
      await tester.enterText(field('Original Price'), '1');
      await tester.enterText(field('Selling Price'), '2');
      await tester.pumpAndSettle();
    }

    testWidgets('a JPEG is checked, named <barcode>.jpg and uploaded on '
        'Save; the product keeps its Drive ID', (tester) async {
      await openAdd(tester);
      await fill(tester, '777123');
      expect(statusText(tester), 'No photo');
      await tapVisible(tester, find.byKey(const Key('product-image-pick')));
      expect(statusText(tester), contains('Uploads as 777123.jpg'));
      expect(find.byKey(const Key('product-image-pending')), findsOneWidget);
      expect(drive.calls, isEmpty, reason: 'nothing uploads until Save');

      await tapVisible(tester, find.byKey(const Key('add-product-save')));
      expect(Products.products, hasLength(1));
      final Map p = Products.products.single as Map;
      final String id = p['imageId'] as String;
      expect(drive.names[id], '777123.jpg', reason: 'renamed from IMG_2041');
      expect(p['imageName'], '777123.jpg');
      expect(p['imageVersion'], isA<int>());
      expect(find.byType(AddProductSheet), findsNothing);
    });

    testWidgets('a non-JPEG is refused with a clear message', (tester) async {
      ProductImagePicking.debugPick = () async => (
        name: 'label.png',
        bytes: Uint8List.fromList(
          img.encodePng(img.Image(width: 2, height: 2)),
        ),
      );
      await openAdd(tester);
      await fill(tester, '777124');
      await tapVisible(tester, find.byKey(const Key('product-image-pick')));
      expect(
        find.byKey(const Key('product-image-field-error')),
        findsOneWidget,
      );
      expect(find.textContaining('Only JPEG'), findsOneWidget);
      expect(statusText(tester), 'No photo');
    });

    testWidgets('a failed upload keeps the sheet open and adds nothing', (
      tester,
    ) async {
      drive.failWith = 403;
      await openAdd(tester);
      await fill(tester, '777125');
      await tapVisible(tester, find.byKey(const Key('product-image-pick')));
      await tapVisible(tester, find.byKey(const Key('add-product-save')));
      expect(Products.products, isEmpty);
      expect(find.textContaining('Photo not uploaded'), findsOneWidget);
      // Save without the photo instead.
      await tapVisible(tester, find.byKey(const Key('product-image-clear')));
      await tapVisible(tester, find.byKey(const Key('add-product-save')));
      expect(Products.products, hasLength(1));
      expect(ProductImages.has(Products.products.single as Map), isFalse);
    });

    testWidgets('an existing product\'s barcode hides the picker and shows '
        'that product\'s photo instead', (tester) async {
      final Map<String, dynamic> withPhoto = item('Cola', '500');
      ProductImages.set(
        withPhoto,
        const DriveImageRef(id: 'cola-id', name: '500.jpg'),
      );
      Products.products.addAll([withPhoto, item('Bread', '600')]);
      await openAdd(tester);

      await tester.enterText(
        find.byKey(const ValueKey('product-barcode')),
        '500',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('product-image-field')), findsNothing);
      expect(find.byKey(const Key('product-image-pick')), findsNothing);
      expect(find.byKey(const Key('product-image-existing')), findsOneWidget);
      expect(find.textContaining('Photo: 500.jpg'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('product-barcode')),
        '600',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('has no photo'), findsOneWidget);

      // Another barcode: the picker is back.
      await tester.enterText(
        find.byKey(const ValueKey('product-barcode')),
        '601',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('product-image-existing')), findsNothing);
      expect(find.byKey(const Key('product-image-field')), findsOneWidget);
    });

    testWidgets('signed out or in the demo: no picker, a reason instead', (
      tester,
    ) async {
      ProductImages.debugAvailable = false;
      await openAdd(tester);
      expect(find.byKey(const Key('product-image-pick')), findsNothing);
      expect(
        find.byKey(const Key('product-image-unavailable')),
        findsOneWidget,
      );
    });
  });

  group('Edit Product photo', () {
    testWidgets('adding a photo uploads <barcode>.jpg', (tester) async {
      Products.products.add(item('Tea', '890100'));
      await openEdit(tester);
      await tapVisible(tester, find.byKey(const Key('product-image-pick')));
      await tapVisible(tester, find.byKey(const Key('edit-product-save')));
      final Map p = Products.products.single as Map;
      expect(drive.names[p['imageId']], '890100.jpg');
      expect(find.byType(EditProductDialog), findsNothing);
    });

    testWidgets('replacing the photo updates the same Drive file', (
      tester,
    ) async {
      final DriveImageRef first = await drive.images().upload(
        barcode: '890100',
        bytes: small,
      );
      final Map<String, dynamic> tea = item('Tea', '890100');
      ProductImages.set(tea, first, at: DateTime(2026, 1, 1));
      Products.products.add(tea);
      final Uint8List next = jpeg(120, 120);
      ProductImagePicking.debugPick = () async =>
          (name: 'new.jpeg', bytes: next);

      await openEdit(tester);
      expect(statusText(tester), '890100.jpg in Google Drive');
      await tapVisible(tester, find.byKey(const Key('product-image-pick')));
      await tapVisible(tester, find.byKey(const Key('edit-product-save')));

      final Map p = Products.products.single as Map;
      expect(p['imageId'], first.id);
      expect(drive.content[first.id], next);
      expect(drive.names.length, 1);
      expect(
        p['imageVersion'],
        greaterThan(DateTime(2026, 1, 1).millisecondsSinceEpoch),
      );
    });
  });

  group('Product cards', () {
    Widget card(Map item, {bool cart = false, bool discount = false}) =>
        ProductListTileCard(
          item: item,
          isForCart: cart,
          isDiscountRow: discount,
          onTap: () {},
          onCartAction: () {},
        );

    testWidgets('a product with a photo shows its Drive thumbnail; '
        'one without shows a placeholder', (tester) async {
      final Map<String, dynamic> tea = item('Tea', '890100')
        ..['discountValue'] = 10;
      ProductImages.set(
        tea,
        const DriveImageRef(id: 'tea-id', name: '890100.jpg'),
      );
      await pumpPage(
        tester,
        Column(children: [card(tea), card(item('Bread', '600'))]),
        size: const Size(360, 600),
      );
      expect(tester.takeException(), isNull);
      final Image image = tester.widget<Image>(
        find.byKey(const Key('product-image-network')),
      );
      expect(
        (image.image as ResizeImage).imageProvider,
        isA<NetworkImage>().having((n) => n.url, 'url', contains('id=tea-id')),
      );
      expect(find.byKey(const Key('product-image-none')), findsOneWidget);

      // Compact and the same size on every card, beside the text.
      final List<Size> thumbs = tester
          .widgetList(find.byKey(const Key('product-thumbnail')))
          .map((w) => tester.getSize(find.byWidget(w)))
          .toList();
      expect(thumbs, [const Size(48, 48), const Size(48, 48)]);
      final Rect thumb = tester.getRect(
        find.byKey(const Key('product-thumbnail')).first,
      );
      final Rect name = tester.getRect(find.text('Tea'));
      expect(thumb.right, lessThan(name.left));
      // The discount line still fits on the card.
      expect(find.textContaining('10% OFF'), findsOneWidget);
    });

    testWidgets('a photo that can\'t load (offline) falls back to an icon', (
      tester,
    ) async {
      final Map<String, dynamic> tea = item('Tea', '890100');
      ProductImages.set(tea, const DriveImageRef(id: 'x', name: '890100.jpg'));
      await pumpPage(tester, card(tea), size: const Size(360, 300));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      // Tests have no network, so the image fails like it would offline.
      expect(find.byKey(const Key('product-image-error')), findsOneWidget);
    });

    testWidgets('no thumbnail on discount rows or membership card lines', (
      tester,
    ) async {
      await pumpPage(
        tester,
        Column(
          children: [
            card({
              'type': 'discount',
              'name': '10% off',
              'barcode': 'd-1',
              'discountType': 'percentages',
              'discountValue': 10,
            }, discount: true),
            card(Membership.cardLine(MemberTier.gold), cart: true),
          ],
        ),
        size: const Size(360, 600),
      );
      expect(find.byKey(const Key('product-thumbnail')), findsNothing);
    });
  });

  group('Sell screen: photos on cart lines', () {
    final Finder search = find.byKey(const ValueKey('cart-search'));

    /// Scans [barcode] into the cart like a scanner (text + Enter).
    Future<void> scan(WidgetTester tester, String barcode) async {
      await tester.enterText(search, barcode);
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(milliseconds: 300));
    }

    Finder lineOf(String name) => find.ancestor(
      of: find.textContaining(name),
      matching: find.byType(ProductListTileCard),
    );

    String? photoUrlIn(WidgetTester tester, Finder line) {
      final Finder net = find.descendant(
        of: line,
        matching: find.byKey(const Key('product-image-network')),
      );
      if (net.evaluate().isEmpty) return null;
      final Image image = tester.widget<Image>(net);
      return ((image.image as ResizeImage).imageProvider as NetworkImage).url;
    }

    Future<void> sell(WidgetTester tester, Size size) async {
      final Map<String, dynamic> tea = item('Green Tea', '11111111')
        ..['discountValue'] = 10;
      ProductImages.set(
        tea,
        const DriveImageRef(id: 'tea-photo', name: '11111111.jpg'),
      );
      Products.products.addAll([tea, item('Bread', '22222222')]);
      await pumpPage(tester, const HomeScreen(), size: size, settle: false);
      await scan(tester, '11111111');
      await scan(tester, '22222222');
    }

    for (final (String label, Size size) in const [
      ('mobile', Size(360, 1400)),
      ('tablet', Size(768, 1400)),
      ('desktop', Size(1280, 1400)),
    ]) {
      testWidgets('$label: a carted product shows its Drive photo, one '
          'without a photo a placeholder, both compact', (tester) async {
        await sell(tester, size);
        expect(tester.takeException(), isNull);

        final Finder tea = lineOf('Green Tea');
        final Finder bread = lineOf('Bread');
        expect(tea, findsOneWidget);
        expect(bread, findsOneWidget);
        expect(photoUrlIn(tester, tea), contains('id=tea-photo'));
        expect(
          find.descendant(
            of: bread,
            matching: find.byKey(const Key('product-image-none')),
          ),
          findsOneWidget,
        );

        // 40 px, left of the name; the price and cart button still fit.
        for (final Finder line in [tea, bread]) {
          final Finder thumb = find.descendant(
            of: line,
            matching: find.byKey(const Key('cart-line-thumbnail')),
          );
          expect(thumb, findsOneWidget);
          expect(tester.getSize(thumb), const Size(40, 40));
          final Rect card = tester.getRect(line);
          expect(tester.getRect(thumb).top, greaterThan(card.top));
          expect(tester.getRect(thumb).bottom, lessThan(card.bottom));
          expect(card.right, lessThanOrEqualTo(size.width));
        }
        final Rect thumb = tester.getRect(
          find.descendant(
            of: tea,
            matching: find.byKey(const Key('cart-line-thumbnail')),
          ),
        );
        expect(
          thumb.right,
          lessThan(tester.getRect(find.text(cartText(size, 'Green Tea'))).left),
        );
        // The discount line is still shown on the photo's row.
        expect(
          find.descendant(of: tea, matching: find.textContaining('10% OFF')),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 5));
      });
    }

    testWidgets('the cart shows the product\'s current photo (changed '
        'after it was carted); quantities still work', (tester) async {
      await sell(tester, const Size(600, 1400));
      expect(photoUrlIn(tester, lineOf('Green Tea')), contains('id=tea-photo'));

      // A new photo on another device / in Edit Product.
      ProductImages.set(
        Products.products.first as Map,
        const DriveImageRef(id: 'new-photo', name: '11111111.jpg'),
      );
      await scan(tester, '11111111'); // quantity 2, cart rebuilds
      expect(photoUrlIn(tester, lineOf('Green Tea')), contains('id=new-photo'));
      expect(find.text('Green Tea (x2)'), findsOneWidget);
      // The cart line itself is unchanged apart from the quantity.
      final Map line = Cart.cart.firstWhere(
        (c) => c is Map && c['barcode'] == '11111111',
      ) as Map;
      expect(line['quantity'], 2);
      await tester.pump(const Duration(seconds: 5));
    });

    test('photo source: the catalogue product by barcode, else the line', () {
      final Map<String, dynamic> withPhoto = item('Tea', '1')
        ..[ProductImages.idKey] = 'cat';
      final Map<String, dynamic> line = item('Tea', '1')
        ..[ProductImages.idKey] = 'old';
      expect(
        ProductImages.idOf(
          ProductImages.photoSourceFor(line, catalogue: [withPhoto]),
        ),
        'cat',
      );
      // Deleted from the catalogue: the line's own (copied) photo.
      expect(
        ProductImages.idOf(ProductImages.photoSourceFor(line, catalogue: [])),
        'old',
      );
      final Map<String, dynamic> manual = {'name': 'Misc', 'price': 1};
      expect(
        ProductImages.photoSourceFor(manual, catalogue: [withPhoto]),
        same(manual),
      );
    });
  });

  group('Sell screen: photos in name suggestions and quick keys', () {
    String? photoUrlIn(WidgetTester tester, Finder scope) {
      final Finder net = find.descendant(
        of: scope,
        matching: find.byKey(const Key('product-image-network')),
      );
      if (net.evaluate().isEmpty) return null;
      final Image image = tester.widget<Image>(net);
      return ((image.image as ResizeImage).imageProvider as NetworkImage).url;
    }

    bool placeholderIn(Finder scope) => find
        .descendant(
          of: scope,
          matching: find.byKey(const Key('product-image-none')),
        )
        .evaluate()
        .isNotEmpty;

    /// Green Tea has a photo, Bread none; both are quick keys and both
    /// match the name search "ea". A long name checks nothing crowds.
    Future<void> till(WidgetTester tester, Size size) async {
      final Map<String, dynamic> tea = item('Green Tea', '11111111')
        ..[QuickKeys.key] = true;
      ProductImages.set(
        tea,
        const DriveImageRef(id: 'tea-photo', name: '11111111.jpg'),
      );
      Products.products.addAll([
        tea,
        item('Bread', '22222222')..[QuickKeys.key] = true,
        item('Extra large wholemeal seeded sandwich bread loaf', '33333333')
          ..[QuickKeys.key] = true,
      ]);
      await pumpPage(tester, const HomeScreen(), size: size, settle: false);
    }

    for (final (String label, Size size) in const [
      ('mobile', Size(360, 1400)),
      ('tablet', Size(768, 1400)),
      ('desktop', Size(1280, 1400)),
    ]) {
      testWidgets('$label: name suggestions show the Drive photo or a '
          'placeholder, compact, and still add to the cart', (tester) async {
        await till(tester, size);
        await tester.enterText(find.byKey(const ValueKey('cart-search')), 'ea');
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);

        final Finder teaRow = find.byKey(
          const ValueKey('search-suggestion-11111111'),
        );
        final Finder breadRow = find.byKey(
          const ValueKey('search-suggestion-22222222'),
        );
        expect(teaRow, findsOneWidget);
        expect(breadRow, findsOneWidget);
        expect(photoUrlIn(tester, teaRow), contains('id=tea-photo'));
        expect(placeholderIn(breadRow), isTrue);
        expect(photoUrlIn(tester, breadRow), isNull);

        for (final String code in ['11111111', '22222222', '33333333']) {
          final Finder row = find.byKey(ValueKey('search-suggestion-$code'));
          final Finder thumb = find.byKey(
            ValueKey('suggestion-thumbnail-$code'),
          );
          expect(tester.getSize(thumb), const Size(36, 36));
          final Rect r = tester.getRect(row);
          final Rect t = tester.getRect(thumb);
          expect(r.contains(t.center), isTrue);
          expect(r.right, lessThanOrEqualTo(size.width));
          // The name, then price and stock, sit right of the photo.
          final Finder name = find.descendant(
            of: row,
            matching: find.byType(Text),
          );
          expect(tester.getRect(name.first).left, greaterThan(t.right));
          expect(
            find.descendant(of: row, matching: find.textContaining('stock 5')),
            findsOneWidget,
          );
        }

        // A tap still adds it (same rules as a scan).
        await tester.tap(breadRow);
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          Cart.cart.any((c) => c is Map && c['barcode'] == '22222222'),
          isTrue,
        );
        expect(find.byKey(const ValueKey('search-suggestions')), findsNothing);
        await tester.pump(const Duration(seconds: 5));
      });

      testWidgets('$label: quick keys use the Drive photo (or the '
          'placeholder) as a full-bleed background under legible text, and '
          'still sell', (tester) async {
        await till(tester, size);
        expect(tester.takeException(), isNull);

        final Finder teaTile = find.byKey(const Key('quick-key-tile-11111111'));
        final Finder breadTile = find.byKey(
          const Key('quick-key-tile-22222222'),
        );
        expect(photoUrlIn(tester, teaTile), contains('id=tea-photo'));
        final Image teaPhoto = tester.widget<Image>(
          find.descendant(
            of: teaTile,
            matching: find.byKey(const Key('product-image-network')),
          ),
        );
        expect(teaPhoto.fit, BoxFit.cover);
        expect(placeholderIn(breadTile), isTrue);
        expect(photoUrlIn(tester, breadTile), isNull);

        for (final String code in ['11111111', '22222222', '33333333']) {
          final Rect tile = tester.getRect(
            find.byKey(Key('quick-key-tile-$code')),
          );
          final Rect photo = tester.getRect(
            find.byKey(Key('quick-key-thumbnail-$code')),
          );
          final Rect scrim = tester.getRect(
            find.byKey(Key('quick-key-scrim-$code')),
          );
          final Rect tap = tester.getRect(find.byKey(Key('quick-key-$code')));
          // Photo, scrim and tap area all cover the whole key.
          expect(photo, tile);
          expect(scrim, tile);
          expect(tap, tile);
          expect(tile.height, QuickKeyGrid.tileHeight);
          expect(tile.right, lessThanOrEqualTo(size.width));

          // The name: bold white with a shadow, bottom-left, in the lower
          // half of the key.
          final Finder name = find.byKey(Key('quick-key-name-$code'));
          final Rect n = tester.getRect(name);
          expect(n.top, greaterThanOrEqualTo(tile.top + tile.height * 0.4));
          expect(n.bottom, lessThanOrEqualTo(tile.bottom));
          expect(n.left, moreOrLessEquals(tile.left + 8, epsilon: 0.5));
          expect(n.right, lessThanOrEqualTo(tile.right));
          final Text nameText = tester.widget<Text>(name);
          expect(nameText.textAlign, TextAlign.left);
          expect(nameText.style!.color, Colors.white);
          expect(nameText.style!.shadows, isNotEmpty);

          // The price: a floating pill in the top-right corner, dark text
          // on near-white.
          final Finder pill = find.byKey(Key('quick-key-price-$code'));
          final Rect pr = tester.getRect(pill);
          expect(pr.top, moreOrLessEquals(tile.top + 6, epsilon: 0.5));
          expect(pr.right, moreOrLessEquals(tile.right - 6, epsilon: 0.5));
          expect(pr.bottom, lessThan(n.top), reason: 'clear of the name');
          final Text price = tester.widget<Text>(
            find.descendant(of: pill, matching: find.byType(Text)),
          );
          expect(price.data, contains('2.50'));
          expect(price.style!.color, QuickKeyGrid.pricePillTextColor);
          expect(
            (tester.widget<Container>(pill).decoration! as BoxDecoration).color,
            QuickKeyGrid.pricePillColor,
          );

          // A 1px translucent inner edge over the whole key.
          final Finder edge = find.byKey(Key('quick-key-edge-$code'));
          expect(tester.getRect(edge), tile);
          final Border b =
              (tester.widget<DecoratedBox>(edge).decoration as BoxDecoration)
                      .border!
                  as Border;
          expect(b.top.width, 1);
          expect(b.top.color, QuickKeyGrid.innerEdgeColor);
          expect(b.top.color.a, lessThan(0.5), reason: 'translucent');
        }

        await tester.tap(find.byKey(const Key('quick-key-11111111')));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text(cartText(size, 'Green Tea')), findsOneWidget);
        await tester.tap(find.byKey(const Key('quick-key-22222222')));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text(cartText(size, 'Bread')), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
      });
    }

    /// The scrim's darkness (0–1) at [t] down the key (0 top, 1 bottom).
    double scrimAlphaAt(double t) {
      const LinearGradient g = QuickKeyGrid.scrim;
      final List<double> stops = g.stops!;
      for (int i = 1; i < stops.length; i++) {
        if (t <= stops[i]) {
          final double f = (t - stops[i - 1]) / (stops[i] - stops[i - 1]);
          return g.colors[i - 1].a +
              (g.colors[i].a - g.colors[i - 1].a) * f.clamp(0, 1);
        }
      }
      return g.colors.last.a;
    }

    double luminance(double r, double g, double b) {
      double lin(double c) => c <= 0.03928
          ? c / 12.92
          : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
      return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
    }

    testWidgets('white name and price keep WCAG AA contrast (4.5:1) over '
        'light, dark and colourful photos', (tester) async {
      await till(tester, const Size(360, 1400));
      // The long name wraps to two lines, so its top is the highest text.
      const String code = '33333333';
      final Rect tile = tester.getRect(
        find.byKey(const Key('quick-key-tile-$code')),
      );
      final Rect name = tester.getRect(
        find.byKey(const Key('quick-key-name-$code')),
      );
      expect(name.height, greaterThan(20), reason: 'two lines of name');
      final double top = (name.top - tile.top) / tile.height;
      final double a = scrimAlphaAt(top);

      const Map<String, List<double>> photos = {
        'white': [1, 1, 1],
        'yellow': [1, 0.92, 0.23],
        'sky blue': [0.53, 0.81, 0.98],
        'light grey': [0.85, 0.85, 0.85],
        'red': [0.9, 0.1, 0.1],
        'black': [0, 0, 0],
      };
      for (final MapEntry<String, List<double>> photo in photos.entries) {
        final List<double> c = [
          for (final double v in photo.value) v * (1 - a),
        ];
        final double ratio = 1.05 / (luminance(c[0], c[1], c[2]) + 0.05);
        expect(
          ratio,
          greaterThanOrEqualTo(4.5),
          reason:
              'white text over a ${photo.key} photo: '
              '${ratio.toStringAsFixed(1)}:1',
        );
      }
      // The price pill: dark text on the (almost opaque) white pill, over
      // the darkest and lightest photos.
      final Color pill = QuickKeyGrid.pricePillColor;
      final Color ink = QuickKeyGrid.pricePillTextColor;
      for (final double photo in [0.0, 1.0]) {
        double over(double c) => c * pill.a + photo * (1 - pill.a);
        final double bg = luminance(over(pill.r), over(pill.g), over(pill.b));
        final double fg = luminance(ink.r, ink.g, ink.b);
        final double ratio = (bg + 0.05) / (fg + 0.05);
        expect(
          ratio,
          greaterThanOrEqualTo(4.5),
          reason:
              'price pill over a ${photo == 0 ? 'black' : 'white'} '
              'photo: ${ratio.toStringAsFixed(1)}:1',
        );
      }
      // The top of the key stays light so the photo shows.
      expect(scrimAlphaAt(0.1), lessThan(0.25));
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('an out-of-stock quick key keeps its photo, greyed and '
        'faded, with a red "Out of stock" label instead of the price', (
      tester,
    ) async {
      final Map<String, dynamic> tea = item('Green Tea', '11111111')
        ..[QuickKeys.key] = true
        ..['stock'] = 0;
      ProductImages.set(
        tea,
        const DriveImageRef(id: 'tea-photo', name: '11111111.jpg'),
      );
      Products.products.add(tea);
      await pumpPage(
        tester,
        const HomeScreen(),
        size: const Size(600, 1400),
        settle: false,
      );
      final Finder tile = find.byKey(const Key('quick-key-tile-11111111'));
      expect(photoUrlIn(tester, tile), contains('id=tea-photo'));
      final Finder photo = find.byKey(
        const Key('quick-key-thumbnail-11111111'),
      );
      expect(
        tester
            .widget<Opacity>(
              find.ancestor(of: photo, matching: find.byType(Opacity)).first,
            )
            .opacity,
        0.55,
      );
      expect(
        find.ancestor(of: photo, matching: find.byType(ColorFiltered)),
        findsOneWidget,
      );
      final Finder label = find.byKey(const Key('quick-key-out-11111111'));
      expect(
        find.descendant(of: label, matching: find.text('Out of stock')),
        findsOneWidget,
      );
      final BoxDecoration pill =
          tester.widget<Container>(label).decoration! as BoxDecoration;
      final BuildContext ctx = tester.element(tile);
      expect(pill.color, ctx.pal.danger);
      expect(find.byKey(const Key('quick-key-price-11111111')), findsNothing);
      // Only the photo is greyed: the name stays crisp white over it.
      expect(
        find.ancestor(
          of: find.byKey(const Key('quick-key-name-11111111')),
          matching: find.byType(ColorFiltered),
        ),
        findsNothing,
      );
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('Profile → Image storage', () {
    test('quota: free space as a whole percentage', () {
      const int gb = 1024 * 1024 * 1024;
      const DriveQuota q = DriveQuota(limit: 15 * gb, usage: 4 * gb);
      expect(q.percentLabel, '73% free');
      expect(q.detailLabel, '11.0 GB free of 15.0 GB');
      expect(
        const DriveQuota(limit: 100, usage: 99.5 ~/ 1).percentLabel,
        '1% free',
      );
      expect(
        const DriveQuota(limit: 1000, usage: 999).percentLabel,
        '<1% free',
      );
      expect(const DriveQuota(limit: 10, usage: 20).percentLabel, '0% free');
      expect(const DriveQuota(usage: 5).percentLabel, 'Unlimited');
    });

    testWidgets('shows the Drive\'s free percentage', (tester) async {
      await pumpPage(tester, const ImageStorageCard());
      expect(
        tester
            .widget<Text>(find.byKey(const Key('image-storage-percent')))
            .data,
        '73% free',
      );
      expect(find.textContaining('11.0 GB free of 15.0 GB'), findsOneWidget);
      expect(find.textContaining('store@example.test'), findsOneWidget);
      final LinearProgressIndicator bar = tester.widget(
        find.byKey(const Key('image-storage-bar')),
      );
      expect(bar.value, closeTo(4 / 15, 0.001));
    });

    testWidgets('without Drive access yet: a button asks once', (tester) async {
      bool allowed = false;
      ProductImages.debugDrive = DriveImages(
        token: () async {
          if (!allowed) {
            throw const DriveImageException('ask', authExpired: true);
          }
          return 'good-token';
        },
        client: drive.client,
      );
      await pumpPage(tester, const ImageStorageCard());
      expect(find.byKey(const Key('image-storage-check')), findsOneWidget);
      allowed = true;
      await tester.tap(find.byKey(const Key('image-storage-check')));
      await tester.pumpAndSettle();
      expect(find.text('73% free'), findsOneWidget);
    });

    testWidgets('offline: a message and Retry', (tester) async {
      ProductImages.debugDrive = DriveImages(
        token: () async => 'good-token',
        client: MockClient((_) async => throw http.ClientException('offline')),
      );
      await pumpPage(tester, const ImageStorageCard());
      expect(find.text('Google Drive not reached'), findsOneWidget);
      expect(
        find.textContaining('Could not reach Google Drive'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('image-storage-retry')), findsOneWidget);
    });

    testWidgets('signed out or in the demo: says why', (tester) async {
      ProductImages.debugAvailable = false;
      await pumpPage(tester, const ImageStorageCard());
      expect(find.byKey(const Key('image-storage-bar')), findsNothing);
      expect(find.textContaining('Sign in'), findsOneWidget);
    });
  });

  group('Deleting a product deletes its photo from Drive for good', () {
    /// A product whose photo is already in the fake Drive.
    Future<Map<String, dynamic>> withPhoto(String name, String barcode) async {
      final DriveImageRef ref = await drive.images().upload(
        barcode: barcode,
        bytes: small,
      );
      drive.calls.clear();
      return item(name, barcode)..addAll({
        ProductImages.idKey: ref.id,
        ProductImages.nameKey: ref.name,
        ProductImages.versionKey: 1,
      });
    }

    test(
      'the file is deleted with files.delete, not moved to the Bin',
      () async {
        final Map<String, dynamic> tea = await withPhoto('Tea', '890100');
        final String id = tea['imageId'] as String;
        final ImageDeleteResult r = await ProductImages.deleteImageOf(
          tea,
          remaining: const [],
        );
        expect(r.kind, ImageDeleteKind.deleted);
        expect(r.name, '890100.jpg');
        expect(drive.calls, ['DELETE /drive/v3/files/$id']);
        expect(drive.deleted, [id]);
        expect(drive.names, isEmpty);
      },
    );

    test('a product without a photo makes no Drive request', () async {
      final ImageDeleteResult r = await ProductImages.deleteImageOf(
        item('Bread', '600'),
        remaining: const [],
      );
      expect(r.kind, ImageDeleteKind.none);
      expect(drive.calls, isEmpty);
    });

    test('already missing in Drive (404) counts as removed', () async {
      final Map<String, dynamic> tea = item('Tea', '1')
        ..[ProductImages.idKey] = 'gone-already'
        ..[ProductImages.nameKey] = '1.jpg';
      final ImageDeleteResult r = await ProductImages.deleteImageOf(
        tea,
        remaining: const [],
      );
      expect(r.kind, ImageDeleteKind.alreadyGone);
      expect(r.isFailure, isFalse);
      expect(r.removed, isTrue);
    });

    test('only the name stored: <barcode>.jpg is found in the folder and '
        'deleted; no folder means nothing to delete (none is made)', () async {
      final Map<String, dynamic> tea = await withPhoto('Tea', '890100');
      tea.remove(ProductImages.idKey);
      final ImageDeleteResult r = await ProductImages.deleteImageOf(
        tea,
        remaining: const [],
      );
      expect(r.kind, ImageDeleteKind.deleted);
      expect(drive.names, isEmpty);

      final FakeDrive empty = FakeDrive();
      ProductImages.debugDrive = empty.images();
      final ImageDeleteResult none = await ProductImages.deleteImageOf({
        'name': 'X',
        'barcode': '9',
        ProductImages.nameKey: '9.jpg',
      }, remaining: const []);
      expect(none.kind, ImageDeleteKind.alreadyGone);
      expect(empty.calls.where((c) => c.startsWith('POST')), isEmpty);
    });

    test('a file another product still uses is kept', () async {
      final Map<String, dynamic> tea = await withPhoto('Tea', '890100');
      final Map<String, dynamic> copy = Map<String, dynamic>.from(tea);
      final ImageDeleteResult r = await ProductImages.deleteImageOf(
        tea,
        remaining: [copy],
      );
      expect(r.kind, ImageDeleteKind.kept);
      expect(drive.calls, isEmpty);
    });

    test('offline: a failure with a message, never an exception', () async {
      ProductImages.debugDrive = DriveImages(
        token: () async => 'good-token',
        client: MockClient((_) async => throw http.ClientException('offline')),
      );
      final ImageDeleteResult r = await ProductImages.deleteImageOf(
        item('Tea', '1')..[ProductImages.idKey] = 'abc',
        remaining: const [],
      );
      expect(r.kind, ImageDeleteKind.failed);
      expect(r.name, '1.jpg');
      expect(r.error, contains('Could not reach Google Drive'));
    });

    test('signed out / Drive not allowed: a failure with the reason', () async {
      ProductImages.debugDrive = DriveImages(
        token: () async => throw const DriveImageException(
          'Sign in to your store to use '
          'Google Drive.',
        ),
        client: drive.client,
      );
      final ImageDeleteResult r = await ProductImages.deleteImageOf(
        item('Tea', '1')..[ProductImages.idKey] = 'abc',
        remaining: const [],
      );
      expect(r.kind, ImageDeleteKind.failed);
      expect(r.error, contains('Sign in'));
      expect(drive.calls, isEmpty);
    });

    test('refused by Drive (403): a failure; an expired token is renewed '
        'once and the delete retried', () async {
      final Map<String, dynamic> tea = await withPhoto('Tea', '890100');
      drive.failDelete = 403;
      final ImageDeleteResult refused = await ProductImages.deleteImageOf(
        tea,
        remaining: const [],
      );
      expect(refused.kind, ImageDeleteKind.failed);
      expect(refused.error, contains('Not allowed'));

      drive.failDelete = null;
      int asked = 0;
      AuthService.instance.debugDriveToken = ({required interactive}) async {
        asked++;
        return 'good-token';
      };
      ProductImages.debugDrive = DriveImages(
        token: () async => (await AuthService.instance.driveAccessToken())!,
        client: drive.client,
      );
      drive.expired = true;
      final ImageDeleteResult ok = await ProductImages.deleteImageOf(
        tea,
        remaining: const [],
      );
      expect(ok.kind, ImageDeleteKind.deleted);
      expect(asked, 2);
      expect(drive.names, isEmpty);
    });

    test('the warning names the photos left in Drive', () {
      expect(
        ProductImages.warningFor([
          ImageDeleteResult.none,
          const ImageDeleteResult.deleted('1.jpg'),
        ]),
        isNull,
      );
      expect(
        ProductImages.warningFor([
          const ImageDeleteResult.failed('2.jpg', 'Offline.'),
        ]),
        'Its photo 2.jpg is still in Google Drive: Offline.',
      );
      expect(
        ProductImages.warningFor([
          const ImageDeleteResult.failed('2.jpg', 'Offline.'),
          const ImageDeleteResult.failed('3.jpg', 'Offline.'),
        ]),
        '2 photos are still in Google Drive (2.jpg, 3.jpg): Offline.',
      );
    });

    Future<void> deleteInEdit(WidgetTester tester) async {
      await openEdit(tester);
      await tester.tap(find.byKey(const Key('edit-product-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
      await tester.pumpAndSettle();
    }

    testWidgets('Edit Product → Delete: product gone, photo deleted, and '
        'the owner is told', (tester) async {
      final Map<String, dynamic> tea = await tester.runAsync(
        () => withPhoto('Tea', '890100'),
      ) as Map<String, dynamic>;
      Products.products.addAll([tea, item('Bread', '600')]);
      await deleteInEdit(tester);
      expect(Products.products.map((p) => p['name']), ['Bread']);
      expect(drive.deleted, [tea['imageId']]);
      expect(
        find.byKey(const Key('product-photo-delete-deleted')),
        findsOneWidget,
      );
      expect(
        find.text('Deleted "Tea" and its photo 890100.jpg.'),
        findsOneWidget,
      );
    });

    testWidgets('Edit Product → Delete offline: the product is still '
        'deleted, with a warning that the photo stayed', (tester) async {
      ProductImages.debugDrive = DriveImages(
        token: () async => 'good-token',
        client: MockClient((_) async => throw http.ClientException('offline')),
      );
      Products.products.add(
        item('Tea', '890100')
          ..[ProductImages.idKey] = 'abc'
          ..[ProductImages.nameKey] = '890100.jpg',
      );
      await deleteInEdit(tester);
      expect(Products.products, isEmpty);
      expect(
        find.byKey(const Key('product-photo-delete-failed')),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          '"Tea" was deleted, but its photo 890100.jpg is '
          'still in Google Drive',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Edit Product → Delete without a photo: no Drive request, '
        'no extra message', (tester) async {
      Products.products.add(item('Bread', '600'));
      await deleteInEdit(tester);
      expect(Products.products, isEmpty);
      expect(drive.calls, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    test('Store data → delete products: photos deleted, a warning for any '
        'left in Drive, none asked about without a photo', () async {
      final Map<String, dynamic> tea = await withPhoto('Tea', '890100');
      final Map<String, dynamic> jam = item('Jam', '700')
        ..[ProductImages.idKey] = 'missing'
        ..[ProductImages.nameKey] = '700.jpg';
      final Map<String, dynamic> bread = item('Bread', '600');
      final Map<String, dynamic> rice = item('Rice', '800');
      Products.products.addAll([tea, jam, bread, rice]);

      final CleanupResult r = await DataCleanup.deleteCatalogue(
        DataCategory.products,
        [tea, jam, bread],
      );
      expect(r.removed, 3);
      expect(Products.products.map((p) => p['name']), ['Rice']);
      expect(r.photosDeleted, 2, reason: 'deleted + already missing');
      expect(r.photoWarning, isNull);
      expect(drive.calls, [
        'DELETE /drive/v3/files/${tea['imageId']}',
        'DELETE /drive/v3/files/missing',
      ]);

      drive.failDelete = 500;
      final Map<String, dynamic> cola = item('Cola', '900')
        ..[ProductImages.idKey] = 'cola-id'
        ..[ProductImages.nameKey] = '900.jpg';
      Products.products.add(cola);
      final CleanupResult failed = await DataCleanup.deleteCatalogue(
        DataCategory.products,
        [cola],
      );
      expect(failed.removed, 1);
      expect(Products.products.map((p) => p['name']), ['Rice']);
      expect(failed.photoWarning, contains('900.jpg is still in Google Drive'));
    });
  });
}
