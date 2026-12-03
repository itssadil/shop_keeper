import 'package:shopkeeper/utils/lists.dart';

/// Products that are out of stock or running low, for the app bar bell.
class StockAlerts {
  StockAlerts._();

  /// At or below this many units (and above 0) a product is "low stock"
  /// (the same limit the Products and Profile screens use).
  static const int lowStockLimit = 5;

  /// false on products that don't count units (e.g. sold by weight).
  static const String trackStockKey = 'trackStock';

  static int? _stockOf(dynamic p) {
    if (p is! Map || p['type'] == 'discount') return null;
    // Weighed / untracked items have no unit count.
    if (p[trackStockKey] == false) return null;
    final dynamic raw = p['stock'];
    if (raw is num) return raw.toInt();
    return int.tryParse(raw?.toString() ?? '');
  }

  static String _nameOf(Map p) => p['name']?.toString() ?? '';

  static List<Map> _sorted(Iterable<Map> items) => items.toList()
    ..sort(
      (a, b) => _nameOf(a).toLowerCase().compareTo(_nameOf(b).toLowerCase()),
    );

  /// Products with no stock left (0 or less), by name.
  static List<Map> outOfStock([List? products]) => _sorted(
    (products ?? Products.products).whereType<Map>().where((p) {
      final int? s = _stockOf(p);
      return s != null && s <= 0;
    }),
  );

  /// Products with 1 to [lowStockLimit] units left, fewest first.
  static List<Map> lowStock([List? products]) => _sorted(
    (products ?? Products.products).whereType<Map>().where((p) {
      final int? s = _stockOf(p);
      return s != null && s > 0 && s <= lowStockLimit;
    }),
  )..sort((a, b) => _stockOf(a)!.compareTo(_stockOf(b)!));

  /// How many products need attention (out of stock + low stock).
  static int count([List? products]) =>
      outOfStock(products).length + lowStock(products).length;

  /// Units left of [product] (null when it doesn't track stock).
  static int? stockOf(Map product) => _stockOf(product);
}
