import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// One tender on a sale: how much was paid with which method.
class TenderPart {
  const TenderPart(this.method, this.amount);

  final String method;
  final double amount;

  Map<String, dynamic> toJson() => {
    'method': method,
    'amount': ProductPricingHelper.roundMoney(amount),
  };

  static TenderPart? fromJson(dynamic json) {
    if (json is! Map) return null;
    final String method = json['method']?.toString().trim() ?? '';
    final double amount = ProductPricingHelper.toDouble(json['amount']);
    if (method.isEmpty || amount <= 0) return null;
    return TenderPart(method, amount);
  }

  @override
  String toString() => 'TenderPart($method, $amount)';
}

/// Split tenders: a sale paid with several methods keeps them in
/// `payments` ([{method, amount}], summing to what was paid at checkout);
/// `paymentMethod` then reads like "Cash + Card". Sales with one method
/// have no list and still work everywhere.
class SalePayments {
  SalePayments._();

  static const String key = 'payments';

  /// Set on older refund history entries that were not paid back the way
  /// the sale was paid (they went to store credit, which the app no longer
  /// offers). Still read so past cash books and reports stay right.
  static const String refundMethodKey = 'refundMethod';

  static const double _cent = 0.005;

  /// "Cash + Card".
  static String label(List<TenderPart> parts) {
    final List<String> names = [];
    for (final TenderPart p in parts) {
      if (!names.contains(p.method)) names.add(p.method);
    }
    return names.join(' + ');
  }

  /// What was paid at checkout.
  static double paidOf(Map sale) => ProductPricingHelper.toDouble(
    sale['originalGrandTotal'] ?? sale['grandTotal'],
  );

  /// The tenders of [sale] at checkout. Sales without a (valid) list are
  /// one tender of their `paymentMethod` (Cash when none).
  static List<TenderPart> of(Map sale) {
    final dynamic raw = sale[key];
    if (raw is List) {
      final List<TenderPart> parts = [
        for (final dynamic j in raw) ?TenderPart.fromJson(j),
      ];
      if (parts.isNotEmpty) return parts;
    }
    final String m = sale['paymentMethod']?.toString().trim() ?? '';
    return [TenderPart(m.isEmpty ? 'Cash' : m, paidOf(sale))];
  }

  /// True when [sale] was paid with more than one tender.
  static bool isSplit(Map sale) => of(sale).length > 1;

  /// Shares [amount] (a refund, void or price difference) over the sale's
  /// tenders in proportion to what each paid. The last share takes the
  /// rounding so the shares add up to [amount] exactly.
  static List<TenderPart> share(Map sale, double amount) {
    final List<TenderPart> parts = of(sale);
    final double paid = parts.fold(0.0, (s, p) => s + p.amount);
    if (parts.length == 1 || paid.abs() < _cent) {
      return [TenderPart(parts.first.method, amount)];
    }
    final List<TenderPart> out = [];
    double given = 0;
    for (int i = 0; i < parts.length; i++) {
      final double v = i == parts.length - 1
          ? ProductPricingHelper.roundMoney(amount - given)
          : ProductPricingHelper.roundMoney(amount * parts[i].amount / paid);
      given += v;
      out.add(TenderPart(parts[i].method, v));
    }
    return out;
  }

  /// Checks a split before checkout: every part positive and the parts
  /// summing to [total] (to the cent). Returns a message, or null when OK.
  static String? validate(List<TenderPart> parts, double total) {
    if (parts.isEmpty) return 'Add at least one payment.';
    if (parts.any((p) => p.amount <= 0)) {
      return 'Every payment needs an amount above zero.';
    }
    final double sum = parts.fold(0.0, (s, p) => s + p.amount);
    final double left = ProductPricingHelper.roundMoney(total - sum);
    if (left > _cent) return 'Still to pay: ${left.toStringAsFixed(2)}';
    if (left < -_cent) {
      return 'Payments are ${(-left).toStringAsFixed(2)} over the total.';
    }
    return null;
  }

  /// Stores [parts] on [sale] (and the combined `paymentMethod` label).
  /// One tender keeps no list.
  static void write(Map<String, dynamic> sale, List<TenderPart> parts) {
    if (parts.length <= 1) {
      sale.remove(key);
      if (parts.isNotEmpty) sale['paymentMethod'] = parts.single.method;
      return;
    }
    sale[key] = [for (final TenderPart p in parts) p.toJson()];
    sale['paymentMethod'] = label(parts);
  }
}
