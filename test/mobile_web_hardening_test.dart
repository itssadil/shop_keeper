// Mobile Safari: the Sell screen crashed the tab on a pull-down. These pin
// the fixes: the page never bounces, the phone Sell list doesn't either on
// the web, photos decode at most at 2x, and a sold-out photo costs one
// layer.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopkeeper/products/catalog_widgets.dart';
import 'package:shopkeeper/products/product_discount.dart';
import 'package:shopkeeper/products/product_image_widgets.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/theme/app_theme.dart';

void main() {
  group('web/index.html', () {
    final String html = File('web/index.html').readAsStringSync();

    test('the page never scrolls, bounces or pulls to refresh', () {
      expect(html, contains('overscroll-behavior: none'));
      expect(html, contains('overflow: hidden'));
      expect(html, contains('position: fixed'));
      expect(html, contains('touch-action: manipulation'));
    });

    test('a real description and a background matching the app', () {
      expect(html, isNot(contains('A new Flutter project')));
      expect(html, contains('background: #F5F6FA'));
      expect(AppPalette.light.background, const Color(0xFFF5F6FA));
    });

    test('Flutter sets the viewport itself (no meta to conflict)', () {
      expect(html, isNot(contains('name="viewport"')));
    });
  });

  test('the phone Sell list stops at the ends on the web, not in apps', () {
    expect(sellScrollPhysics(web: true), isA<ClampingScrollPhysics>());
    expect(sellScrollPhysics(web: false), isNull);
  });

  test('sold-out photos: greyscale and faded in one filter', () {
    final ColorFilter f = CatalogCard.soldOutFilter(0.45);
    expect(
      f,
      const ColorFilter.matrix(<double>[
        0.2126, 0.7152, 0.0722, 0, 0, //
        0.2126, 0.7152, 0.0722, 0, 0, //
        0.2126, 0.7152, 0.0722, 0, 0, //
        0, 0, 0, 0.45, 0, //
      ]),
    );
  });

  testWidgets('a sold-out card has one filter layer and no Opacity', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: CatalogCard.maxWidth,
              height: CatalogCard.height,
              child: CatalogCard(
                product: const {
                  'name': 'Crisps',
                  'barcode': 'C1',
                  'price': 1.0,
                  'stock': 0,
                  'trackStock': true,
                },
                keyPrefix: 'catalog',
                deal: ProductDiscount.of(const {'price': 1.0}),
                trailing: const SizedBox(width: 32, height: 32),
              ),
            ),
          ),
        ),
      ),
    );
    final Finder card = find.byKey(const Key('catalog-card-C1'));
    expect(
      find.descendant(of: card, matching: find.byType(ColorFiltered)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.byType(Opacity)),
      findsNothing,
    );
  });

  for (final (double dpr, int want) in const [
    (1.0, 200),
    (2.0, 400),
    (3.0, 400),
  ]) {
    testWidgets('photos at ${dpr}x decode at $want px', (tester) async {
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(
            body: SizedBox(
              width: 200,
              height: 200,
              child: ProductThumbnail.background(
                product: {'barcode': 'P1', 'imageId': 'abc'},
              ),
            ),
          ),
        ),
      );
      final Image img = tester.widget<Image>(
        find.byKey(const Key('product-image-network')),
      );
      final ResizeImage provider = img.image as ResizeImage;
      expect(provider.width, want);
      expect((provider.imageProvider as NetworkImage).url, contains('w$want'));
    });
  }
}
