import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/members/membership.dart';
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
        find.descendant(of: panel, matching: find.text('Shoes (x1)')),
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
          lessThan(tester.getRect(find.text('Shoes (x1)')).top),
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

  group('Membership card chips', () {
    testWidgets('Bronze and Gold chips are tinted in their tier colour', (
      tester,
    ) async {
      Membership.policy.value = const MembershipPolicy(
        membershipOn: true,
        minSpend: 0,
        bronzeOn: true,
        bronzePrice: 10,
        bronzeExtra: 5,
        goldOn: true,
        goldPrice: 25,
        goldExtra: 5,
      );
      await pump(tester, const HomeScreen(), const Size(1280, 900));
      final Map<MemberTier, ActionChip> chips = {
        for (final MemberTier t in [MemberTier.bronze, MemberTier.gold])
          t: tester.widget<ActionChip>(find.byKey(Key('buy-${t.name}-card'))),
      };
      for (final MapEntry<MemberTier, ActionChip> c in chips.entries) {
        final Color tint = tierTintOf(c.key);
        expect(c.value.backgroundColor, tint.withValues(alpha: 0.14));
        expect(c.value.side!.color, tint.withValues(alpha: 0.55));
        expect((c.value.avatar! as Icon).color, tint);
        expect(c.value.backgroundColor, isNot(Colors.grey));
      }
      expect(
        chips[MemberTier.bronze]!.backgroundColor,
        isNot(chips[MemberTier.gold]!.backgroundColor),
      );
      expect(tierTintOf(MemberTier.blue).b, greaterThan(0.8), reason: 'cool');
      // Still adds the card to the sale.
      await tester.tap(find.byKey(const Key('buy-gold-card')));
      await settle(tester);
      expect(Membership.cardTierIn(Cart.cart), MemberTier.gold);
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
}
