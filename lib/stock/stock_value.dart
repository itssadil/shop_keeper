import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/stock_alerts.dart';

/// What the stock on the shelves is worth, across every product:
/// [retail] at selling prices (price × units) and [cost] at cost prices
/// (`ogPrice` × units). Only units actually in stock count: products at 0
/// or below (or not tracking stock) and discount rows add nothing.
@immutable
class StockValue {
  const StockValue({
    required this.retail,
    required this.cost,
    required this.units,
    required this.products,
    required this.uncosted,
  });

  final double retail;
  final double cost;

  /// Units in stock, and how many products they belong to.
  final int units;
  final int products;

  /// Products in stock with no cost price: [cost] leaves them out.
  final int uncosted;

  static const StockValue zero = StockValue(
    retail: 0,
    cost: 0,
    units: 0,
    products: 0,
    uncosted: 0,
  );

  static StockValue of([List? list]) {
    double retail = 0, cost = 0;
    int units = 0, products = 0, uncosted = 0;
    for (final dynamic p in list ?? Products.products) {
      if (p is! Map || ProductPricingHelper.isDiscountRow(p)) continue;
      final int stock = StockAlerts.stockOf(p) ?? 0;
      if (stock <= 0) continue;
      final double price = ProductPricingHelper.toDouble(p['price']);
      final double unitCost = ProductPricingHelper.toDouble(p['ogPrice']);
      units += stock;
      products++;
      if (price > 0) retail += price * stock;
      if (unitCost > 0) {
        cost += unitCost * stock;
      } else {
        uncosted++;
      }
    }
    return StockValue(
      retail: ProductPricingHelper.roundMoney(retail),
      cost: ProductPricingHelper.roundMoney(cost),
      units: units,
      products: products,
      uncosted: uncosted,
    );
  }

  /// [amount] in the store currency: "£1234.50".
  static String money(double amount) =>
      '${Currencies.selectedSymbol}${amount.toStringAsFixed(2)}';
}

/// Products screen: "Stock value £1234.50", and under it the value at cost
/// and the units it covers. Scales down rather than overflowing a phone.
class StockValueCard extends StatelessWidget {
  const StockValueCard({super.key, required this.value});

  final StockValue value;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final String detail = [
      if (value.products > 0 && value.uncosted < value.products)
        'At cost ${StockValue.money(value.cost)}',
      '${value.units} unit${value.units == 1 ? '' : 's'} · '
          '${value.products} product${value.products == 1 ? '' : 's'}',
      if (value.uncosted > 0 && value.uncosted < value.products)
        '${value.uncosted} without a cost price',
    ].join('  ·  ');
    return SurfaceCard(
      key: const Key('stock-value'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(Icons.inventory_2_outlined, size: 22, color: p.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Stock value (selling price)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.textMuted, fontSize: 12),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    StockValue.money(value.retail),
                    key: const Key('stock-value-retail'),
                    maxLines: 1,
                    style: TextStyle(
                      color: p.textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  key: const Key('stock-value-detail'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.textMuted, fontSize: 11.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
