// The demo store's built-in product photos.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shopkeeper/products/product_image_widgets.dart';
import 'package:shopkeeper/products/product_images.dart';
import 'package:shopkeeper/services/demo_data.dart';
import 'package:shopkeeper/theme/app_theme.dart';

void main() {
  Future<void> pump(WidgetTester tester, Map product) => tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Center(child: ProductThumbnail(product: product)),
    ),
  );

  testWidgets('every demo product has its own photo, built into the app', (
    tester,
  ) async {
    final Set<String> assets = {};
    for (final Map product in DemoStore.sampleProducts()) {
      final String? asset = ProductImages.sampleAsset(product);
      expect(asset, isNotNull, reason: '${product['name']}');
      assets.add(asset!);
      final bytes = await tester.runAsync(
        () => DefaultAssetBundle.of(tester.binding.rootElement!).load(asset),
      );
      expect(
        img.decodeJpg(bytes!.buffer.asUint8List())!.width,
        greaterThan(300),
      );
      // Not a Drive photo: nothing is fetched, uploaded or counted.
      expect(ProductImages.has(product), isFalse);
      expect(ProductImages.thumbnailUrl(product), isNull);

      await pump(tester, product);
      expect(find.byKey(const Key('product-image-sample')), findsOneWidget);
      expect(find.bySemanticsLabel('Product photo'), findsOneWidget);
    }
    expect(assets, hasLength(DemoStore.sampleProducts().length));
  });

  testWidgets('real products are unchanged', (tester) async {
    await pump(tester, {'name': 'Tea', 'barcode': '1'});
    expect(find.byKey(const Key('product-image-none')), findsOneWidget);
    expect(find.bySemanticsLabel('No product photo'), findsOneWidget);

    // A Drive photo wins over a built-in one.
    final Map both = {...DemoStore.sampleProducts().first, 'imageId': 'abc'};
    expect(ProductImages.thumbnailUrl(both), isNotNull);

    // Only the demo folder can be named.
    expect(
      ProductImages.sampleAsset({ProductImages.sampleKey: 'firestore.rules'}),
      isNull,
    );
  });
}
