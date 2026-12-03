import 'package:flutter/material.dart';
import 'package:shopkeeper/backup/local_backup.dart';
import 'package:shopkeeper/backup/restore_flow.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/data_manager/data_cleanup.dart';
import 'package:shopkeeper/data_manager/storage_usage.dart';
import 'package:shopkeeper/data_manager/storage_usage_card.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

part 'store_data/store_data_items.dart';
part 'store_data/store_data_category_screen.dart';
part 'store_data/store_data_dialogs.dart';

/// Profile → Storage: what the store keeps in its store database, how much
/// of the free 1 GB each kind of data uses, and cleaning up what isn't
/// needed any more.
class StoreDataScreen extends StatelessWidget {
  const StoreDataScreen({super.key});

  static IconData iconFor(DataCategory c) => switch (c) {
    DataCategory.sales => Icons.receipt_long_rounded,
    DataCategory.cash => Icons.account_balance_wallet_outlined,
    DataCategory.products => Icons.inventory_2_outlined,
    DataCategory.discounts => Icons.local_offer_outlined,
    DataCategory.members => Icons.card_membership_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Scaffold(
      appBar: AppBar(title: const Text('Store data & storage')),
      body: ListenableBuilder(
        listenable: storeDataChanges(),
        builder: (context, _) {
          final StorageUsage usage = StorageUsage.current();
          return ListView(
            key: const Key('store-data-list'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              SurfaceCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            usage.percentLabel,
                            key: const Key('store-data-percent'),
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                        Text(
                          usage.sizeLabel,
                          style: TextStyle(color: p.textMuted),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    StorageUsageBar(usage: usage),
                    const SizedBox(height: 8),
                    Text(
                      'An estimate of the documents and indexes in your '
                      'store database (Firebase Spark plan: 1 GB free). The '
                      'Firebase console shows the exact figure.',
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              const _CleanupNotice(),
              const SizedBox(height: 12),
              for (final CategoryUsage c in usage.categories) ...[
                _CategoryTile(usage: usage, category: c),
                const SizedBox(height: 10),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Demo notice, or the reminder to save a backup before deleting.
class _CleanupNotice extends StatelessWidget {
  const _CleanupNotice();

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    if (!DataCleanup.allowed) {
      return SurfaceCard(
        key: const Key('store-data-demo'),
        color: p.warning.withValues(alpha: 0.10),
        borderColor: p.warning.withValues(alpha: 0.4),
        child: const Text(
          'This is the demo store: nothing is stored in the cloud and '
          'nothing can be deleted here.',
        ),
      );
    }
    return SurfaceCard(
      key: const Key('store-data-backup-reminder'),
      color: p.primarySoft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Deleting is permanent and removes the data from every till. '
            'Save a backup first, and keep the sales records you need for '
            'tax. Sales and cash book entries from the last 30 days can\'t '
            'be deleted.',
          ),
          if (LocalBackup.allowed) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('store-data-save-backup'),
              onPressed: () => RestoreFlow.export(context),
              icon: const Icon(Icons.download_rounded, size: 18),
              label: const Text('Save backup'),
            ),
          ],
        ],
      ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.usage, required this.category});

  final StorageUsage usage;
  final CategoryUsage category;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final DataCategory c = category.category;
    final double share = usage.shareOf(c);
    return SurfaceCard(
      key: Key('store-data-category-${c.name}'),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => StoreDataCategoryScreen(category: c),
        ),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: p.primarySoft,
            child: Icon(StoreDataScreen.iconFor(c), color: p.primary, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.label,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                Text(
                  '${category.count} · '
                  '${StorageUsage.formatBytes(category.bytes)} · '
                  '${(share * 100).round()}% of use',
                  key: Key('store-data-summary-${c.name}'),
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: share,
                    minHeight: 5,
                    backgroundColor: p.surfaceAlt,
                    color: p.primary,
                  ),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: p.textMuted),
        ],
      ),
    );
  }
}
