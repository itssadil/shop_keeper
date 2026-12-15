import 'package:flutter/material.dart';
import 'package:shopkeeper/customer_display/customer_display_card.dart';
import 'package:shopkeeper/backup/backup_card.dart';
import 'package:shopkeeper/backup/local_backup.dart';
import 'package:shopkeeper/data_manager/storage_usage_card.dart';
import 'package:shopkeeper/members/members_screen.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/payments/payment_methods_bar.dart';
import 'package:shopkeeper/products/image_storage_card.dart';
import 'package:shopkeeper/printing/printer_settings.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/error_reporter.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/widgets/account_sync_card.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/tills_card.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/scanner_settings.dart';
import 'package:shopkeeper/widgets/privacy_policy_link.dart';
import 'package:shopkeeper/widgets/store_logo.dart';
import 'package:shopkeeper/widgets/todays_sales_value_text.dart';
import 'package:shopkeeper/widgets/total_sales_filter_card.dart';

part 'profile/profile_appearance.dart';
part 'profile/profile_header.dart';
part 'profile/profile_storage.dart';
part 'profile/profile_store_settings.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  // Friendly names for the currency tiles (Currencies has codes and symbols).
  static const Map<String, String> _currencyNames = {
    'BDT': 'Taka',
    'USD': 'US Dollar',
    'GBP': 'Pound',
    'EUR': 'Euro',
  };

  // Same threshold the Products screen uses for its low-stock count.
  static const int _lowStockLimit = 5;

  Color get _primary => context.pal.primary;

  @override
  void initState() {
    super.initState();
    // Rebuild when the store details are edited.
    StoreProfileState.notifier.addListener(_onProfileChanged);
  }

  @override
  void dispose() {
    StoreProfileState.notifier.removeListener(_onProfileChanged);
    super.dispose();
  }

  void _onProfileChanged() => _rebuild();

  /// Redraws the screen (also used by the part files' extensions, which
  /// can't call setState themselves).
  void _rebuild() {
    if (mounted) setState(() {});
  }

  // ---------------------------------------------------------------------------
  // Logic (unchanged behaviour)
  // ---------------------------------------------------------------------------

  void _selectCurrency(int selectedIndex) {
    setState(() {
      for (int i = 0; i < Currencies.currencies.length; i++) {
        Currencies.currencies[i]['isSelected'] = i == selectedIndex;
      }
    });

    final Map<dynamic, dynamic> chosen = Currencies.currencies[selectedIndex];
    final String code = chosen['code']?.toString() ?? '';
    final String symbol = chosen['symbol']?.toString() ?? '';

    // Remember the choice (locally and in the cloud store profile).
    AppData.instance.saveStoreProfile(
      StoreProfileState.current.copyWith(currencyCode: code),
    );

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Currency switched to $code ($symbol)'),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  String _formatTaxRate(double rate) {
    final double percent = rate * 100;
    return percent == percent.roundToDouble()
        ? '${percent.round()}%'
        : '${percent.toStringAsFixed(1)}%';
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  int _receiptsToday(List sales) {
    final DateTime now = DateTime.now();
    int count = 0;
    for (final sale in sales) {
      if (sale is! Map) continue;
      final dynamic completedAt = sale['completedAt'];
      if (completedAt is DateTime && _isSameDay(completedAt, now)) count++;
    }
    return count;
  }

  int get _lowStockCount => Products.products
      .where((p) => p is Map && ((p['stock'] as num?) ?? 0) <= _lowStockLimit)
      .length;

  // ---------------------------------------------------------------------------
  // Small building blocks
  // ---------------------------------------------------------------------------

  Widget _sectionTitle(String title, {String? subtitle}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 4,
              height: 16,
              decoration: BoxDecoration(
                color: _primary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: context.pal.textPrimary,
              ),
            ),
          ],
        ),
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 12),
            child: Text(
              subtitle,
              style: TextStyle(fontSize: 12, color: context.pal.textMuted),
            ),
          ),
      ],
    );
  }

  Widget _surfaceCard({
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(14),
  }) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: context.pal.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.pal.border),
        boxShadow: [
          BoxShadow(
            color: context.pal.shadow,
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      // Tiles inside need a Material above the coloured decoration.
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }

  Widget _decorCircle(double size) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: 0.08),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Screen
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        _FadeSlideIn(index: 0, child: _buildHeader()),
        const SizedBox(height: 22),
        _FadeSlideIn(
          index: 1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle(
                'Account',
                subtitle: 'Sign in to keep your shop in sync across tills.',
              ),
              const SizedBox(height: 10),
              const AccountSyncCard(),
            ],
          ),
        ),
        const SizedBox(height: 22),
        _FadeSlideIn(index: 1, child: _buildStorageSection()),
        if (LocalBackup.supported) ...[
          const SizedBox(height: 22),
          _FadeSlideIn(
            index: 1,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionTitle(
                  'Backup & restore',
                  subtitle:
                      'Keep your own copy of the store on this device '
                      'or a USB stick.',
                ),
                const SizedBox(height: 10),
                const BackupCard(),
              ],
            ),
          ),
        ],
        const SizedBox(height: 22),
        _FadeSlideIn(
          index: 1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle('Store details'),
              const SizedBox(height: 10),
              _buildStoreDetails(),
            ],
          ),
        ),
        const SizedBox(height: 22),
        _FadeSlideIn(
          index: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle('Store settings'),
              const SizedBox(height: 10),
              _buildStoreSettings(),
              const SizedBox(height: 10),
              _buildPrinterTile(),
              const SizedBox(height: 10),
              _buildScannerTile(),
              const SizedBox(height: 10),
              const TillsCard(),
              const SizedBox(height: 10),
              const CustomerDisplayCard(),
              const SizedBox(height: 10),
              _buildMembershipCard(),
              const SizedBox(height: 10),
              _buildErrorLogTile(),
            ],
          ),
        ),
        const SizedBox(height: 22),
        _FadeSlideIn(
          index: 3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle('Sales overview'),
              const SizedBox(height: 10),
              const TotalSalesFilterCard(),
            ],
          ),
        ),
        const SizedBox(height: 22),
        _FadeSlideIn(
          index: 4,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle(
                'Appearance',
                subtitle: 'Choose a light or dark look, or follow your device.',
              ),
              const SizedBox(height: 12),
              _buildAppearancePicker(),
              const SizedBox(height: 16),
              _sectionTitle(
                'Primary color',
                subtitle:
                    'The colour of buttons, highlights and selected items.',
              ),
              const SizedBox(height: 12),
              _buildPrimaryColorPicker(),
            ],
          ),
        ),
        const SizedBox(height: 22),
        _FadeSlideIn(
          index: 5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle(
                'Display currency',
                subtitle: 'Updates prices, discounts, order totals, and receipts across the app.',
              ),
              const SizedBox(height: 12),
              _buildCurrencyPicker(),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const PrivacyPolicyLink(),
      ],
    );
  }
}

/// Fades a section in and slides it up slightly when the screen first opens.
/// Later sections start a little later, which gives a soft staggered entrance.
class _FadeSlideIn extends StatelessWidget {
  const _FadeSlideIn({required this.child, this.index = 0});

  final Widget child;
  final int index;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: Duration(milliseconds: 350 + index * 90),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, (1 - value) * 18),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// A label kept on one line, scaled down when there isn't room.
class _OneLine extends StatelessWidget {
  const _OneLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, maxLines: 1, softWrap: false),
  );
}
