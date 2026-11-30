import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// One planned stock change. [delta] is positive when units go back on the
/// shelf (refund, void, the old item in a replacement) and negative when they
/// leave it (checkout, the new item in a replacement).
class StockMove {
  const StockMove(this.item, this.delta);

  /// A sale line or product map; matched to [Products.products] by barcode,
  /// then by a unique name.
  final Map item;
  final int delta;

  @override
  String toString() => 'StockMove(${item['name']}, $delta)';
}

/// Single place where product stock is looked up and changed, so checkout,
/// refunds, replacements and voids all match products the same way.
class StockHelper {
  StockHelper._();

  static String _norm(dynamic v) => (v?.toString() ?? '').trim().toLowerCase();

  /// Index of [item] in [products] (default [Products.products]), or -1.
  ///
  /// Barcode wins. A name is only used when the barcode is missing or no
  /// longer exists, and only when exactly one product has that name, so two
  /// products with the same name can never have the wrong stock changed.
  static int findProductIndex(dynamic item, {List? products}) {
    if (item is! Map) return -1;
    final List list = products ?? Products.products;

    final String barcode = _norm(item['barcode']);
    if (barcode.isNotEmpty) {
      final int byBarcode = list.indexWhere(
        (p) => p is Map && _norm(p['barcode']) == barcode,
      );
      if (byBarcode != -1) return byBarcode;
    }

    final String name = _norm(item['name']);
    if (name.isEmpty) return -1;
    int found = -1;
    for (int i = 0; i < list.length; i++) {
      final dynamic p = list[i];
      if (p is Map && _norm(p['name']) == name) {
        if (found != -1) return -1; // ambiguous name
        found = i;
      }
    }
    return found;
  }

  /// Finds a product by its exact (case-insensitive) name.
  static Map<String, dynamic>? findProductByName(String name) {
    final int idx = findProductIndex({'name': name});
    if (idx == -1 || Products.products[idx] is! Map) return null;
    return Map<String, dynamic>.from(Products.products[idx] as Map);
  }

  static int stockAt(int index, {List? products}) {
    final List list = products ?? Products.products;
    if (index < 0 || index >= list.length || list[index] is! Map) return 0;
    return ProductPricingHelper.toInt((list[index] as Map)['stock'], 0);
  }

  /// Sums moves per product. Moves that match no product are dropped.
  static Map<int, int> netByProduct(Iterable<StockMove> moves, {List? products}) {
    final Map<int, int> net = {};
    for (final StockMove move in moves) {
      if (move.delta == 0) continue;
      if (ProductPricingHelper.isDiscountRow(move.item)) continue;
      final int idx = findProductIndex(move.item, products: products);
      if (idx == -1) continue;
      net[idx] = (net[idx] ?? 0) + move.delta;
    }
    return net;
  }

  /// Human readable problems for moves that would take stock below zero.
  /// An empty list means the moves are safe to [apply].
  static List<String> shortages(Iterable<StockMove> moves, {List? products}) {
    final List list = products ?? Products.products;
    final List<String> problems = [];
    netByProduct(moves, products: list).forEach((idx, delta) {
      final int stock = stockAt(idx, products: list);
      if (stock + delta < 0) {
        final String name = (list[idx] as Map)['name']?.toString() ?? 'Item';
        problems.add('$name (only $stock in stock, needs ${-delta})');
      }
    });
    return problems;
  }

  /// Applies the moves, netted per product, never letting stock drop below 0.
  static void apply(Iterable<StockMove> moves, {List? products}) {
    final List list = products ?? Products.products;
    netByProduct(moves, products: list).forEach((idx, delta) {
      final Map<String, dynamic> updated =
          Map<String, dynamic>.from(list[idx] as Map);
      final int current = ProductPricingHelper.toInt(updated['stock'], 0);
      final int next = current + delta;
      updated['stock'] = next < 0 ? 0 : next;
      list[idx] = updated;
    });
  }

  /// Moves that put every product line in [items] back on the shelf.
  static List<StockMove> restoreMoves(List items) => [
    for (final raw in items)
      if (raw is Map && !ProductPricingHelper.isDiscountRow(raw))
        StockMove(raw, ProductPricingHelper.safeQuantity(raw)),
  ];

  /// Moves that take every product line in [items] off the shelf.
  static List<StockMove> deductMoves(List items) => [
    for (final raw in items)
      if (raw is Map && !ProductPricingHelper.isDiscountRow(raw))
        StockMove(raw, -ProductPricingHelper.safeQuantity(raw)),
  ];
}
