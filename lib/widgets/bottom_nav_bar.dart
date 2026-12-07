import 'package:flutter/material.dart';
import 'package:shopkeeper/customer_display/customer_display_service.dart';
import 'package:shopkeeper/screens/cashbook_screen.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/screens/history_screen.dart';
import 'package:shopkeeper/screens/home_screen.dart';
import 'package:shopkeeper/screens/products_screen.dart';
import 'package:shopkeeper/screens/profile_screen.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till_dialogs.dart';
import 'package:shopkeeper/tills/till_service.dart';
import 'package:shopkeeper/widgets/stock_alerts_button.dart';
import 'package:shopkeeper/widgets/store_logo.dart';

class BottomNavBar extends StatefulWidget {
  const BottomNavBar({super.key});

  @override
  State<BottomNavBar> createState() => _BottomNavBarState();
}

class _BottomNavBarState extends State<BottomNavBar> {
  int _selectedIndex = 0;

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  @override
  void initState() {
    super.initState();
    // This tab is a till now: a reload keeps it here even when this
    // browser is also paired as a customer display in another tab.
    CustomerDisplay.instance.markTabAs(CustomerDisplay.tabRoleTill);
    // Another till changed products, sales or the cash book: refresh.
    AppData.instance.remoteChanges.addListener(_onRemoteChange);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkTill());
  }

  /// Every device works as one of the store's tills: make sure the store
  /// has one, and ask this device to pick its till when it hasn't yet.
  Future<void> _checkTill() async {
    await TillService.instance.ensureReady();
    if (!mounted || !TillService.instance.needsChoice) return;
    await showTillPicker(context, required: true);
  }

  @override
  void dispose() {
    AppData.instance.remoteChanges.removeListener(_onRemoteChange);
    super.dispose();
  }

  void _onRemoteChange() {
    if (mounted) setState(() {});
  }

  // Not const: rebuilding this screen after a remote change must rebuild
  // the visible tab too.
  // ignore_for_file: prefer_const_constructors
  Widget _buildCurrentScreen() {
    switch (_selectedIndex) {
      case 0:
        return HomeScreen();
      case 1:
        return HistoryScreen();
      case 2:
        return CashbookScreen();
      case 3:
        return ProductsScreen();
      case 4:
      default:
        return ProfileScreen();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            // The store logo (the owner's own, or their Google photo), else
            // a shop icon; follows profile edits.
            ValueListenableBuilder<StoreProfile>(
              valueListenable: StoreProfileState.notifier,
              builder: (context, _, _) =>
                  StoreLogo.current(size: 30, square: true),
            ),
            const SizedBox(width: 10),
            Flexible(
              // Updates as soon as the store name is edited.
              child: ValueListenableBuilder<StoreProfile>(
                valueListenable: StoreProfileState.notifier,
                builder: (context, profile, _) => Text(
                  profile.name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
              ),
            ),
          ],
        ),
        actions: [
          // Out-of-stock and low-stock products, from any tab.
          StockAlertsButton(onOpenProducts: () => _onItemTapped(3)),
          const SizedBox(width: 4),
        ],
      ),
      body: AppFlow.instance.isDemo
          ? Column(
              children: [
                const _DemoBanner(),
                Expanded(child: _buildCurrentScreen()),
              ],
            )
          : _buildCurrentScreen(),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: _onItemTapped,
        destinations: const <NavigationDestination>[
          NavigationDestination(
            icon: Icon(Icons.point_of_sale_outlined),
            selectedIcon: Icon(Icons.point_of_sale_rounded),
            label: 'Sell',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long_rounded),
            label: 'History',
          ),
          NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: Icon(Icons.account_balance_wallet_rounded),
            label: 'Cash',
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            selectedIcon: Icon(Icons.inventory_2_rounded),
            label: 'Products',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline_rounded),
            selectedIcon: Icon(Icons.person_rounded),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}

/// Shown on every tab in demo mode: nothing here is saved.
class _DemoBanner extends StatelessWidget {
  const _DemoBanner();

  Future<void> _leave(BuildContext context, {required bool setUpStore}) async {
    final NavigatorState nav = Navigator.of(context);
    final String route = setUpStore
        ? await AppFlow.instance.startNewStore()
        : await AppFlow.instance.exitDemo();
    nav.pushNamedAndRemoveUntil(route, (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Material(
      color: p.warning.withValues(alpha: 0.14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        child: Row(
          children: [
            Icon(Icons.science_outlined, size: 18, color: p.warning),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Demo mode · changes reset when you leave',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
            ),
            TextButton(
              onPressed: () => _leave(context, setUpStore: false),
              child: const Text('Exit demo'),
            ),
            if (AppFlow.instance.canLinkToCloud)
              TextButton(
                onPressed: () => _leave(context, setUpStore: true),
                child: const Text('Set up my store'),
              ),
          ],
        ),
      ),
    );
  }
}
