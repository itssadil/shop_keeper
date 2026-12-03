import 'package:flutter/material.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/data_manager/store_data_screen.dart';
import 'package:shopkeeper/data_manager/storage_usage.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Changes whenever the store's data does (saves, sync, sales, cash book).
Listenable storeDataChanges() => Listenable.merge([
  AppData.instance.dataSaved,
  AppData.instance.remoteChanges,
  History.historyNotifier,
  CashBook.instance.entries,
]);

/// The bar itself: how full the free 1 GiB is, as a coloured bar.
class StorageUsageBar extends StatelessWidget {
  const StorageUsageBar({super.key, required this.usage});

  final StorageUsage usage;

  static Color colorFor(BuildContext context, double fraction) {
    final p = context.pal;
    if (fraction >= 0.9) return p.danger;
    if (fraction >= 0.7) return p.warning;
    return p.primary;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final double f = usage.fraction.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: LinearProgressIndicator(
        key: const Key('storage-usage-bar'),
        // A sliver stays visible for a store that has some data.
        value: usage.totalBytes > 0 && f < 0.01 ? 0.01 : f,
        minHeight: 10,
        backgroundColor: p.surfaceAlt,
        color: colorFor(context, usage.fraction),
      ),
    );
  }
}

/// Profile → Storage: how much of the store database's free space the
/// store's data takes. Tap to see what uses it and clean up.
class StorageUsageCard extends StatelessWidget {
  const StorageUsageCard({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return ListenableBuilder(
      listenable: storeDataChanges(),
      builder: (context, _) {
        final StorageUsage usage = StorageUsage.current();
        final bool demo = AppData.instance.namespace == AppData.demoNamespace;
        return SurfaceCard(
          key: const Key('storage-usage-card'),
          padding: const EdgeInsets.all(16),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const StoreDataScreen()),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.cloud_queue_rounded, color: p.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      demo ? 'Demo store' : usage.percentLabel,
                      key: const Key('storage-usage-percent'),
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    usage.sizeLabel,
                    key: const Key('storage-usage-size'),
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                  Icon(Icons.chevron_right_rounded, color: p.textMuted),
                ],
              ),
              const SizedBox(height: 10),
              StorageUsageBar(usage: usage),
              const SizedBox(height: 8),
              Text(
                demo
                    ? 'Nothing in the demo is stored in the cloud. Tap to see '
                          'what a store\'s data uses.'
                    : 'Estimated use of the free 1 GB store database. Tap '
                          'to see what uses it and clean up old data.',
                style: TextStyle(fontSize: 12, color: p.textMuted),
              ),
            ],
          ),
        );
      },
    );
  }
}
