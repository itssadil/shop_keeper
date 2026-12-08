import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// One of the app's main tabs.
class MainTab {
  const MainTab(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// The main tabs, in order.
const List<MainTab> mainTabs = [
  MainTab('Sell', Icons.point_of_sale_outlined, Icons.point_of_sale_rounded),
  MainTab('History', Icons.receipt_long_outlined, Icons.receipt_long_rounded),
  MainTab(
    'Cash',
    Icons.account_balance_wallet_outlined,
    Icons.account_balance_wallet_rounded,
  ),
  MainTab('Products', Icons.inventory_2_outlined, Icons.inventory_2_rounded),
  MainTab('Profile', Icons.person_outline_rounded, Icons.person_rounded),
];

/// Width from which the app works as a wide POS terminal: a side
/// navigation rail and the split Sell screen.
const double wideLayoutFrom = 840;

/// The share of the wide Sell screen taken by the cart panel (the
/// catalogue gets the rest).
const double cartPanelShare = 0.38;

/// The navigation rail's width (plus its divider).
const double railWidth = 85;

/// The app's frame: the main tabs as a left [NavigationRail] on wide
/// screens (more height for the work), as a bottom [NavigationBar] on
/// phones and narrow windows.
class ResponsiveNavScaffold extends StatelessWidget {
  const ResponsiveNavScaffold({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
    required this.body,
    this.appBar,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final Widget body;
  final PreferredSizeWidget? appBar;

  @override
  Widget build(BuildContext context) {
    final bool wide = MediaQuery.sizeOf(context).width >= wideLayoutFrom;
    if (!wide) {
      return Scaffold(
        appBar: appBar,
        body: body,
        bottomNavigationBar: NavigationBar(
          key: const Key('main-nav-bar'),
          selectedIndex: selectedIndex,
          onDestinationSelected: onSelect,
          destinations: [
            for (final MainTab t in mainTabs)
              NavigationDestination(
                icon: Icon(t.icon),
                selectedIcon: Icon(t.selectedIcon),
                label: t.label,
              ),
          ],
        ),
      );
    }
    final p = context.pal;
    final ThemeData theme = Theme.of(context);
    final double width = MediaQuery.sizeOf(context).width;
    // Messages float over the left (catalogue) side, never over the Sell
    // screen's cart panel and its Charge button.
    final double rightInset = (width - railWidth) * cartPanelShare + 24;
    return Theme(
      data: theme.copyWith(
        snackBarTheme: theme.snackBarTheme.copyWith(
          insetPadding: EdgeInsets.fromLTRB(railWidth + 16, 10, rightInset, 16),
        ),
      ),
      child: _wideScaffold(p),
    );
  }

  Widget _wideScaffold(AppPalette p) {
    return Scaffold(
      appBar: appBar,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NavigationRail(
            key: const Key('main-nav-rail'),
            selectedIndex: selectedIndex,
            onDestinationSelected: onSelect,
            labelType: NavigationRailLabelType.all,
            backgroundColor: p.surface,
            indicatorColor: p.primarySoft,
            minWidth: railWidth - 1,
            groupAlignment: -0.85,
            selectedIconTheme: IconThemeData(color: p.primary),
            unselectedIconTheme: IconThemeData(color: p.textMuted),
            selectedLabelTextStyle: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: p.primary,
            ),
            unselectedLabelTextStyle: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: p.textMuted,
            ),
            destinations: [
              for (final MainTab t in mainTabs)
                NavigationRailDestination(
                  icon: Icon(t.icon),
                  selectedIcon: Icon(t.selectedIcon),
                  label: Text(t.label),
                  padding: const EdgeInsets.symmetric(vertical: 4),
                ),
            ],
          ),
          VerticalDivider(width: 1, thickness: 1, color: p.border),
          Expanded(child: body),
        ],
      ),
    );
  }
}
