import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/stock_alerts.dart';

/// What the stock on the shelves is worth, across every product. Only
/// products actually in stock count: products at 0 or below (or not
/// tracking stock) and discount rows add nothing.
///
/// * [retail]: at selling prices (price × units).
/// * [discounts]: the products' own discounts on those units (price ×
///   units off), members-only discounts left out.
/// * [cost]: at cost prices (`ogPrice` × units); products with no cost
///   price add 0.
@immutable
class StockValue {
  const StockValue({
    required this.retail,
    required this.cost,
    required this.units,
    required this.products,
    required this.uncosted,
    this.discounts = 0,
  });

  final double retail;
  final double cost;
  final double discounts;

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
    double retail = 0, cost = 0, discounts = 0;
    int units = 0, products = 0, uncosted = 0;
    for (final dynamic p in list ?? Products.products) {
      if (p is! Map || ProductPricingHelper.isDiscountRow(p)) continue;
      final int stock = StockAlerts.stockOf(p) ?? 0;
      if (stock <= 0) continue;
      final double price = _amount(p['price']);
      final double unitCost = _amount(p['ogPrice']);
      units += stock;
      products++;
      if (price > 0) {
        retail += price * stock;
        if (p['membersOnly'] != true) {
          discounts += ProductPricingHelper.unitDiscount(p, price) * stock;
        }
      }
      if (unitCost > 0) {
        cost += unitCost * stock;
      } else {
        uncosted++;
      }
    }
    return StockValue(
      retail: ProductPricingHelper.roundMoney(retail),
      cost: ProductPricingHelper.roundMoney(cost),
      discounts: ProductPricingHelper.roundMoney(discounts),
      units: units,
      products: products,
      uncosted: uncosted,
    );
  }

  /// A price field as a number; blank, text or NaN count as 0.
  static double _amount(dynamic raw) {
    final double v = ProductPricingHelper.toDouble(raw);
    return v.isFinite ? v : 0;
  }

  /// [amount] in the store currency: "£1234.50", "-£5.00" (never "NaN" or
  /// "-£0.00").
  static String money(double amount) {
    final String text = (amount.isFinite ? amount.abs() : 0).toStringAsFixed(2);
    final bool negative = amount < 0 && amount.isFinite && text != '0.00';
    return '${negative ? '-' : ''}${Currencies.selectedSymbol}$text';
  }

  /// "1 unit", "14 units".
  static String count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';
}

/// Products screen: the total cost of the stock (cost price × units),
/// with the units and products under it. Tap it for the full breakdown.
/// [compact] (a phone, three cards in a row) drops the icons, tightens the
/// padding and puts units and products on a line each. Scales down rather
/// than overflowing.
class StockValueCard extends StatelessWidget {
  const StockValueCard({super.key, required this.value, this.compact = false});

  final StockValue value;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final String detail =
        '${StockValue.count(value.units, 'unit')}${compact ? '\n' : ' · '}'
        '${StockValue.count(value.products, 'product')}';
    final Widget text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Total cost',
          maxLines: compact ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: p.textMuted, fontSize: compact ? 11 : 12),
        ),
        SizedBox(height: compact ? 4 : 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            StockValue.money(value.cost),
            key: const Key('stock-value-cost'),
            maxLines: 1,
            style: TextStyle(
              color: p.textPrimary,
              fontSize: compact ? 16 : 18,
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
          style: TextStyle(color: p.textMuted, fontSize: compact ? 10 : 11.5),
        ),
      ],
    );
    return Semantics(
      button: true,
      hint: 'Shows the stock breakdown',
      child: SurfaceCard(
        key: const Key('stock-value'),
        padding: EdgeInsets.all(compact ? 10 : 16),
        onTap: () => showStockBreakdown(context, value),
        child: compact
            ? text
            : Row(
                children: [
                  Icon(Icons.inventory_2_outlined, size: 22, color: p.primary),
                  const SizedBox(width: 12),
                  Expanded(child: text),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: p.textMuted,
                  ),
                ],
              ),
      ),
    );
  }
}

/// The stock breakdown sheet: units, products, total cost, total
/// selling price and the product discounts (members-only ones left out).
Future<void> showStockBreakdown(BuildContext context, StockValue value) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => StockBreakdown(value: value),
  );
}

class StockBreakdown extends StatelessWidget {
  const StockBreakdown({super.key, required this.value});

  final StockValue value;

  /// Row key suffix, label and value, in the order shown.
  static List<(String, String, String)> rows(StockValue v) => [
    ('units', 'Total units', '${v.units}'),
    ('products', 'Total products', '${v.products}'),
    ('cost', 'Total cost', StockValue.money(v.cost)),
    ('selling-price', 'Total selling price', StockValue.money(v.retail)),
    (
      'discounts',
      'Total discounts price (excluding membership)',
      StockValue.money(v.discounts),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    return SafeArea(
      child: SingleChildScrollView(
        key: const Key('stock-breakdown'),
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Stock breakdown',
              style: TextStyle(
                color: p.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Products in stock, across every category.',
              style: TextStyle(color: p.textMuted, fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            for (final (String key, String label, String shown) in rows(value))
              Container(
                key: Key('stock-breakdown-$key'),
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: p.border)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      flex: 3,
                      child: Text(
                        label,
                        style: TextStyle(color: p.textMuted, fontSize: 14),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            shown,
                            key: Key('stock-breakdown-$key-value'),
                            maxLines: 1,
                            style: TextStyle(
                              color: p.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
