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

  /// Each key's height: room for the photo and two lines of name and price.
  static const double tileHeight = 100;

  /// Over each key's photo: light at the top (the photo shows), dark from
  /// the middle down where the name and price sit, so white text keeps
  /// WCAG AA contrast even over a white photo.
  static const LinearGradient scrim = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: [0, 0.25, 0.5, 1],
    colors: [
      Color(0x0D000000),
      Color(0x40000000),
      Color(0xA6000000),
      Color(0xE6000000),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final List<Map> keys = QuickKeys.products();
    if (keys.isEmpty) return const SizedBox.shrink();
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
                _QuickKeyTile(
                  product: product,
                  currency: cur,
                  onTap: () => onTap(product),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// One quick key: the product photo (or the placeholder) fills the tile,
/// with a dark scrim along the bottom so the white name and price read
/// over any photo, light, dark or busy.
class _QuickKeyTile extends StatelessWidget {
  const _QuickKeyTile({
    required this.product,
    required this.currency,
    required this.onTap,
  });

  final Map product;
  final String currency;
  final VoidCallback onTap;

  static const List<Shadow> _textShadow = [
    Shadow(color: Color(0xCC000000), blurRadius: 3, offset: Offset(0, 1)),
  ];

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String code = '${product['barcode']}';
    final int? stock = StockAlerts.stockOf(product);
    final bool out = stock != null && stock <= 0;
    Widget photo = ProductThumbnail.background(
      key: Key('quick-key-thumbnail-$code'),
      product: product,
    );
    if (out) {
      // Sold out: the photo greyed and faded, the label in red.
      photo = Opacity(
        opacity: 0.55,
        child: ColorFiltered(
          colorFilter: const ColorFilter.matrix([
            0.2126, 0.7152, 0.0722, 0, 0, //
            0.2126, 0.7152, 0.0722, 0, 0, //
            0.2126, 0.7152, 0.0722, 0, 0, //
            0, 0, 0, 1, 0, //
          ]),
          child: photo,
        ),
      );
    }
    return Material(
      key: Key('quick-key-tile-$code'),
      color: out ? p.surfaceAlt : p.primarySoft,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          photo,
          DecoratedBox(
            key: Key('quick-key-scrim-$code'),
            decoration: const BoxDecoration(gradient: QuickKeyGrid.scrim),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  '${product['name']}',
                  key: Key('quick-key-name-$code'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.2,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    shadows: _textShadow,
                  ),
                ),
                const SizedBox(height: 2),
                if (out)
                  Container(
                    key: Key('quick-key-out-$code'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: p.danger,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      'Out of stock',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  )
                else
                  Text(
                    '$currency${ProductPricingHelper.toDouble(product['price']).toStringAsFixed(2)}',
                    key: Key('quick-key-price-$code'),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      shadows: _textShadow,
                    ),
                  ),
              ],
            ),
          ),
          // On top, so the tap ripple shows over the photo.
          Material(
            type: MaterialType.transparency,
            child: InkWell(key: Key('quick-key-$code'), onTap: onTap),
          ),
        ],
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
