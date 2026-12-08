import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/products/product_image_widgets.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/cart_search_bar.dart';
import 'package:shopkeeper/widgets/header_status_pills.dart';
import 'package:shopkeeper/widgets/responsive_nav.dart';

/// The POS terminal layout: the wide split Sell screen and its pinned
/// checkout footer, the phone stack, header status pills, the search bar,
/// tinted card chips and the navigation rail.

Map<String, dynamic> product(String name, String barcode, double price) => {
  'type': 'product',
  'name': name,
  'barcode': barcode,
  'ogPrice': price / 2,
  'price': price,
  'discountType': 'amount',
  'discountValue': 0,
  'stock': 50,
  'isSelected': false,
};

Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// [child] in a plain Scaffold, or with [shell] in the app's navigation
/// frame (rail or bottom bar), as on the till.
Future<void> pump(
  WidgetTester tester,
  Widget child,
  Size size, {
  bool shell = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: shell
          ? ResponsiveNavScaffold(
              selectedIndex: 0,
              onSelect: (_) {},
              body: child,
            )
          : Scaffold(body: child),
    ),
  );
  await settle(tester);
}

Finder get search => find.byKey(const ValueKey('cart-search'));

Future<void> scan(WidgetTester tester, String code) async {
  await tester.enterText(search, code);
  await tester.pump();
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await settle(tester);
}

ButtonStyleButton charge(WidgetTester tester) =>
    tester.widget<ButtonStyleButton>(find.byKey(const Key('checkout-charge')));

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    StoreProfileState.notifier.value = const StoreProfile(
      receiptPrefix: 'TS',
      taxPercent: 10,
      taxIncluded: false,
      setupComplete: true,
    );
    Currencies.selectByCode('GBP');
    Products.products
      ..clear()
      ..addAll([
        product('Shoes', 'SH1', 50),
        product('Hat', 'HT1', 20),
        for (int i = 0; i < 14; i++) product('Sock $i', 'SK$i', 2),
      ]);
    Discounts.discounts.clear();
    History.historyNotifier.value = [];
    Cart.cart.clear();
    Cart.member = null;
    Cart.defaultDiscountApplied = false;
    Membership.policy.value = const MembershipPolicy(minSpend: 0);
  });

  group('Sell screen: wide split vs phone stack', () {
    for (final Size size in const [Size(1280, 900), Size(900, 900)]) {
      testWidgets('${size.width.toInt()} px: catalogue left, cart panel '
          'right with an empty-cart guide and a disabled Charge', (
        tester,
      ) async {
        await pump(tester, const HomeScreen(), size);
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('sell-split')), findsOneWidget);
        expect(find.byKey(const Key('sell-stacked')), findsNothing);

        final Rect catalogue = tester.getRect(
          find.byKey(const Key('sell-catalog-pane')),
        );
        final Rect panel = tester.getRect(
          find.byKey(const Key('sell-cart-panel')),
        );
        expect(catalogue.right, lessThanOrEqualTo(panel.left));
        final double share =
            catalogue.width / (catalogue.width + panel.width + 16);
        expect(share, inInclusiveRange(0.58, 0.67), reason: '~60–65%');

        // The search bar is on the catalogue side.
        expect(
          find.descendant(
            of: find.byKey(const Key('sell-catalog-pane')),
            matching: search,
          ),
          findsOneWidget,
        );
        // No quick keys in this store: the catalogue side says how to add
        // them instead of staying blank.
        expect(find.byKey(const Key('quick-keys-empty')), findsOneWidget);
        // The panel: an elevated card with the cart heading, the discount
        // picker, the guide and the footer pinned to its bottom.
        final Finder panelF = find.byKey(const Key('sell-cart-panel'));
        final BoxDecoration deco =
            tester.widget<Container>(panelF).decoration! as BoxDecoration;
        expect(deco.border, isNotNull);
        expect(deco.boxShadow, isNotEmpty);
        for (final String text in [
          'Active Cart (0)',
          'Select Discount',
          'Scan a barcode, search above, or tap a quick key',
        ]) {
          expect(
            find.descendant(of: panelF, matching: find.text(text)),
            findsOneWidget,
            reason: text,
          );
        }
        final Rect footer = tester.getRect(
          find.byKey(const Key('checkout-footer')),
        );
        expect(footer.bottom, moreOrLessEquals(panel.bottom - 1, epsilon: 1));
        expect(footer.left, moreOrLessEquals(panel.left + 1, epsilon: 1));
        expect(
          tester.widget<Text>(find.byKey(const Key('checkout-total'))).data,
          '£0.00',
        );
        expect(charge(tester).onPressed, isNull, reason: 'empty cart');
      });
    }

    testWidgets('wide: a scanned item fills the panel; Charge shows the '
        'total and completes the sale', (tester) async {
      await pump(
        tester,
        const HomeScreen(),
        const Size(1280, 900),
        shell: true,
      );
      await scan(tester, 'SH1');
      final Finder panel = find.byKey(const Key('sell-cart-panel'));
      // The scan's message floats over the catalogue, never over the cart
      // panel (so Charge can be pressed straight away).
      final Finder snack = find.byType(SnackBar);
      expect(snack, findsOneWidget);
      // The floating card itself (the SnackBar widget spans the screen).
      final Rect card = tester.getRect(
        find.descendant(of: snack, matching: find.byType(Material)).first,
      );
      expect(card.right, lessThanOrEqualTo(tester.getRect(panel).left));
      expect(card.width, greaterThan(200));
      expect(
        find.descendant(of: panel, matching: find.text('1x Shoes')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: panel, matching: find.text('Active Cart (1)')),
        findsOneWidget,
      );
      // Footer: subtotal and total (10% tax on top); the old in-card
      // button is replaced by Charge.
      expect(
        tester.widget<Text>(find.byKey(const Key('checkout-subtotal'))).data,
        '£50.00',
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('checkout-total'))).data,
        '£55.00',
      );
      expect(find.text('Charge £55.00'), findsOneWidget);
      expect(find.text('Print Receipt & Complete Sale'), findsNothing);
      expect(charge(tester).onPressed, isNotNull);

      await tester.tap(find.byKey(const Key('checkout-charge')));
      await settle(tester);
      await tester.tap(find.text('Done'));
      await settle(tester);
      expect(History.historyNotifier.value, hasLength(1));
      expect(
        (History.historyNotifier.value.single as Map)['grandTotal'],
        moreOrLessEquals(55, epsilon: 0.001),
      );
      expect(Cart.cart, isEmpty);
      expect(charge(tester).onPressed, isNull);
    });

    testWidgets('wide: a long cart scrolls inside the panel while the '
        'footer stays pinned', (tester) async {
      await pump(tester, const HomeScreen(), const Size(1280, 800));
      for (int i = 0; i < 14; i++) {
        await scan(tester, 'SK$i');
      }
      expect(tester.takeException(), isNull);
      final Rect panel = tester.getRect(
        find.byKey(const Key('sell-cart-panel')),
      );
      final Finder footer = find.byKey(const Key('checkout-footer'));
      expect(
        tester.getRect(footer).bottom,
        moreOrLessEquals(panel.bottom - 1, epsilon: 1),
      );
      // Scroll the panel: the footer doesn't move.
      final double before = tester.getRect(footer).top;
      await tester.drag(
        find.byKey(const Key('cart-panel-scroll')),
        const Offset(0, -600),
      );
      await settle(tester);
      expect(tester.getRect(footer).top, before);
      expect(find.text('Charge £30.80'), findsOneWidget);
    });

    for (final Size size in const [Size(360, 1400), Size(600, 1400)]) {
      testWidgets('${size.width.toInt()} px: one stacked column, no panel, '
          'no overflow', (tester) async {
        await pump(tester, const HomeScreen(), size);
        expect(find.byKey(const Key('sell-stacked')), findsOneWidget);
        expect(find.byKey(const Key('sell-split')), findsNothing);
        expect(find.byKey(const Key('checkout-footer')), findsNothing);
        expect(find.byKey(const Key('quick-keys-empty')), findsNothing);
        expect(
          find.text('Scan a barcode, search above, or tap a quick key'),
          findsOneWidget,
        );
        await scan(tester, 'SH1');
        expect(tester.takeException(), isNull);
        // Search, then the cart, then the summary, top to bottom.
        expect(
          tester.getRect(search).bottom,
          lessThan(tester.getRect(find.text('1x Shoes')).top),
        );
        final Finder pay = find.text('Print Receipt & Complete Sale');
        await tester.ensureVisible(pay);
        await settle(tester);
        expect(tester.getRect(pay).right, lessThanOrEqualTo(size.width));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('Search bar', () {
    testWidgets('hint, × clears the text and the suggestions, scanner icon', (
      tester,
    ) async {
      await pump(tester, const HomeScreen(), const Size(1280, 900));
      expect(find.text(CartSearchBar.hint), findsOneWidget);
      expect(find.byKey(const ValueKey('cart-search-clear')), findsNothing);
      // No camera on this device: the hardware scanner icon.
      expect(find.byKey(const ValueKey('cart-scanner-ready')), findsOneWidget);
      expect(find.byKey(const ValueKey('cart-camera-scan')), findsNothing);

      await tester.enterText(search, 'sho');
      await settle(tester);
      expect(find.byKey(const ValueKey('search-suggestions')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cart-search-clear')));
      await settle(tester);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        '',
      );
      expect(find.byKey(const ValueKey('search-suggestions')), findsNothing);
      expect(find.byKey(const ValueKey('cart-search-clear')), findsNothing);
      expect(find.text(CartSearchBar.hint), findsOneWidget);
    });

    testWidgets('the camera button replaces the scanner icon and still '
        'opens the camera scan', (tester) async {
      int opened = 0;
      await pump(
        tester,
        CartSearchBar(onScanPressed: () => opened++),
        const Size(600, 300),
      );
      expect(find.byKey(const ValueKey('cart-scanner-ready')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('cart-camera-scan')));
      expect(opened, 1);
      // Typing shows × beside the camera button.
      await tester.enterText(search, '123');
      await tester.pump();
      final Rect clear = tester.getRect(
        find.byKey(const ValueKey('cart-search-clear')),
      );
      final Rect camera = tester.getRect(
        find.byKey(const ValueKey('cart-camera-scan')),
      );
      expect(clear.right, lessThanOrEqualTo(camera.left));
    });
  });

  group('Membership card chips and Park sale', () {
    void cardsOn() => Membership.policy.value = const MembershipPolicy(
      membershipOn: true,
      minSpend: 0,
      bronzeOn: true,
      bronzePrice: 10,
      bronzeExtra: 5,
      goldOn: true,
      goldPrice: 25,
      goldExtra: 5,
    );

    testWidgets('card chips use the default neutral chip style', (
      tester,
    ) async {
      cardsOn();
      await pump(tester, const HomeScreen(), const Size(1280, 900));
      await scan(tester, 'SH1'); // Park sale needs something to park
      final List<ActionChip> chips = [
        for (final MemberTier t in [MemberTier.bronze, MemberTier.gold])
          tester.widget<ActionChip>(find.byKey(Key('buy-${t.name}-card'))),
      ];
      for (final ActionChip c in chips) {
        expect(c.backgroundColor, isNull);
        expect(c.side, isNull);
        expect(c.shape, isNull);
        expect((c.avatar! as Icon).color, isNull);
        expect((c.label as Text).style, isNull);
      }
      // Same look as the Park sale chip beside them.
      final ActionChip park = tester.widget<ActionChip>(
        find.byKey(const Key('park-sale')),
      );
      expect(park.backgroundColor, chips.first.backgroundColor);
      // Still adds the card to the sale.
      await tester.tap(find.byKey(const Key('buy-gold-card')));
      await settle(tester);
      expect(Membership.cardTierIn(Cart.cart), MemberTier.gold);
    });

    for (final Size size in const [Size(1280, 900), Size(360, 1400)]) {
      testWidgets('${size.width.toInt()} px: Park sale sits in the chip row '
          'right after the card chips, above the quick keys', (tester) async {
        cardsOn();
        await pump(tester, const HomeScreen(), size);
        await scan(tester, 'SH1'); // Park sale needs something to park
        expect(tester.takeException(), isNull);
        final Finder row = find.byKey(const Key('sell-action-chips'));
        expect(row, findsOneWidget);
        final Finder park = find.byKey(const Key('park-sale'));
        final Finder gold = find.byKey(const Key('buy-gold-card'));
        expect(find.descendant(of: row, matching: park), findsOneWidget);
        expect(find.descendant(of: row, matching: gold), findsOneWidget);
        final Rect p = tester.getRect(park);
        final Rect g = tester.getRect(gold);
        // Next to Gold, or wrapped onto the next line on a narrow screen.
        expect(
          (p.left > g.right && (p.center.dy - g.center.dy).abs() < 2) ||
              p.top >= g.bottom,
          isTrue,
        );
        expect(p.right, lessThanOrEqualTo(size.width));
        expect(
          p.bottom,
          lessThan(
            tester.getRect(find.byKey(const Key('cart-search'))).top + 400,
          ),
        );
        // Nothing left at the bottom of the catalogue: one Park sale only,
        // and it sits above the quick keys / cart.
        expect(park, findsOneWidget);
        final Finder below = find.byKey(const Key('quick-keys-empty'));
        if (below.evaluate().isNotEmpty) {
          expect(p.bottom, lessThan(tester.getRect(below).top));
        } else {
          expect(
            p.bottom,
            lessThan(tester.getRect(find.text('Active Cart (1)')).top),
          );
        }

        // Still parks the sale.
        await tester.tap(park);
        await settle(tester);
        await tester.tap(find.byKey(const Key('confirm-park')));
        await settle(tester);
        expect(Cart.cart, isEmpty);
        expect(
          find.descendant(
            of: row,
            matching: find.byKey(const Key('parked-carts')),
          ),
          findsOneWidget,
        );
      });
    }

    testWidgets('without card chips, Park sale still shows in the row', (
      tester,
    ) async {
      await pump(tester, const HomeScreen(), const Size(1280, 900));
      expect(find.byKey(const Key('buy-gold-card')), findsNothing);
      await scan(tester, 'SH1'); // Park sale needs something to park
      expect(
        find.descendant(
          of: find.byKey(const Key('sell-action-chips')),
          matching: find.byKey(const Key('park-sale')),
        ),
        findsOneWidget,
      );
    });
  });

  group('Header status pills', () {
    test('sync state from the facts', () {
      expect(
        SyncPillStatus.of(linked: false, error: null, lastSyncedAt: null),
        SyncPillStatus.local,
      );
      expect(
        SyncPillStatus.of(linked: true, error: null, lastSyncedAt: null),
        SyncPillStatus.syncing,
      );
      expect(
        SyncPillStatus.of(
          linked: true,
          error: null,
          lastSyncedAt: DateTime(2026),
        ),
        SyncPillStatus.synced,
      );
      expect(
        SyncPillStatus.of(
          linked: true,
          error: 'offline',
          lastSyncedAt: DateTime(2026),
        ),
        SyncPillStatus.pending,
      );
      expect(SyncPillStatus.synced.tone, PillTone.good);
      expect(SyncPillStatus.pending.tone, PillTone.warning);
    });

    testWidgets('a pill shows its label, or only its icon when compact', (
      tester,
    ) async {
      await pump(
        tester,
        const Column(
          children: [
            StatusPill(
              key: Key('a'),
              icon: Icons.cloud_done_rounded,
              label: 'Synced',
              tone: PillTone.good,
            ),
            StatusPill(
              key: Key('b'),
              icon: Icons.cloud_done_rounded,
              label: 'Synced',
              showLabel: false,
            ),
          ],
        ),
        const Size(400, 300),
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('a')),
          matching: find.text('Synced'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('b')),
          matching: find.text('Synced'),
        ),
        findsNothing,
      );
      expect(
        tester
            .widget<Tooltip>(
              find.descendant(
                of: find.byKey(const Key('b')),
                matching: find.byType(Tooltip),
              ),
            )
            .message,
        'Synced',
      );
      expect(find.byTooltip('Synced'), findsNWidgets(2));
    });

    for (final (double width, bool labelled) in const [
      (1280.0, true),
      (390.0, false),
    ]) {
      testWidgets('${width.toInt()} px: the till name and the sync state', (
        tester,
      ) async {
        await LocalStore.instance.setDeviceName('Till 2');
        await pump(
          tester,
          const Align(
            alignment: Alignment.topRight,
            child: HeaderStatusPills(),
          ),
          Size(width, 200),
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('header-till-pill')),
            matching: find.text('Till 2'),
          ),
          findsOneWidget,
        );
        // Not linked to a store database in tests.
        final Finder sync = find.byKey(const Key('header-sync-pill'));
        expect(sync, findsOneWidget);
        expect(
          find.descendant(of: sync, matching: find.text('Not synced')),
          labelled ? findsOneWidget : findsNothing,
        );
        expect(
          find.descendant(
            of: sync,
            matching: find.byIcon(Icons.cloud_off_rounded),
          ),
          findsOneWidget,
        );
        expect(find.byTooltip('Saved on this device only'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('Navigation', () {
    for (final (Size size, bool rail) in const [
      (Size(1280, 800), true),
      (Size(840, 800), true),
      (Size(839, 800), false),
      (Size(390, 800), false),
    ]) {
      testWidgets(
        '${size.width.toInt()} px: ${rail ? 'side rail' : 'bottom bar'}',
        (tester) async {
          int selected = 0;
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light(),
              home: StatefulBuilder(
                builder: (context, setState) => ResponsiveNavScaffold(
                  selectedIndex: selected,
                  onSelect: (i) => setState(() => selected = i),
                  appBar: AppBar(title: const Text('Shop')),
                  body: Text('tab $selected', key: const Key('body')),
                ),
              ),
            ),
          );
          expect(
            find.byKey(const Key('main-nav-rail')),
            rail ? findsOneWidget : findsNothing,
          );
          expect(
            find.byKey(const Key('main-nav-bar')),
            rail ? findsNothing : findsOneWidget,
          );
          for (final MainTab t in mainTabs) {
            expect(find.text(t.label), findsOneWidget, reason: t.label);
          }
          if (rail) {
            // The rail is on the left; the work area fills the rest at full
            // height under the app bar.
            final Rect r = tester.getRect(
              find.byKey(const Key('main-nav-rail')),
            );
            expect(r.left, 0);
            expect(r.bottom, size.height);
          }
          await tester.tap(find.text('Products'));
          await tester.pumpAndSettle();
          expect(selected, 3);
          expect(find.text('tab 3'), findsOneWidget);
        },
      );
    }
  });

  group('Sell catalogue: category strip and product grid', () {
    const Size tall = Size(1280, 2000);
    setUp(() {
      ProductCategories.load(null);
      for (final dynamic p in Products.products) {
        ProductCategories.set(p as Map, [
          p['barcode'] == 'HT1' ? 'Accessories' : 'Footwear',
        ]);
      }
    });

    Finder pill(String label) => find.byKey(Key('sell-category-$label'));
    Finder card(String code) => find.byKey(Key('catalog-card-$code'));
    String countOf(WidgetTester tester, String label) => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(Key('sell-category-count-$label')),
            matching: find.byType(Text),
          ),
        )
        .data!;
    Color pillColor(WidgetTester tester, String label) =>
        tester.widget<Material>(pill(label)).color!;

    testWidgets('wide: the strip sits between the quick keys and the grid: '
        'All first and active, then each category with its count', (
      tester,
    ) async {
      await pump(tester, const HomeScreen(), tall);
      expect(tester.takeException(), isNull);
      final Finder strip = find.byKey(const Key('sell-category-strip'));
      expect(
        find.descendant(
          of: find.byKey(const Key('sell-catalog-pane')),
          matching: strip,
        ),
        findsOneWidget,
      );
      final Rect s = tester.getRect(strip);
      expect(
        tester.getRect(find.byKey(const Key('quick-keys-empty'))).bottom,
        lessThan(s.top),
      );
      expect(
        tester.getRect(find.byKey(const Key('catalog-grid'))).top,
        greaterThan(s.bottom),
      );

      // All, then the categories A–Z, left to right.
      final List<double> lefts = [
        for (final String l in ['All', 'Accessories', 'Footwear'])
          tester.getRect(pill(l)).left,
      ];
      expect(lefts, orderedEquals([...lefts]..sort()));
      expect(countOf(tester, 'All'), '16');
      expect(countOf(tester, 'Accessories'), '1');
      expect(countOf(tester, 'Footwear'), '15');

      // All is filled; the others aren't.
      final AppPalette p = AppPalette.light;
      expect(pillColor(tester, 'All'), p.primary);
      expect(pillColor(tester, 'Footwear'), isNot(p.primary));
      expect(tester.getSemantics(pill('All')), isSemantics(isSelected: true));
    });

    testWidgets('tapping a category filters the grid; All shows every '
        'product again', (tester) async {
      await pump(tester, const HomeScreen(), tall);
      expect(card('SH1'), findsOneWidget);
      expect(card('HT1'), findsOneWidget);
      expect(card('SK13'), findsOneWidget);

      await tester.tap(pill('Accessories'));
      await settle(tester);
      expect(card('HT1'), findsOneWidget);
      expect(card('SH1'), findsNothing);
      expect(card('SK0'), findsNothing);
      expect(pillColor(tester, 'Accessories'), AppPalette.light.primary);
      expect(pillColor(tester, 'All'), isNot(AppPalette.light.primary));

      await tester.tap(pill('Footwear'));
      await settle(tester);
      expect(card('HT1'), findsNothing);
      expect(card('SH1'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('catalog-grid')),
          matching: find.byType(InkWell),
        ),
        findsNWidgets(15 + 15), // each card and its + button
      );

      await tester.tap(pill('All'));
      await settle(tester);
      expect(card('HT1'), findsOneWidget);
      expect(card('SH1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a grid card: photo on top, category, name, price and a '
        '+ that becomes −/qty/+; it drives the cart', (tester) async {
      await pump(tester, const HomeScreen(), tall);
      final Rect c = tester.getRect(card('SH1'));
      final Finder photo = find.descendant(
        of: card('SH1'),
        matching: find.byType(ProductThumbnail),
      );
      expect(photo, findsOneWidget);
      expect(tester.getRect(photo).top, moreOrLessEquals(c.top, epsilon: 2));
      String text(String key) =>
          tester.widget<Text>(find.byKey(Key('$key-SH1'))).data!;
      expect(text('catalog-category'), 'Footwear');
      expect(text('catalog-name'), 'Shoes');
      expect(text('catalog-price'), '£50.00');
      final double nameTop = tester
          .getRect(find.byKey(const Key('catalog-name-SH1')))
          .top;
      expect(tester.getRect(photo).bottom, lessThanOrEqualTo(nameTop));
      expect(find.byKey(const Key('catalog-stepper-SH1')), findsNothing);

      // + adds one (the scan's rules), and the stepper appears.
      await tester.tap(find.byKey(const Key('catalog-add-SH1')));
      await settle(tester);
      expect(text('catalog-qty'), '1');
      expect(find.byKey(const Key('catalog-add-SH1')), findsNothing);
      expect(find.text('1x Shoes'), findsOneWidget);

      await tester.tap(find.byKey(const Key('catalog-plus-SH1')));
      await settle(tester);
      expect(text('catalog-qty'), '2');
      expect(find.text('2x Shoes'), findsOneWidget);
      // Tapping the card itself adds too.
      await tester.tap(find.byKey(const Key('catalog-name-SH1')));
      await settle(tester);
      expect(text('catalog-qty'), '3');
      expect(
        tester.widget<Text>(find.byKey(const Key('checkout-total'))).data,
        '£165.00',
      );

      // − takes one off; at 0 the line leaves the cart.
      for (int i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const Key('catalog-minus-SH1')));
        await settle(tester);
      }
      expect(text('catalog-qty'), '1');
      expect(find.text('1x Shoes'), findsOneWidget);
      await tester.tap(find.byKey(const Key('catalog-minus-SH1')));
      await settle(tester);
      expect(Cart.cart, isEmpty);
      expect(find.byKey(const Key('catalog-add-SH1')), findsOneWidget);
      expect(find.text('Active Cart (0)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a sold-out product is greyed with a badge and can\'t be '
        'added', (tester) async {
      (Products.products[1] as Map)['stock'] = 0; // Hat
      await pump(tester, const HomeScreen(), tall);
      expect(find.byKey(const Key('catalog-out-HT1')), findsOneWidget);
      expect(find.byKey(const Key('catalog-out-SH1')), findsNothing);
      final IconButton add = tester.widget<IconButton>(
        find.byKey(const Key('catalog-add-HT1')),
      );
      expect(add.onPressed, isNull);
      await tester.tap(card('HT1'), warnIfMissed: false);
      await settle(tester);
      expect(Cart.cart, isEmpty);
    });

    testWidgets('the grid fits the catalogue side at tablet width without '
        'overflow', (tester) async {
      await pump(tester, const HomeScreen(), const Size(900, 2400));
      expect(tester.takeException(), isNull);
      final Rect pane = tester.getRect(
        find.byKey(const Key('sell-catalog-pane')),
      );
      final Rect c = tester.getRect(card('SH1'));
      expect(c.width, lessThanOrEqualTo(190));
      expect(c.right, lessThanOrEqualTo(pane.right));
      await tester.tap(find.byKey(const Key('catalog-add-SH1')));
      await settle(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phones keep the stacked till: no strip or grid', (
      tester,
    ) async {
      await pump(tester, const HomeScreen(), const Size(600, 1400));
      expect(find.byKey(const Key('sell-category-strip')), findsNothing);
      expect(find.byKey(const Key('catalog-grid')), findsNothing);
    });
  });

  group('Cart panel: receipt rows and order summary', () {
    testWidgets('lines read "qty x Item" with the line total and a remove '
        'button; the footer shows Subtotal, Tax and a prominent Total '
        'Payable above Charge', (tester) async {
      await pump(tester, const HomeScreen(), const Size(1280, 900));
      await scan(tester, 'SH1');
      await scan(tester, 'SH1');
      await scan(tester, 'HT1');
      final Finder panel = find.byKey(const Key('sell-cart-panel'));
      String text(String key) =>
          tester.widget<Text>(find.byKey(ValueKey(key))).data!;

      expect(text('receipt-line-name-SH1'), '2x Shoes');
      expect(text('receipt-line-total-SH1'), '£100.00');
      expect(text('receipt-line-name-HT1'), '1x Hat');
      expect(text('receipt-line-total-HT1'), '£20.00');
      // Name left, total right, on one row.
      final Rect name = tester.getRect(
        find.byKey(const ValueKey('receipt-line-name-SH1')),
      );
      final Rect total = tester.getRect(
        find.byKey(const ValueKey('receipt-line-total-SH1')),
      );
      expect(name.right, lessThan(total.left));
      expect((name.center.dy - total.center.dy).abs(), lessThan(12));
      expect(
        find.descendant(
          of: panel,
          matching: find.byKey(const ValueKey('receipt-line-SH1')),
        ),
        findsOneWidget,
      );
      // The cart keeps its header and discount picker.
      expect(find.text('Active Cart (2)'), findsOneWidget);
      expect(find.text('Select Discount'), findsOneWidget);

      // Order summary, pinned with Charge.
      expect(text('checkout-subtotal'), '£120.00');
      expect(text('checkout-tax'), '£12.00');
      expect(find.byKey(const Key('checkout-discounts')), findsNothing);
      expect(text('checkout-total-label'), 'Total Payable');
      expect(text('checkout-total'), '£132.00');
      final Text big = tester.widget<Text>(
        find.byKey(const Key('checkout-total')),
      );
      final Text small = tester.widget<Text>(
        find.byKey(const Key('checkout-subtotal')),
      );
      expect(big.style!.fontSize!, greaterThan(small.style!.fontSize! + 6));
      final Rect charge = tester.getRect(
        find.byKey(const Key('checkout-charge')),
      );
      expect(
        tester.getRect(find.byKey(const Key('checkout-total'))).bottom,
        lessThan(charge.top),
      );
      expect(
        tester.getRect(find.byKey(const Key('checkout-subtotal'))).bottom,
        lessThan(tester.getRect(find.byKey(const Key('checkout-tax'))).top),
      );
      // The amounts live only in the footer now (no second summary box).
      expect(find.text('GRAND TOTAL'), findsNothing);
      expect(find.text('Order Summary'), findsNothing);

      // Remove: the usual confirmation, then the line goes.
      await tester.tap(find.byKey(const ValueKey('receipt-line-remove-HT1')));
      await settle(tester);
      expect(find.text('Remove From Cart'), findsOneWidget);
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(find.byKey(const ValueKey('receipt-line-HT1')), findsNothing);
      expect(text('checkout-subtotal'), '£100.00');
      expect(text('checkout-total'), '£110.00');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a discounted line shows its saving; the footer adds a '
        'Discounts row', (tester) async {
      (Products.products.first as Map)['discountValue'] = 5; // Shoes
      await pump(tester, const HomeScreen(), const Size(1280, 900));
      await scan(tester, 'SH1');
      final Finder line = find.byKey(const ValueKey('receipt-line-SH1'));
      expect(
        find.descendant(of: line, matching: find.textContaining('OFF')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: line,
          matching: find.byKey(const ValueKey('struck-price')),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('checkout-discounts'))).data,
        '-£5.00',
      );
    });

    testWidgets('tapping a receipt row opens the usual edit dialog', (
      tester,
    ) async {
      await pump(tester, const HomeScreen(), const Size(1280, 900));
      await scan(tester, 'SH1');
      await tester.tap(find.byKey(const ValueKey('receipt-line-name-SH1')));
      await settle(tester);
      expect(find.byType(Dialog), findsOneWidget);
    });
  });
}
