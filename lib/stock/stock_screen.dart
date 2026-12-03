import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/stock/stock_control.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/stock_alerts.dart';

/// Stock control: the reorder list (low / out of stock) and every product
/// that tracks stock, each with Receive, Adjust and its stock history.
class StockScreen extends StatefulWidget {
  const StockScreen({super.key, this.reorderFirst = true});

  /// Opens on the reorder list (true) or all products.
  final bool reorderFirst;

  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  String _query = '';

  void _changed(String message) {
    AppData.instance.saveSoon();
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _receive(Map product, {int? suggested}) async {
    final StockLogEntry? e = await showDialog<StockLogEntry>(
      context: context,
      builder: (_) => ReceiveStockDialog(product: product, suggested: suggested),
    );
    if (e != null && mounted) {
      _changed('${product['name']}: +${e.delta}, now ${e.stockAfter}');
    }
  }

  Future<void> _adjust(Map product) async {
    final StockLogEntry? e = await showDialog<StockLogEntry>(
      context: context,
      builder: (_) => AdjustStockDialog(product: product),
    );
    if (e != null && mounted) {
      _changed('${product['name']}: ${e.summary}, now ${e.stockAfter}');
    }
  }

  void _history(Map product) {
    final List<StockLogEntry> log = StockControl.logOf(product).reversed
        .toList();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) {
        final p = context.pal;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.7,
            ),
            child: ListView(
              key: const Key('stock-history'),
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                Text(
                  'Stock history · ${product['name']}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                if (log.isEmpty)
                  Text(
                    'No stock received or adjusted yet.',
                    style: TextStyle(color: p.textMuted),
                  ),
                for (final StockLogEntry e in log)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      e.kind == 'receive'
                          ? Icons.local_shipping_outlined
                          : Icons.tune_rounded,
                      color: e.delta >= 0 ? p.success : p.danger,
                    ),
                    title: Text(e.summary),
                    subtitle: Text(
                      [
                        ReceiptData.formatDate(e.at),
                        'stock ${e.stockAfter}',
                        if (e.unitCost != null)
                          'cost ${Currencies.selectedSymbol}'
                              '${e.unitCost!.toStringAsFixed(2)}',
                        if (e.till.isNotEmpty) 'till ${e.till}',
                      ].join(' · '),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _row(Map product, {ReorderLine? line}) {
    final p = context.pal;
    final int stock = StockAlerts.stockOf(product) ?? 0;
    final bool out = stock <= 0;
    final bool low = !out && stock <= StockAlerts.lowStockLimit;
    final String code = '${product['barcode'] ?? product['name']}';
    return SurfaceCard(
      key: Key('stock-row-$code'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      onTap: () => _history(product),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${product['name'] ?? 'Product'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    out ? 'Out of stock' : '$stock in stock',
                    if (line != null) 'sold ${line.soldLast30Days} in 30 days',
                    if (line != null) 'order ${line.suggested}',
                  ].join(' · '),
                  style: TextStyle(
                    fontSize: 12,
                    color: out
                        ? p.danger
                        : low
                        ? p.warning
                        : p.textMuted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            key: Key('adjust-$code'),
            tooltip: 'Adjust stock',
            onPressed: () => _adjust(product),
            icon: const Icon(Icons.tune_rounded),
          ),
          FilledButton.tonal(
            key: Key('receive-$code'),
            onPressed: () => _receive(product, suggested: line?.suggested),
            child: const Text('Receive'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final List<ReorderLine> reorder = StockControl.reorderList();
    final String q = _query.trim().toLowerCase();
    final List<Map> all =
        Products.products
            .whereType<Map>()
            .where(StockControl.tracksStock)
            .where(
              (m) =>
                  q.isEmpty ||
                  '${m['name']}'.toLowerCase().contains(q) ||
                  '${m['barcode']}'.toLowerCase().contains(q),
            )
            .toList()
          ..sort(
            (a, b) => '${a['name']}'.toLowerCase().compareTo(
              '${b['name']}'.toLowerCase(),
            ),
          );
    return DefaultTabController(
      length: 2,
      initialIndex: widget.reorderFirst ? 0 : 1,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Stock control'),
          bottom: TabBar(
            tabs: [
              Tab(
                key: const Key('tab-reorder'),
                text: 'Reorder (${reorder.length})',
              ),
              const Tab(key: Key('tab-all-stock'), text: 'All products'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            reorder.isEmpty
                ? Center(
                    key: const Key('reorder-empty'),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Nothing to reorder: every product has more than '
                        '${StockAlerts.lowStockLimit} in stock.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: p.textMuted),
                      ),
                    ),
                  )
                : ListView(
                    key: const Key('reorder-list'),
                    padding: const EdgeInsets.all(12),
                    children: [
                      for (final ReorderLine l in reorder)
                        _row(l.product, line: l),
                    ],
                  ),
            ListView(
              key: const Key('all-stock-list'),
              padding: const EdgeInsets.all(12),
              children: [
                TextField(
                  key: const Key('stock-search'),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: 'Search products',
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _query = v),
                  onTapOutside: (_) => FocusScope.of(context).unfocus(),
                ),
                const SizedBox(height: 10),
                for (final Map m in all) _row(m),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Receive stock from a supplier: quantity, supplier, reference and the
/// new unit cost (defaults to the current cost price).
class ReceiveStockDialog extends StatefulWidget {
  const ReceiveStockDialog({super.key, required this.product, this.suggested});
  final Map product;
  final int? suggested;

  @override
  State<ReceiveStockDialog> createState() => _ReceiveStockDialogState();
}

class _ReceiveStockDialogState extends State<ReceiveStockDialog> {
  late final TextEditingController _qty = TextEditingController(
    text: widget.suggested?.toString() ?? '',
  );
  final TextEditingController _supplier = TextEditingController();
  final TextEditingController _ref = TextEditingController();
  late final TextEditingController _cost = TextEditingController(
    text: ProductPricingHelper.toDouble(
      widget.product['ogPrice'],
    ).toStringAsFixed(2),
  );
  String? _problem;

  @override
  void dispose() {
    _qty.dispose();
    _supplier.dispose();
    _ref.dispose();
    _cost.dispose();
    super.dispose();
  }

  void _save() {
    final int? qty = int.tryParse(_qty.text.trim());
    final String costText = _cost.text.trim();
    final double? cost = costText.isEmpty ? null : double.tryParse(costText);
    if (qty == null || qty <= 0) {
      setState(() => _problem = 'Enter how many units arrived.');
      return;
    }
    if (costText.isNotEmpty && cost == null) {
      setState(() => _problem = 'The cost price is not a number.');
      return;
    }
    try {
      final StockLogEntry e = StockControl.receive(
        widget.product,
        qty: qty,
        supplier: _supplier.text,
        reference: _ref.text,
        unitCost: cost,
      );
      Navigator.pop(context, e);
    } on ArgumentError catch (e) {
      setState(() => _problem = '${e.message}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return AlertDialog(
      key: const Key('receive-dialog'),
      title: Text('Receive · ${widget.product['name']}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('receive-qty'),
              controller: _qty,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Units received',
                helperText:
                    'In stock now: ${StockAlerts.stockOf(widget.product) ?? 0}',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('receive-supplier'),
              controller: _supplier,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Supplier (optional)',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('receive-ref'),
              controller: _ref,
              decoration: const InputDecoration(
                labelText: 'Invoice / delivery ref (optional)',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('receive-cost'),
              controller: _cost,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
              ],
              decoration: InputDecoration(
                labelText: 'Unit cost price',
                prefixText: Currencies.selectedSymbol,
              ),
            ),
            if (_problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _problem!,
                  key: const Key('stock-error'),
                  style: TextStyle(color: p.danger),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('receive-confirm'),
          onPressed: _save,
          child: const Text('Receive'),
        ),
      ],
    );
  }
}

/// Adjust stock with a reason: units lost (Damaged, Theft, Expired) or the
/// counted stock (Miscount), with an optional note.
class AdjustStockDialog extends StatefulWidget {
  const AdjustStockDialog({super.key, required this.product});
  final Map product;

  @override
  State<AdjustStockDialog> createState() => _AdjustStockDialogState();
}

class _AdjustStockDialogState extends State<AdjustStockDialog> {
  String _reason = StockControl.adjustReasons.first;
  final TextEditingController _qty = TextEditingController();
  final TextEditingController _note = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _qty.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final int? qty = int.tryParse(_qty.text.trim());
    final String? problem = StockControl.validateAdjust(
      widget.product,
      reason: _reason,
      qty: qty,
    );
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    final StockLogEntry e = StockControl.adjust(
      widget.product,
      reason: _reason,
      qty: qty!,
      note: _note.text,
    );
    Navigator.pop(context, e);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final bool counting = _reason == StockControl.miscount;
    return AlertDialog(
      key: const Key('adjust-dialog'),
      title: Text('Adjust · ${widget.product['name']}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'In stock now: ${StockAlerts.stockOf(widget.product) ?? 0}',
              style: TextStyle(color: p.textMuted),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final String r in StockControl.adjustReasons)
                  ChoiceChip(
                    key: Key('stock-reason-$r'),
                    label: Text(r),
                    selected: _reason == r,
                    onSelected: (_) => setState(() {
                      _reason = r;
                      _problem = null;
                    }),
                  ),
              ],
            ),
            TextField(
              key: const Key('adjust-qty'),
              controller: _qty,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: counting ? 'Counted stock' : 'Units to remove',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('adjust-note'),
              controller: _note,
              maxLength: StockControl.maxNoteLength,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
            if (_problem != null)
              Text(
                _problem!,
                key: const Key('stock-error'),
                style: TextStyle(color: p.danger),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('adjust-confirm'),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
