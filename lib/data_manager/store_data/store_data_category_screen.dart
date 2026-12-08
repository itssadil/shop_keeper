part of '../store_data_screen.dart';

/// One kind of store data: search it, delete single records, or clean up
/// in bulk.
class StoreDataCategoryScreen extends StatefulWidget {
  const StoreDataCategoryScreen({super.key, required this.category});

  final DataCategory category;

  @override
  State<StoreDataCategoryScreen> createState() =>
      _StoreDataCategoryScreenState();
}

class _StoreDataCategoryScreenState extends State<StoreDataCategoryScreen> {
  final TextEditingController _search = TextEditingController();
  bool _busy = false;

  DataCategory get _category => widget.category;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _say(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _report(CleanupResult r) {
    final String freed = StorageUsage.formatBytes(r.bytesFreed);
    final String base = r.removed == 0
        ? 'Nothing to delete.'
        : 'Deleted ${r.removed} · about $freed freed.';
    _say(
      [
        base,
        if (r.photosDeleted > 0)
          '${r.photosDeleted} photo${r.photosDeleted == 1 ? '' : 's'} '
              'deleted from Google Drive.',
        ?r.cloudError,
        ?r.photoWarning,
      ].join(' '),
    );
  }

  Future<void> _run(Future<CleanupResult> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      _report(await action());
    } on StateError catch (e) {
      _say(e.message);
    } catch (e) {
      _say('Couldn\'t delete: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteOne(_DataItem item) async {
    final bool ok = await _confirmDelete(
      context,
      title: 'Delete this ${_singular(_category)}?',
      details: '${item.title}\n${item.subtitle}',
    );
    if (!ok || !mounted) return;
    await _run(() {
      if (item.saleId != null) return DataCleanup.deleteSales([item.saleId!]);
      if (item.cashId != null) return DataCleanup.deleteCash([item.cashId!]);
      return DataCleanup.deleteCatalogue(_category, [item.row!]);
    });
  }

  Future<void> _cleanUp() async {
    final Future<CleanupResult> Function()? action = await showCleanupDialog(
      context,
      _category,
    );
    if (action == null || !mounted) return;
    await _run(action);
  }

  static String _singular(DataCategory c) => switch (c) {
    DataCategory.sales => 'sale',
    DataCategory.cash => 'cash book entry',
    DataCategory.products => 'product',
    DataCategory.discounts => 'discount',
    DataCategory.members => 'member',
  };

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final bool allowed = DataCleanup.allowed;
    return Scaffold(
      appBar: AppBar(
        title: Text(_category.label),
        actions: [
          TextButton.icon(
            key: const Key('store-data-cleanup'),
            onPressed: _busy || !allowed ? null : _cleanUp,
            icon: const Icon(Icons.cleaning_services_outlined, size: 18),
            label: const Text('Clean up'),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([storeDataChanges(), _search]),
        builder: (context, _) {
          final CategoryUsage usage = StorageUsage.current().of(_category);
          final List<_DataItem> items = [
            for (final _DataItem i in _DataItem.of(_category))
              if (i.matches(_search.text.trim())) i,
          ];
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: TextField(
                  key: const Key('store-data-search'),
                  controller: _search,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: 'Search',
                    isDense: true,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${usage.count} in total · '
                    '${StorageUsage.formatBytes(usage.bytes)}'
                    '${_busy ? ' · deleting…' : ''}',
                    key: const Key('store-data-category-total'),
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                ),
              ),
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Text(
                          'Nothing here.',
                          style: TextStyle(color: p.textMuted),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: items.length,
                        itemBuilder: (context, i) {
                          final _DataItem item = items[i];
                          final bool can = allowed && item.deletable;
                          return ListTile(
                            key: Key('store-data-item-$i'),
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              item.subtitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: IconButton(
                              key: Key('store-data-delete-$i'),
                              tooltip: can
                                  ? 'Delete'
                                  : (allowed ? item.whyNot : 'Demo store'),
                              onPressed: _busy || !can
                                  ? null
                                  : () => _deleteOne(item),
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                color: can ? p.danger : p.textMuted,
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
