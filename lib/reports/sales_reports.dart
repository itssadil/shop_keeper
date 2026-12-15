import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/sales_filter.dart';

/// What one sale, or several added up, earned. The only place profit is
/// worked out, so every screen shows the same figure for the same sales.
class SaleFigures {
  const SaleFigures({this.revenue = 0, this.tax = 0, this.cost = 0});

  /// [sale]'s figures; all 0 when it was voided or fully refunded.
  factory SaleFigures.of(Map sale) {
    if (!SalesReport.counts(sale)) return const SaleFigures();
    double cost = 0;
    for (final dynamic line in SalesReport.itemsOf(sale)) {
      if (line is! Map || ProductPricingHelper.isDiscountRow(line)) continue;
      final int qty = ProductPricingHelper.safeQuantity(line);
      if (qty > 0) cost += SalesReport.unitCostOf(line) * qty;
    }
    return SaleFigures(
      revenue: SalesReport._finite(SalesReport.totalOf(sale)),
      tax: SalesReport._finite(sale['tax']),
      cost: cost,
    );
  }

  /// What customers paid, tax included.
  final double revenue;

  /// The tax in it: owed to the tax office, never profit.
  final double tax;
  final double cost;

  double get revenueExTax => revenue - tax;
  double get profit => revenueExTax - cost;

  SaleFigures operator +(SaleFigures o) => SaleFigures(
    revenue: revenue + o.revenue,
    tax: tax + o.tax,
    cost: cost + o.cost,
  );
}

/// One product's sales over a report's period.
class ProductStats {
  ProductStats(this.key, this.name, this.barcode);

  /// Barcode (lower case), or the name for products without one.
  final String key;
  final String name;
  final String barcode;

  /// Units sold.
  int qty = 0;

  /// What customers paid, tax included.
  double revenue = 0;
  double tax = 0;

  /// Cost of the units sold (the line's cost price at the time of sale).
  double cost = 0;

  /// Sales the product appeared on.
  int saleCount = 0;

  double get revenueExTax => revenue - tax;
  double get profit => revenueExTax - cost;

  /// Gross margin on the ex-tax price (0 when nothing was earned).
  double get marginPercent =>
      revenueExTax.abs() < 0.005 ? 0 : profit / revenueExTax * 100;
}

/// A catalogue product that sold little or nothing over the period.
class SlowMover {
  const SlowMover({
    required this.name,
    required this.barcode,
    required this.qty,
    required this.stock,
    this.lastSoldAt,
  });
  final String name;
  final String barcode;
  final int qty;

  /// Units on the shelf (null when the product doesn't track stock).
  final int? stock;

  /// Last time it sold (any time, not only in the period).
  final DateTime? lastSoldAt;
}

/// Sales analytics over a period, from the sales history.
///
/// * Voided and fully refunded sales are left out; partly refunded and
///   exchanged sales count what the customer kept (their lines are kept net).
/// * Revenue is what was paid, tax included; ex-tax figures take the tax
///   out whether prices included it or had it added.
/// * Profit = revenue ex tax − cost price of the units sold.
class SalesReport {
  SalesReport({required this.from, required this.to});

  final DateTime from;
  final DateTime to;

  int saleCount = 0;
  SaleFigures figures = const SaleFigures();

  final Map<String, ProductStats> _products = {};

  /// Revenue and sale counts by hour of day (0–23).
  final List<double> revenueByHour = List<double>.filled(24, 0);
  final List<int> salesByHour = List<int>.filled(24, 0);

  /// Revenue and sale counts by weekday (index 0 = Monday).
  final List<double> revenueByWeekday = List<double>.filled(7, 0);
  final List<int> salesByWeekday = List<int>.filled(7, 0);

  /// Last sale time per product key, over the whole history.
  final Map<String, DateTime> _lastSold = {};

  static const List<String> weekdayNames = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  double get revenue => figures.revenue;
  double get tax => figures.tax;
  double get cost => figures.cost;
  double get revenueExTax => figures.revenueExTax;
  double get profit => figures.profit;
  double get averageSale => saleCount == 0 ? 0 : revenue / saleCount;

  List<ProductStats> get products => _products.values.toList();

  /// Most units sold first (revenue breaks ties).
  List<ProductStats> bestByQty([int limit = 10]) =>
      (products..sort((a, b) {
            final int c = b.qty.compareTo(a.qty);
            return c != 0 ? c : b.revenue.compareTo(a.revenue);
          }))
          .take(limit)
          .toList();

  /// Most revenue first.
  List<ProductStats> bestByRevenue([int limit = 10]) =>
      (products..sort((a, b) => b.revenue.compareTo(a.revenue)))
          .take(limit)
          .toList();

  /// Every product sold, most profit first.
  List<ProductStats> profitByProduct() =>
      products..sort((a, b) => b.profit.compareTo(a.profit));

  /// The busiest hour (null with no sales).
  int? get peakHour {
    int? best;
    for (int h = 0; h < 24; h++) {
      if (salesByHour[h] > 0 &&
          (best == null || revenueByHour[h] > revenueByHour[best])) {
        best = h;
      }
    }
    return best;
  }

  int? get peakWeekday {
    int? best;
    for (int d = 0; d < 7; d++) {
      if (salesByWeekday[d] > 0 &&
          (best == null || revenueByWeekday[d] > revenueByWeekday[best])) {
        best = d;
      }
    }
    return best;
  }

  /// Catalogue products that sold at most [maxQty] units in the period,
  /// fewest first (then the most stock on the shelf first).
  List<SlowMover> slowMovers(List catalogue, {int maxQty = 1}) {
    final List<SlowMover> out = [];
    for (final dynamic p in catalogue) {
      if (p is! Map || ProductPricingHelper.isDiscountRow(p)) continue;
      final String key = keyOf(p);
      if (key.isEmpty) continue;
      final int qty = _products[key]?.qty ?? 0;
      if (qty > maxQty) continue;
      final dynamic s = p['stock'];
      out.add(
        SlowMover(
          name: '${p['name'] ?? ''}',
          barcode: '${p['barcode'] ?? ''}',
          qty: qty,
          stock: s is! num ? null : s.toInt(),
          lastSoldAt: _lastSold[key],
        ),
      );
    }
    out.sort((a, b) {
      final int c = a.qty.compareTo(b.qty);
      return c != 0 ? c : (b.stock ?? 0).compareTo(a.stock ?? 0);
    });
    return out;
  }

  static String keyOf(Map line) {
    final String code = '${line['barcode'] ?? ''}'.trim().toLowerCase();
    if (code.isNotEmpty) return code;
    return '${line['name'] ?? ''}'.trim().toLowerCase();
  }

  static DateTime? soldAtOf(Map sale) => SalesFilter.saleDate(sale);

  /// The sale's lines and what was paid, also from older records.
  static List itemsOf(Map sale) {
    final dynamic items = sale['items'] ?? sale['products'] ?? sale['cart'];
    return items is List ? items : const [];
  }

  static dynamic totalOf(Map sale) =>
      sale['grandTotal'] ??
      sale['total'] ??
      sale['amount'] ??
      sale['totalAmount'];

  /// True when [sale] still counts as takings (not voided or fully
  /// refunded).
  static bool counts(Map sale) =>
      sale['isVoided'] != true &&
      sale['isRefunded'] != true &&
      !const {'void', 'voided', 'refund', 'refunded'}.contains(
        '${sale['status'] ?? sale['paymentStatus'] ?? ''}'.toLowerCase(),
      );

  /// A sold line's cost price: the one saved with the sale or, for a line
  /// without one, the product's cost price today.
  static double unitCostOf(Map line) {
    final dynamic saved = line['ogPrice'] ?? line['costPrice'] ?? line['cost'];
    if (saved != null) return _finite(saved);
    final String code = '${line['barcode'] ?? ''}'.trim().toLowerCase();
    final String name = '${line['name'] ?? ''}'.trim().toLowerCase();
    Map? byName;
    for (final dynamic p in Products.products) {
      if (p is! Map) continue;
      if (code.isNotEmpty &&
          '${p['barcode'] ?? ''}'.trim().toLowerCase() == code) {
        return _finite(p['ogPrice']);
      }
      if (name.isNotEmpty &&
          '${p['name'] ?? ''}'.trim().toLowerCase() == name) {
        byName ??= p;
      }
    }
    return _finite(byName?['ogPrice']);
  }

  /// A saved amount; blank, text or NaN count as 0.
  static double _finite(dynamic raw) {
    final double v = ProductPricingHelper.toDouble(raw);
    return v.isFinite ? v : 0;
  }

  /// Builds the report for sales completed between [from] and [to].
  static SalesReport build({
    required List sales,
    required DateTime from,
    required DateTime to,
  }) {
    final SalesReport r = SalesReport(from: from, to: to);
    for (final dynamic raw in sales) {
      if (raw is! Map || !counts(raw)) continue;
      final DateTime? at = soldAtOf(raw);
      if (at == null) continue;
      final List<Map<String, dynamic>> lines =
          ProductPricingHelper.withPaidAmounts(
            itemsOf(raw),
            grandTotal: ProductPricingHelper.toDouble(totalOf(raw)),
            tax: ProductPricingHelper.toDouble(raw['tax']),
          );
      for (final Map<String, dynamic> line in lines) {
        if (ProductPricingHelper.isDiscountRow(line)) continue;
        final String key = keyOf(line);
        final DateTime? last = r._lastSold[key];
        if (key.isNotEmpty && (last == null || at.isAfter(last))) {
          r._lastSold[key] = at;
        }
      }
      if (at.isBefore(from) || at.isAfter(to)) continue;

      final SaleFigures figures = SaleFigures.of(raw);
      final double paid = figures.revenue;
      r.saleCount++;
      r.figures += figures;
      r.revenueByHour[at.hour] += paid;
      r.salesByHour[at.hour]++;
      r.revenueByWeekday[at.weekday - 1] += paid;
      r.salesByWeekday[at.weekday - 1]++;

      for (final Map<String, dynamic> line in lines) {
        if (ProductPricingHelper.isDiscountRow(line)) continue;
        final String key = keyOf(line);
        if (key.isEmpty) continue;
        final int qty = ProductPricingHelper.safeQuantity(line);
        if (qty <= 0) continue;
        final ProductStats s = r._products.putIfAbsent(
          key,
          () => ProductStats(
            key,
            '${line['name'] ?? ''}',
            '${line['barcode'] ?? ''}',
          ),
        );
        s.qty += qty;
        s.saleCount++;
        s.revenue +=
            ProductPricingHelper.toDouble(
              line[ProductPricingHelper.paidUnitPriceKey],
            ) *
            qty;
        s.tax +=
            ProductPricingHelper.toDouble(
              line[ProductPricingHelper.paidUnitTaxKey],
            ) *
            qty;
        s.cost += unitCostOf(line) * qty;
      }
    }
    return r;
  }
}
