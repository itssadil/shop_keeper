part of '../store_data_screen.dart';

/// The reminder shown in every delete dialog, with a shortcut to save a
/// backup first (Android and Windows).
class _BackupFirst extends StatelessWidget {
  const _BackupFirst();

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'This can\'t be undone, and it is removed from every till. Save a '
          'backup first if you might need it (e.g. sales records for tax).',
          key: const Key('store-data-backup-hint'),
          style: TextStyle(color: p.danger, fontWeight: FontWeight.w600),
        ),
        if (LocalBackup.allowed)
          TextButton.icon(
            key: const Key('store-data-dialog-backup'),
            onPressed: () => RestoreFlow.export(context),
            icon: const Icon(Icons.download_rounded, size: 18),
            label: const Text('Save backup first'),
          ),
      ],
    );
  }
}

/// Asks before deleting one record.
Future<bool> _confirmDelete(
  BuildContext context, {
  required String title,
  required String details,
}) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('store-data-confirm'),
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(details),
            const SizedBox(height: 12),
            const _BackupFirst(),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('store-data-cancel'),
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('store-data-confirm-delete'),
          style: FilledButton.styleFrom(backgroundColor: context.pal.danger),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Bulk cleanup for [category]. Returns the cleanup to run, or null when
/// cancelled.
Future<Future<CleanupResult> Function()?> showCleanupDialog(
  BuildContext context,
  DataCategory category,
) => showDialog<Future<CleanupResult> Function()>(
  context: context,
  builder: (_) => _CleanupDialog(category: category),
);

class _CleanupDialog extends StatefulWidget {
  const _CleanupDialog({required this.category});

  final DataCategory category;

  @override
  State<_CleanupDialog> createState() => _CleanupDialogState();
}

class _CleanupDialogState extends State<_CleanupDialog> {
  /// Sales / cash book: delete records older than this many months.
  int _months = 12;
  bool _understood = false;

  static const List<int> _periods = [3, 6, 12, 24];

  DataCategory get _c => widget.category;
  bool get _byDate => _c == DataCategory.sales || _c == DataCategory.cash;

  DateTime get _cutoff {
    final DateTime n = DateTime.now();
    return DateTime(n.year, n.month - _months, n.day);
  }

  String _periodLabel(int m) =>
      m % 12 == 0 ? (m == 12 ? '1 year' : '${m ~/ 12} years') : '$m months';

  /// What would be deleted: (count, estimated bytes, description).
  (int, int, String) _preview() {
    switch (_c) {
      case DataCategory.sales:
        final List<Map> s = DataCleanup.salesBefore(_cutoff);
        return (
          s.length,
          _bytes(sales: s),
          'Sales receipts older than ${_periodLabel(_months)}',
        );
      case DataCategory.cash:
        final List<CashEntry> e = DataCleanup.cashBefore(_cutoff);
        return (
          e.length,
          _bytes(cash: e),
          'Cash book entries older than ${_periodLabel(_months)} (whole '
              'shifts only)',
        );
      case DataCategory.products:
        final List<Map> r = DataCleanup.unusedProducts();
        return (
          r.length,
          _bytes(products: r),
          'Products that are out of stock and were never sold',
        );
      case DataCategory.discounts:
        final List<Map> r = DataCleanup.endedDiscounts();
        return (
          r.length,
          _bytes(discounts: r),
          'Discounts that are switched off, expired or used up',
        );
      case DataCategory.members:
        final List<Map> r = DataCleanup.frozenMembers();
        return (r.length, _bytes(members: r), 'Members whose card is frozen');
    }
  }

  int _bytes({
    List products = const [],
    List discounts = const [],
    List members = const [],
    List sales = const [],
    List<CashEntry> cash = const [],
  }) => StorageUsage.compute(
    products: products,
    discounts: discounts,
    members: members,
    sales: sales,
    cash: cash,
  ).totalBytes;

  Future<CleanupResult> Function() _action() {
    final DateTime cutoff = _cutoff;
    return switch (_c) {
      DataCategory.sales => () => DataCleanup.deleteSalesBefore(cutoff),
      DataCategory.cash => () => DataCleanup.deleteCashBefore(cutoff),
      DataCategory.products => () => DataCleanup.deleteCatalogue(
        _c,
        DataCleanup.unusedProducts(),
      ),
      DataCategory.discounts => () => DataCleanup.deleteCatalogue(
        _c,
        DataCleanup.endedDiscounts(),
      ),
      DataCategory.members => () => DataCleanup.deleteCatalogue(
        _c,
        DataCleanup.frozenMembers(),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final (int count, int bytes, String what) = _preview();
    return AlertDialog(
      key: const Key('store-data-cleanup-dialog'),
      title: Text('Clean up ${_c.label.toLowerCase()}'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_byDate) ...[
                const Text('Delete records older than:'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final int m in _periods)
                      ChoiceChip(
                        key: Key('store-data-period-$m'),
                        label: Text(_periodLabel(m)),
                        selected: _months == m,
                        onSelected: (_) => setState(() => _months = m),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              Text(what),
              const SizedBox(height: 4),
              Text(
                '$count to delete · about '
                '${StorageUsage.formatBytes(bytes)}',
                key: const Key('store-data-cleanup-count'),
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              const _BackupFirst(),
              CheckboxListTile(
                key: const Key('store-data-understand'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _understood,
                onChanged: (v) => setState(() => _understood = v ?? false),
                title: const Text('I understand this is deleted for good'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('store-data-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('store-data-confirm-delete'),
          style: FilledButton.styleFrom(backgroundColor: p.danger),
          onPressed: count == 0 || !_understood
              ? null
              : () => Navigator.pop(context, _action()),
          child: Text('Delete $count'),
        ),
      ],
    );
  }
}
