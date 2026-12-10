import 'package:flutter/material.dart';
import 'package:shopkeeper/products/catalog_widgets.dart';
import 'package:shopkeeper/products/product_discount.dart';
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

/// The grid of quick keys on the till. With none: nothing, or with
/// [emptyHint] a short note on how to add them (the wide till's catalogue
/// side would otherwise be blank).
class QuickKeyGrid extends StatelessWidget {
  const QuickKeyGrid({super.key, required this.onTap, this.emptyHint = false});

  /// A key was tapped (the till adds the product with its usual rules).
  final void Function(Map product) onTap;

  final bool emptyHint;

  /// Each key's height: room for the photo and two lines of name and price.
  static const double tileHeight = 100;

  /// Over each key's photo: light at the top (the photo shows), dark from
  /// the middle down where the name sits, so white text keeps WCAG AA
  /// contrast even over a white photo.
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

  /// The price pill: near-opaque white with near-black text, so it reads
  /// the same over any photo.
  static const Color pricePillColor = Color(0xF7FFFFFF);
  static const Color pricePillTextColor = Color(0xFF111827);

  /// The key's 1px inner edge.
  static const Color innerEdgeColor = Color(0x33FFFFFF);

  @override
  Widget build(BuildContext context) {
    final List<Map> keys = QuickKeys.products();
    if (keys.isEmpty) {
      return emptyHint ? const _NoQuickKeys() : const SizedBox.shrink();
    }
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

/// No quick keys yet: where to add them.
class _NoQuickKeys extends StatelessWidget {
  const _NoQuickKeys();

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Container(
        key: const Key('quick-keys-empty'),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.border),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: p.primarySoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.grid_view_rounded, color: p.primary),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'No quick keys yet',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'In Products, edit an item and turn on "Quick key on the '
                    'till" to sell it here with one tap.',
                    style: TextStyle(fontSize: 12.5, color: p.textMuted),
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

/// One quick key: the product photo (or the placeholder) fills the tile,
/// with a dark scrim along the bottom so the white name reads over any
/// photo; the price floats in a white pill at the top-right.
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
    final ProductDiscount deal = ProductDiscount.of(product);
    // A members-only discount: its member price ("Ⓜ £4.00").
    final ProductDiscount? member = memberOffer(product);
    String money(double v) => '$currency${v.toStringAsFixed(2)}';
    Widget photo = ProductThumbnail.background(
      key: Key('quick-key-thumbnail-$code'),
      product: product,
    );
    if (out) {
      // Sold out: the photo greyed and faded, the label in red.
      photo = ColorFiltered(
        colorFilter: CatalogCard.soldOutFilter(0.55),
        child: photo,
      );
    }
    return Material(
      key: Key('quick-key-tile-$code'),
      color: out ? p.surfaceAlt : p.primarySoft,
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: Clip.antiAlias,
      // Soft lift so the keys feel like buttons.
      elevation: 2,
      shadowColor: Colors.black.withValues(alpha: 0.35),
      child: Stack(
        fit: StackFit.expand,
        children: [
          photo,
          DecoratedBox(
            key: Key('quick-key-scrim-$code'),
            decoration: const BoxDecoration(gradient: QuickKeyGrid.scrim),
          ),
          // The name, bold white along the bottom-left.
          Positioned(
            left: 8,
            right: 8,
            bottom: 7,
            child: Text(
              '${product['name']}',
              key: Key('quick-key-name-$code'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.left,
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.2,
                fontWeight: FontWeight.w800,
                color: Colors.white,
                shadows: _textShadow,
              ),
            ),
          ),
          // Top-right: the price (or "Out of stock") as a floating pill;
          // when discounted, the new price over the old one struck through,
          // with the discount badge just under the pill. Both scale down
          // rather than spill off a narrow key.
          Positioned(
            top: 6,
            left: 6,
            right: 6,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.topRight,
                  child: out
                      ? _pill(
                          key: Key('quick-key-out-$code'),
                          text: 'Out of stock',
                          background: p.danger,
                          foreground: Colors.white,
                        )
                      : _pill(
                          key: Key('quick-key-price-$code'),
                          text: money(deal.finalPrice),
                          struck: deal.applies ? money(deal.price) : null,
                          struckKey: Key('quick-key-was-$code'),
                          // A member on the sale: the price is theirs.
                          memberKey: member != null && deal.membersOnly
                              ? Key('quick-key-member-$code')
                              : null,
                          background: QuickKeyGrid.pricePillColor,
                          foreground: QuickKeyGrid.pricePillTextColor,
                        ),
                ),
                // No member yet: the till price is the regular one, the
                // member price in its own pill under it.
                if (!out && member != null && !deal.membersOnly) ...[
                  const SizedBox(height: 3),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topRight,
                    child: _pill(
                      key: Key('quick-key-member-price-$code'),
                      text: money(member.finalPrice),
                      memberKey: Key('quick-key-member-$code'),
                      background: QuickKeyGrid.pricePillColor,
                      foreground: QuickKeyGrid.pricePillTextColor,
                    ),
                  ),
                ],
                if (!out && deal.applies) ...[
                  const SizedBox(height: 3),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topRight,
                    child: DiscountBadge(
                      key: Key('quick-key-discount-$code'),
                      text: deal.badge!,
                      fontSize: 10,
                    ),
                  ),
                ],
              ],
            ),
          ),
          // A 1px translucent inner edge, crisp over any photo.
          IgnorePointer(
            child: DecoratedBox(
              key: Key('quick-key-edge-$code'),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(color: QuickKeyGrid.innerEdgeColor),
              ),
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

  static const double radius = 12;

  /// A floating pill; with [struck], the original price struck through
  /// under [text] (the discounted price); with [memberKey], an "M" badge
  /// before [text] (a member price).
  static Widget _pill({
    required Key key,
    required String text,
    required Color background,
    required Color foreground,
    String? struck,
    Key? struckKey,
    Key? memberKey,
  }) {
    final Widget label = Text(
      text,
      maxLines: 1,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w800,
        color: foreground,
      ),
    );
    final Widget main = memberKey == null
        ? label
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MemberBadge(key: memberKey, size: 12),
              const SizedBox(width: 3),
              label,
            ],
          );
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: struck == null
          ? main
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                main,
                Text(
                  struck,
                  key: struckKey,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 9.5,
                    height: 1.1,
                    fontWeight: FontWeight.w600,
                    color: foreground.withValues(alpha: 0.7),
                    decoration: TextDecoration.lineThrough,
                    decorationColor: foreground.withValues(alpha: 0.7),
                  ),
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
