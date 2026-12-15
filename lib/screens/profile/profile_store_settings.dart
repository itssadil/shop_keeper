part of '../profile_screen.dart';

/// Store details and the store settings list (scanner, printer, membership, error log).
extension _ProfileStoreSettings on _ProfileScreenState {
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
          // The store logo: the owner's Google photo unless they set one.
          InkWell(
            key: const ValueKey('store-logo-tile'),
            borderRadius: BorderRadius.circular(12),
            onTap: () => editStoreLogo(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  StoreLogo.current(size: 34),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Store logo',
                          style: TextStyle(
                            fontSize: 12,
                            color: context.pal.textMuted,
                          ),
                        ),
                        Text(
                          storeLogoSource(StoreProfileState.current),
                          style: TextStyle(color: context.pal.textPrimary),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: context.pal.textMuted,
                  ),
                ],
              ),
            ),
          ),
          _detailDivider(),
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
            value: StoreProfileState.current.noReturns
                ? 'No returns accepted'
                : StoreProfileState.current.returnDays > 0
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
                              '${'${e.at.toLocal()}'.substring(0, 10)} '
                              '${StoreProfileState.current.timeFormat.time(e.at.toLocal(), seconds: true)}'
                              '${e.fatal ? '  · crash' : ''}',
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
    _rebuild();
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
                      _rebuild();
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
                              '${rule.minSpend.toStringAsFixed(0)} in ${MembershipPolicy.periodLabel(rule.months)}'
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
                  _rebuild();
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
}
