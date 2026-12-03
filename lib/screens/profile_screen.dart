import 'package:flutter/material.dart';
import 'package:shopkeeper/backup/backup_export_card.dart';
import 'package:shopkeeper/backup/drive_backup_card.dart';
import 'package:shopkeeper/members/members_screen.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/payments/payment_methods_bar.dart';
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
import 'package:shopkeeper/widgets/todays_sales_value_text.dart';
import 'package:shopkeeper/widgets/total_sales_filter_card.dart';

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

  void _onProfileChanged() {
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
  // Header
  // ---------------------------------------------------------------------------

  Widget _headerStat({
    required IconData icon,
    required String label,
    required Widget value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: Colors.white70),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: value,
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: Colors.white70),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    final Color top = context.pal.heroTop;
    final Color bottom = context.pal.heroBottom;
    const TextStyle statValue = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.bold,
      color: Colors.white,
    );

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, bottom],
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: _primary.withValues(alpha: 0.28),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(right: -36, top: -36, child: _decorCircle(130)),
          Positioned(left: -28, bottom: -50, child: _decorCircle(110)),
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 58,
                      height: 58,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: 0.18),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.55),
                          width: 1.5,
                        ),
                      ),
                      child: Text(
                        CustomTexts.storeNamePrefix,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            CustomTexts.storeName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.point_of_sale,
                                  size: 13,
                                  color: Colors.white,
                                ),
                                SizedBox(width: 5),
                                // Shrinks with an ellipsis on narrow phones.
                                Flexible(
                                  child: Text(
                                    'Point of Sale Register',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: _headerStat(
                        icon: Icons.payments_outlined,
                        label: "Today's sales",
                        value: const TodaysSalesValueText(style: statValue),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _headerStat(
                        icon: Icons.receipt_long_outlined,
                        label: 'Receipts today',
                        value: ValueListenableBuilder<List>(
                          valueListenable: History.historyNotifier,
                          builder: (context, sales, _) => Text(
                            '${_receiptsToday(sales)}',
                            style: statValue,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _headerStat(
                        icon: Icons.inventory_2_outlined,
                        label: 'Low stock',
                        value: Text('$_lowStockCount', style: statValue),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Store details
  // ---------------------------------------------------------------------------

  Widget _detailRow({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: _primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: _primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: context.pal.textMuted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: context.pal.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailDivider() {
    return Divider(height: 1, indent: 48, color: context.pal.border);
  }

  Widget _buildStoreDetails() {
    return _surfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Column(
        children: [
          _detailRow(
            icon: Icons.location_on_outlined,
            label: 'Address',
            value: CustomTexts.storeAddress,
          ),
          _detailDivider(),
          _detailRow(
            icon: Icons.phone_outlined,
            label: 'Phone',
            value: CustomTexts.storePhoneNumber,
          ),
          _detailDivider(),
          _detailRow(
            icon: Icons.receipt_long_outlined,
            label: 'VAT number',
            value: CustomTexts.storeVatNo,
          ),
          _detailDivider(),
          _detailRow(
            icon: Icons.assignment_return_outlined,
            label: 'Returns',
            value: StoreProfileState.current.returnDays > 0
                ? '${StoreProfileState.current.returnDays} days with receipt'
                : 'No limit (with receipt)',
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Store settings
  // ---------------------------------------------------------------------------

  Widget _settingTile(String label, String value) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: _primary.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: _primary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: context.pal.textMuted),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showErrorLog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final List<ErrorLogEntry> entries = ErrorReporter.instance.entries;
          return AlertDialog(
            title: const Text('Error log'),
            content: SizedBox(
              width: double.maxFinite,
              child: entries.isEmpty
                  ? const Text('No errors recorded on this device.')
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: entries.length,
                      separatorBuilder: (_, _) => const Divider(height: 12),
                      itemBuilder: (_, i) {
                        final ErrorLogEntry e = entries[i];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${e.at.toLocal()}'.substring(0, 19) +
                                  (e.fatal ? '  · crash' : ''),
                              style: TextStyle(
                                fontSize: 11,
                                color: context.pal.textMuted,
                              ),
                            ),
                            SelectableText(
                              e.message,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                        );
                      },
                    ),
            ),
            actions: [
              if (entries.isNotEmpty)
                TextButton(
                  onPressed: () async {
                    await ErrorReporter.instance.clear();
                    setLocal(() {});
                  },
                  child: const Text('Clear'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
            ],
          );
        },
      ),
    );
    // The tile's count changes when the log was cleared.
    if (mounted) setState(() {});
  }

  Widget _buildErrorLogTile() {
    final int count = ErrorReporter.instance.entries.length;
    return _surfaceCard(
      padding: EdgeInsets.zero,
      child: ListTile(
        leading: Icon(Icons.bug_report_outlined, color: _primary),
        title: const Text('Error log'),
        subtitle: Text(
          count == 0 ? 'No errors recorded' : '$count recorded on this device',
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: _showErrorLog,
      ),
    );
  }

  /// Camera barcode scanner on or off for this device. A USB / Bluetooth
  /// scanner always works; the camera isn't available on Windows.
  Widget _buildScannerTile() {
    final bool supported = ScannerSettings.cameraSupported;
    return _surfaceCard(
      padding: EdgeInsets.zero,
      child: ValueListenableBuilder<bool>(
        valueListenable: ScannerSettings.camera,
        builder: (context, on, _) => SwitchListTile(
          key: const ValueKey('camera-scanner-toggle'),
          secondary: Icon(
            supported && on ? Icons.qr_code_scanner : Icons.barcode_reader,
            color: _primary,
          ),
          title: const Text('Camera barcode scanner'),
          subtitle: Text(
            !supported
                ? 'Not available on this computer. A USB or Bluetooth '
                      'scanner always works.'
                : on
                ? 'Camera and USB/Bluetooth scanners on this device.'
                : 'Only a USB/Bluetooth scanner on this device.',
          ),
          value: supported && on,
          onChanged: supported ? (v) => ScannerSettings.setCamera(v) : null,
        ),
      ),
    );
  }

  /// Membership cards (phone-only): see members, the activity policy, add a member.
  Widget _buildMembershipCard() {
    Widget action(String label, IconData icon, Key key, VoidCallback onTap) =>
        ListTile(
          key: key,
          leading: Icon(icon, color: _primary),
          title: Text(label),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: onTap,
        );
    return _surfaceCard(
      padding: EdgeInsets.zero,
      child: ValueListenableBuilder<MembershipPolicy>(
        valueListenable: Membership.policy,
        builder: (context, rule, _) => Column(
          children: [
            SwitchListTile(
              key: const Key('membership-toggle'),
              secondary: Icon(Icons.card_membership_rounded, color: _primary),
              title: const Text('Enable Membership'),
              subtitle: Text(
                rule.membershipOn
                    ? 'Member cards, member prices and tiers are on.'
                    : 'Off: a standard store without member cards.',
              ),
              value: rule.membershipOn,
              onChanged: (v) {
                Membership.setPolicy(membershipOn: v);
                if (!v) Membership.detachFromCart();
                AppData.instance.saveSoon();
              },
            ),
            if (rule.membershipOn) ...[
              const Divider(height: 1),
              action(
                'See members (${Members.members.length})',
                Icons.groups_rounded,
                const Key('see-members'),
                () => Navigator.of(context)
                    .push(
                      MaterialPageRoute<void>(
                        builder: (_) => const MembersScreen(),
                      ),
                    )
                    .then((_) {
                      if (mounted) setState(() {});
                    }),
              ),
              const Divider(height: 1),
              ListTile(
                key: const Key('membership-policy'),
                leading: Icon(Icons.rule_rounded, color: _primary),
                title: const Text('Membership policy'),
                subtitle: Text(
                  [
                    rule.autoFreezeOn
                        ? 'Freeze under ${Currencies.selectedSymbol}'
                              '${rule.minSpend.toStringAsFixed(0)} in ${rule.months} months'
                        : 'No minimum spend',
                    if (rule.bronzeOn)
                      'Bronze +${rule.bronzeExtra.toStringAsFixed(0)}%',
                    if (rule.goldActive)
                      'Gold +${rule.goldExtra.toStringAsFixed(0)}%',
                  ].join(' · '),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => showMembershipPolicyDialog(context),
              ),
              const Divider(height: 1),
              action(
                'Add New Member',
                Icons.person_add_alt_1_rounded,
                const Key('add-member'),
                () async {
                  await registerMember(context);
                  if (mounted) setState(() {});
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPrinterTile() {
    return _surfaceCard(
      padding: EdgeInsets.zero,
      child: ValueListenableBuilder<PrinterSettings>(
        valueListenable: PrinterSettingsStore.notifier,
        builder: (context, settings, _) => ListTile(
          leading: Icon(Icons.print_rounded, color: _primary),
          title: const Text('Receipt printer'),
          subtitle: Text(
            settings.autoPrint
                ? '${settings.description} · auto-print on'
                : settings.description,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () =>
              Navigator.of(context).pushNamed(AppRoutes.printerSettings),
        ),
      ),
    );
  }

  Widget _buildStoreSettings() {
    final String activeCurrency = Currencies.selectedSymbol;
    final String taxLabel =
        '${_formatTaxRate(Amounts.defaultTax)}'
        '${Amounts.taxIncluded ? ' incl.' : ''}';

    return _surfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _settingTile('Currency', activeCurrency),
              const SizedBox(width: 8),
              _settingTile('Default VAT', taxLabel),
              const SizedBox(width: 8),
              _settingTile('Shop prefix', CustomTexts.storeNamePrefix),
            ],
          ),
          const SizedBox(height: 14),
          const PaymentMethodsBar(),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Appearance (light / dark / system)
  // ---------------------------------------------------------------------------

  Widget _buildAppearancePicker() {
    return _surfaceCard(
      child: ValueListenableBuilder<ThemeMode>(
        valueListenable: AppTheme.mode,
        builder: (context, mode, _) {
          return SizedBox(
            width: double.infinity,
            child: SegmentedButton<ThemeMode>(
              showSelectedIcon: false,
              // Labels shrink on narrow phones instead of breaking mid-word
              // ("Syste / m").
              segments: const <ButtonSegment<ThemeMode>>[
                ButtonSegment<ThemeMode>(
                  value: ThemeMode.system,
                  icon: Icon(Icons.brightness_auto_outlined, size: 18),
                  label: _OneLine('System'),
                ),
                ButtonSegment<ThemeMode>(
                  value: ThemeMode.light,
                  icon: Icon(Icons.light_mode_outlined, size: 18),
                  label: _OneLine('Light'),
                ),
                ButtonSegment<ThemeMode>(
                  value: ThemeMode.dark,
                  icon: Icon(Icons.dark_mode_outlined, size: 18),
                  label: _OneLine('Dark'),
                ),
              ],
              selected: <ThemeMode>{mode},
              onSelectionChanged: (Set<ThemeMode> picked) {
                AppTheme.mode.value = picked.first;
              },
            ),
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Currency picker
  // ---------------------------------------------------------------------------

  Widget _buildCurrencyTile(int i) {
    final Map<dynamic, dynamic> entry = Currencies.currencies[i];
    final String symbol = entry['symbol']?.toString() ?? '';
    final String code = entry['code']?.toString() ?? '';
    final String name = _currencyNames[code] ?? code;
    final bool isSelected = entry['isSelected'] == true;

    return Semantics(
      button: true,
      selected: isSelected,
      label: '$code $name',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: isSelected
              ? _primary.withValues(alpha: 0.10)
              : context.pal.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? _primary : context.pal.border,
            width: isSelected ? 1.6 : 1,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _selectCurrency(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isSelected ? _primary : context.pal.surfaceAlt,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      symbol,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isSelected
                            ? context.pal.onPrimary
                            : context.pal.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          code,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: isSelected
                                ? _primary
                                : context.pal.textPrimary,
                          ),
                        ),
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: context.pal.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (isSelected)
                    Icon(Icons.check_circle, size: 18, color: _primary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCurrencyPicker() {
    return GridView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        mainAxisExtent: 66,
      ),
      children: List.generate(Currencies.currencies.length, _buildCurrencyTile),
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
                'Account & backup',
                subtitle: 'Sign in to keep your shop backed up in the cloud.',
              ),
              const SizedBox(height: 10),
              const AccountSyncCard(),
              const SizedBox(height: 10),
              const BackupExportCard(),
              const SizedBox(height: 12),
              const DriveBackupCard(),
            ],
          ),
        ),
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
