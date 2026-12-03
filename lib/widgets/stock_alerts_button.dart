import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shopkeeper/stock/stock_screen.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/stock_alerts.dart';

/// App bar bell: a red count of products that are out of stock or low,
/// and a list of them on tap.
class StockAlertsButton extends StatefulWidget {
  const StockAlertsButton({super.key, this.onOpenProducts});

  /// Opens the Products (inventory) tab; the panel's "Open Products"
  /// button is hidden when null.
  final VoidCallback? onOpenProducts;

  @override
  State<StockAlertsButton> createState() => _StockAlertsButtonState();
}

class _StockAlertsButtonState extends State<StockAlertsButton> {
  late int _count = StockAlerts.count();
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    // Sales, product edits and other tills all change stock.
    History.historyNotifier.addListener(_check);
    AppData.instance.remoteChanges.addListener(_check);
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _check());
  }

  @override
  void dispose() {
    _poll?.cancel();
    History.historyNotifier.removeListener(_check);
    AppData.instance.remoteChanges.removeListener(_check);
    super.dispose();
  }

  void _check() {
    final int now = StockAlerts.count();
    if (mounted && now != _count) setState(() => _count = now);
  }

  Future<void> _open() async {
    await showStockAlerts(context, onOpenProducts: widget.onOpenProducts);
    _check();
  }

  @override
  Widget build(BuildContext context) {
    final int count = _count;
    return IconButton(
      key: const Key('stock-alerts-button'),
      tooltip: count == 0
          ? 'Stock alerts'
          : 'Stock alerts: $count product${count == 1 ? '' : 's'}',
      onPressed: _open,
      icon: Badge(
        key: const Key('stock-alerts-badge'),
        isLabelVisible: count > 0,
        backgroundColor: context.pal.danger,
        label: Text(count > 99 ? '99+' : '$count'),
        child: Icon(
          count > 0 ? Icons.notifications : Icons.notifications_outlined,
        ),
      ),
    );
  }
}

/// The stock alerts panel: out-of-stock products first, then low stock,
/// or "All products are well stocked".
Future<void> showStockAlerts(
  BuildContext context, {
  VoidCallback? onOpenProducts,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      final p = ctx.pal;
      final List<Map> out = StockAlerts.outOfStock();
      final List<Map> low = StockAlerts.lowStock();
      final bool allGood = out.isEmpty && low.isEmpty;

      Widget heading(String text, Color color) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: color,
          ),
        ),
      );

      Widget row(Map product, {required bool isOut}) {
        final int left = StockAlerts.stockOf(product) ?? 0;
        return ListTile(
          key: Key('stock-alert-${product['barcode'] ?? product['name']}'),
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: Icon(
            isOut ? Icons.remove_shopping_cart_outlined : Icons.inventory_2,
            color: isOut ? p.danger : p.warning,
          ),
          title: Text(
            product['name']?.toString() ?? 'Product',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: StatusPill(
            isOut ? 'Out of stock' : '$left left',
            color: isOut ? p.danger : p.warning,
          ),
        );
      }

      return AlertDialog(
        key: const Key('stock-alerts-dialog'),
        title: const Text('Stock alerts'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SizedBox(
            width: double.maxFinite,
            child: allGood
                ? Row(
                    key: const Key('stock-alerts-empty'),
                    children: [
                      Icon(Icons.check_circle_outline, color: p.success),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text('All products are well stocked'),
                      ),
                    ],
                  )
                : ListView(
                    shrinkWrap: true,
                    children: [
                      if (out.isNotEmpty) ...[
                        heading('OUT OF STOCK (${out.length})', p.danger),
                        for (final Map m in out) row(m, isOut: true),
                      ],
                      if (low.isNotEmpty) ...[
                        heading(
                          'LOW STOCK (${low.length}) · '
                          '${StockAlerts.lowStockLimit} or fewer left',
                          p.warning,
                        ),
                        for (final Map m in low) row(m, isOut: false),
                      ],
                    ],
                  ),
          ),
        ),
        actions: [
          if (onOpenProducts != null && !allGood)
            TextButton.icon(
              key: const Key('stock-alerts-open-products'),
              onPressed: () {
                Navigator.of(ctx).pop();
                onOpenProducts();
              },
              icon: const Icon(Icons.inventory_2_outlined, size: 18),
              label: const Text('Open Products'),
            ),
          if (!allGood)
            TextButton.icon(
              key: const Key('stock-alerts-reorder'),
              onPressed: () {
                Navigator.of(ctx).pop();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const StockScreen()),
                );
              },
              icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
              label: const Text('Reorder list'),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      );
    },
  );
}
