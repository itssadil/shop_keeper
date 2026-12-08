import 'package:flutter/material.dart';
import 'package:shopkeeper/products/product_image_widgets.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/stock_alerts.dart';

/// Quick keys: products the owner marks (Products → edit → "Quick key")
/// appear as big buttons on the till, for items without a barcode or sold
/// all the time (coffee, bread).
class QuickKeys {
  QuickKeys._();

  static const String key = 'quickKey';

  /// Buttons shown on the till.
  static const int max = 12;

  static bool isQuickKey(dynamic p) => p is Map && p[key] == true;

  static void set(Map<String, dynamic> product, bool on) {
    if (on) {
      product[key] = true;
    } else {
      product.remove(key);
    }
  }

  /// The quick-key products, by name (at most [max]).
  static List<Map> products([List? list]) {
    final List<Map> keys =
        (list ?? Products.products)
            .whereType<Map>()
            .where(
              (p) => isQuickKey(p) && !ProductPricingHelper.isDiscountRow(p),
            )
            .toList()
          ..sort(
            (a, b) => '${a['name']}'.toLowerCase().compareTo(
              '${b['name']}'.toLowerCase(),
            ),
          );
    return keys.take(max).toList();
  }
}

/// The grid of quick keys on the till. Hidden when there are none.
class QuickKeyGrid extends StatelessWidget {
  const QuickKeyGrid({super.key, required this.onTap});

  /// A key was tapped (the till adds the product with its usual rules).
  final void Function(Map product) onTap;

  /// The photo on each key.
  static const double thumbnailSize = 32;

  /// Each key's height: photo, up to two lines of name and the price.
  static const double tileHeight = 100;

  @override
  Widget build(BuildContext context) {
    final List<Map> keys = QuickKeys.products();
    if (keys.isEmpty) return const SizedBox.shrink();
    final p = context.pal;
    final String cur = Currencies.selectedSymbol;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: LayoutBuilder(
        builder: (context, c) {
          final int columns = c.maxWidth >= 700
              ? 6
              : c.maxWidth >= 480
              ? 4
              : 3;
          return GridView(
            key: const Key('quick-keys'),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            // A fixed height fits the photo, two lines of name and the price
            // on every width.
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              mainAxisExtent: tileHeight,
            ),
            children: [
              for (final Map product in keys)
                Builder(
                  builder: (context) {
                    final int? stock = StockAlerts.stockOf(product);
                    final bool out = stock != null && stock <= 0;
                    return Material(
                      color: out ? p.surfaceAlt : p.primarySoft,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        key: Key('quick-key-${product['barcode']}'),
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => onTap(product),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Opacity(
                                opacity: out ? 0.5 : 1,
                                child: ProductThumbnail(
                                  key: Key(
                                    'quick-key-thumbnail-${product['barcode']}',
                                  ),
                                  product: product,
                                  size: thumbnailSize,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${product['name']}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: out ? p.textMuted : p.textPrimary,
                                ),
                              ),
                              Text(
                                out
                                    ? 'Out of stock'
                                    : '$cur${ProductPricingHelper.toDouble(product['price']).toStringAsFixed(2)}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: out ? p.danger : p.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          );
        },
      ),
    );
  }
}

/// The "Quick key" switch for the product forms.
class ProductTillOptions extends StatelessWidget {
  const ProductTillOptions({
    super.key,
    required this.quickKey,
    required this.onQuickKeyChanged,
  });

  final bool quickKey;
  final ValueChanged<bool> onQuickKeyChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      key: const Key('quick-key'),
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: const Text('Quick key on the till'),
      subtitle: Text('A one-tap button on the till (up to ${QuickKeys.max}).'),
      value: quickKey,
      onChanged: onQuickKeyChanged,
    );
  }
}
