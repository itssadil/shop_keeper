import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/stock_alerts.dart';

/// Products sold by weight: the product's `price` is per kg and its cost
/// price (`ogPrice`) too. In the cart a weighed item is one line with
/// quantity 1, its `weightKg`, and `price` = price per kg × weight, so all
/// totals, tax, discounts and refunds work as for any other line. Weighing
/// the same product again adds to that line's weight.
///
/// Weighed products don't count units of stock ([StockAlerts.trackStockKey]
/// is false).
class WeighedItems {
  WeighedItems._();

  static const String unitKey = 'unit';
  static const String kg = 'kg';
  static const String weightKey = 'weightKg';
  static const String perKgKey = 'pricePerKg';
  static const String costPerKgKey = 'costPerKg';

  static const double maxKg = 1000;

  static bool isWeighed(dynamic p) => p is Map && p[unitKey] == kg;

  /// Turns a product into (or back from) a sold-by-weight product.
  static void setWeighed(Map<String, dynamic> product, bool weighed) {
    if (weighed) {
      product[unitKey] = kg;
      product[StockAlerts.trackStockKey] = false;
    } else {
      product.remove(unitKey);
      product.remove(StockAlerts.trackStockKey);
      product['stock'] = ProductPricingHelper.toInt(product['stock'], 0);
    }
  }

  /// Rounds to grams.
  static double roundKg(double v) => (v * 1000).roundToDouble() / 1000;

  /// Why [kgText] isn't a usable weight (null when it is).
  static String? problemWith(double? weight) {
    if (weight == null || weight <= 0) return 'Enter the weight in kg.';
    if (roundKg(weight) <= 0) return 'The weight is too small.';
    if (weight > maxKg) return 'The most is ${maxKg.toStringAsFixed(0)} kg.';
    return null;
  }

  static double perKgOf(Map line) => ProductPricingHelper.toDouble(
    line[perKgKey] ?? line['price'],
  );

  /// A cart line for [weight] kg of [product].
  static Map<String, dynamic> line(Map product, double weight) {
    final double w = roundKg(weight);
    final double perKg = perKgOf(product);
    final double costPerKg = ProductPricingHelper.toDouble(
      product[costPerKgKey] ?? product['ogPrice'],
    );
    return {
      ...Map<String, dynamic>.from(product),
      perKgKey: perKg,
      costPerKgKey: costPerKg,
      weightKey: w,
      'price': ProductPricingHelper.roundMoney(perKg * w),
      'ogPrice': ProductPricingHelper.roundMoney(costPerKg * w),
      'quantity': 1,
      'isSelected': true,
    };
  }

  /// Adds [weight] kg of [product] to the cart (onto its line if the
  /// product is already there). Returns the cart line.
  static Map<String, dynamic> addToCart(Map product, double weight) {
    final String code = '${product['barcode'] ?? ''}'.trim().toLowerCase();
    final int at = Cart.cart.indexWhere(
      (l) =>
          isWeighed(l) &&
          (l as Map)['isSelected'] == true &&
          '${l['barcode'] ?? ''}'.trim().toLowerCase() == code,
    );
    final double total =
        weight +
        (at == -1
            ? 0
            : ProductPricingHelper.toDouble((Cart.cart[at] as Map)[weightKey]));
    final Map<String, dynamic> next = line(product, total);
    if (at == -1) {
      Cart.cart.add(next);
    } else {
      Cart.cart[at] = next;
    }
    return next;
  }

  /// "0.450 kg @ £3.20/kg".
  static String describe(Map line) =>
      '${ProductPricingHelper.toDouble(line[weightKey]).toStringAsFixed(3)} kg'
      ' @ ${Currencies.selectedSymbol}${perKgOf(line).toStringAsFixed(2)}/kg';

  /// Asks for the weight of [product]; null when cancelled.
  static Future<double?> askWeight(BuildContext context, Map product) =>
      showDialog<double>(
        context: context,
        builder: (_) => WeightDialog(product: product),
      );
}

class WeightDialog extends StatefulWidget {
  const WeightDialog({super.key, required this.product});
  final Map product;

  @override
  State<WeightDialog> createState() => _WeightDialogState();
}

class _WeightDialogState extends State<WeightDialog> {
  final TextEditingController _kg = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _kg.dispose();
    super.dispose();
  }

  void _ok() {
    final double? w = double.tryParse(_kg.text.trim());
    final String? problem = WeighedItems.problemWith(w);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    Navigator.pop(context, WeighedItems.roundKg(w!));
  }

  @override
  Widget build(BuildContext context) {
    final double perKg = WeighedItems.perKgOf(widget.product);
    final double? w = double.tryParse(_kg.text.trim());
    final String cur = Currencies.selectedSymbol;
    return AlertDialog(
      key: const Key('weight-dialog'),
      title: Text('Weigh ${widget.product['name']}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$cur${perKg.toStringAsFixed(2)} per kg'),
          TextField(
            key: const Key('weight-kg'),
            controller: _kg,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
            decoration: const InputDecoration(
              labelText: 'Weight',
              suffixText: 'kg',
            ),
            onChanged: (_) => setState(() => _problem = null),
            onSubmitted: (_) => _ok(),
          ),
          const SizedBox(height: 6),
          Text(
            w == null || w <= 0
                ? ' '
                : 'Price: $cur'
                      '${ProductPricingHelper.roundMoney(perKg * WeighedItems.roundKg(w)).toStringAsFixed(2)}',
            key: const Key('weight-price'),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          if (_problem != null)
            Text(
              _problem!,
              key: const Key('weight-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('weight-confirm'),
          onPressed: _ok,
          child: const Text('Add'),
        ),
      ],
    );
  }
}
