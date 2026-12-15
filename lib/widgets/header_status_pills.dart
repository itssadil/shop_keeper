import 'package:flutter/material.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till_service.dart';

/// How a status pill is coloured.
enum PillTone { neutral, good, warning }

/// A compact rounded label for the top bar: an icon and (when [showLabel])
/// a short text. The full text is always the tooltip.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.icon,
    required this.label,
    this.tone = PillTone.neutral,
    this.showLabel = true,
    this.tooltip,
    this.maxLabelWidth = 120,
  });

  final IconData icon;
  final String label;
  final PillTone tone;
  final bool showLabel;
  final String? tooltip;
  final double maxLabelWidth;

  /// The text / icon colour of [tone].
  static Color colorOf(BuildContext context, PillTone tone) {
    final p = context.pal;
    return switch (tone) {
      PillTone.neutral => p.textPrimary,
      PillTone.good => p.success,
      PillTone.warning => p.warning,
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final Color fg = colorOf(context, tone);
    final Color bg = tone == PillTone.neutral
        ? p.surfaceAlt
        : fg.withValues(alpha: 0.12);
    return Tooltip(
      message: tooltip ?? label,
      child: Semantics(
        label: label,
        child: Container(
          height: 28,
          padding: EdgeInsets.symmetric(horizontal: showLabel ? 10 : 7),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: tone == PillTone.neutral
                  ? p.border
                  : fg.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: fg),
              if (showLabel) ...[
                const SizedBox(width: 5),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxLabelWidth),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The cloud backup state shown in the top bar.
enum SyncPillStatus {
  /// Not linked to a store database: data stays on this device.
  local('Not synced', Icons.cloud_off_rounded, PillTone.neutral),

  /// Linked, the first sync hasn't finished yet.
  syncing('Syncing', Icons.cloud_sync_rounded, PillTone.neutral),

  /// Linked and up to date.
  synced('Synced', Icons.cloud_done_rounded, PillTone.good),

  /// Changes are waiting to upload (offline, or the last upload failed).
  pending('Sync pending', Icons.cloud_upload_rounded, PillTone.warning);

  const SyncPillStatus(this.label, this.icon, this.tone);

  final String label;
  final IconData icon;
  final PillTone tone;

  /// The state for these facts.
  static SyncPillStatus of({
    required bool linked,
    required String? error,
    required DateTime? lastSyncedAt,
  }) {
    if (!linked) return local;
    if (error != null) return pending;
    if (lastSyncedAt != null) return synced;
    return syncing;
  }
}

/// The till this device works as and the sync state, for the top bar.
/// Nothing in demo mode (the demo banner says it all). Below [wideFrom]
/// the sync pill is just its icon, so the store name keeps its room.
class HeaderStatusPills extends StatelessWidget {
  const HeaderStatusPills({super.key, this.wideFrom = 600});

  final double wideFrom;

  @override
  Widget build(BuildContext context) {
    if (AppFlow.instance.isDemo) return const SizedBox.shrink();
    final bool wide = MediaQuery.sizeOf(context).width >= wideFrom;
    final CloudSync sync = CloudSync.instance;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ValueListenableBuilder<int>(
          valueListenable: TillService.instance.activeTillChanged,
          builder: (context, _, _) {
            final String till = TillService.instance.activeTillName.trim();
            if (till.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(right: 6),
              child: StatusPill(
                key: const Key('header-till-pill'),
                icon: Icons.point_of_sale_rounded,
                label: till,
                tooltip: 'This device is till "$till"',
                maxLabelWidth: wide ? 140 : 72,
              ),
            );
          },
        ),
        ListenableBuilder(
          listenable: Listenable.merge([
            sync.lastError,
            sync.lastSyncedAt,
            StoreProfileState.notifier, // 12hr / 24hr
          ]),
          builder: (context, _) {
            final SyncPillStatus s = SyncPillStatus.of(
              linked: sync.active,
              error: sync.lastError.value,
              lastSyncedAt: sync.lastSyncedAt.value,
            );
            final DateTime? at = sync.lastSyncedAt.value;
            return StatusPill(
              key: const Key('header-sync-pill'),
              icon: s.icon,
              label: s.label,
              tone: s.tone,
              showLabel: wide,
              tooltip: switch (s) {
                SyncPillStatus.synced when at != null =>
                  'Synced at ${ReceiptData.formatTime(at.toLocal())}',
                SyncPillStatus.pending => sync.lastError.value ?? s.label,
                SyncPillStatus.local => 'Saved on this device only',
                _ => s.label,
              },
            );
          },
        ),
      ],
    );
  }
}
