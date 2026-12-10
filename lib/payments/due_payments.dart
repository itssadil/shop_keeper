import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// Sales the customer pays for later ("Due Payment", on credit).
///
/// A due sale is an ordinary sale (stock is taken, it syncs like any sale)
/// whose payment method is [method] and which carries the customer's name,
/// optional phone and the amount owed. Paying it later saves a new revision
/// of the sale (sales are append-only in the store database) marked
/// [paid], with how and when it was paid. The sale keeps [method] as its
/// tender, so the shift of the sale shows the money as owed, and the
/// settlement counts as money received (in the paying method) in the shift
/// it was paid in.
class DuePayments {
  DuePayments._();

  /// The checkout option. Always offered; it is not one of the store's
  /// payment methods (it takes no money).
  static const String method = 'Due Payment';

  static const String statusKey = 'dueStatus';
  static const String due = 'due';
  static const String paid = 'paid';
  static const String nameKey = 'dueCustomerName';
  static const String phoneKey = 'dueCustomerPhone';
  static const String amountKey = 'dueAmount';
  static const String paidAtKey = 'duePaidAt';
  static const String paidMethodKey = 'duePaidMethod';
  static const String paidDeviceKey = 'duePaidDeviceId';
  static const String paidTillIdKey = 'duePaidTillId';
  static const String paidTillNameKey = 'duePaidTillName';

  static const int maxNameLength = 60;
  static const int maxPhoneLength = 20;

  /// Whether [name] is the Due Payment option (any case).
  static bool isMethod(String? name) =>
      (name ?? '').trim().toLowerCase() == method.toLowerCase();

  /// A sale taken as Due Payment (paid since or not).
  static bool isDueSale(Map sale) {
    final String s = sale[statusKey]?.toString() ?? '';
    return s == due || s == paid;
  }

  /// Still owed: due, not paid and not voided.
  static bool isOutstanding(Map sale) =>
      sale[statusKey]?.toString() == due && sale['isVoided'] != true;

  static bool isPaid(Map sale) => sale[statusKey]?.toString() == paid;

  static String customerName(Map sale) =>
      sale[nameKey]?.toString().trim() ?? '';

  static String customerPhone(Map sale) =>
      sale[phoneKey]?.toString().trim() ?? '';

  /// What the customer owes (the sale's total at checkout).
  static double amountOf(Map sale) => ProductPricingHelper.roundMoney(
    ProductPricingHelper.toDouble(
      sale[amountKey] ?? sale['originalGrandTotal'] ?? sale['grandTotal'],
    ),
  );

  static DateTime? paidAt(Map sale) {
    final dynamic raw = sale[paidAtKey];
    if (raw is DateTime) return raw;
    return DateTime.tryParse(raw?.toString() ?? '');
  }

  static String paidMethod(Map sale) =>
      sale[paidMethodKey]?.toString().trim() ?? '';

  /// A message when [name] can't be used, else null.
  static String? validateName(String? name) {
    final String n = (name ?? '').trim();
    if (n.isEmpty) return 'Enter the customer\'s name.';
    if (n.length > maxNameLength) {
      return 'Keep the name under $maxNameLength characters.';
    }
    return null;
  }

  /// Phone is optional; when given it must look like a phone number
  /// (digits with + - spaces or brackets, 5 to 15 digits).
  static String? validatePhone(String? phone) {
    final String p = (phone ?? '').trim();
    if (p.isEmpty) return null;
    if (p.length > maxPhoneLength || !RegExp(r'^\+?[0-9 ()\-]+$').hasMatch(p)) {
      return 'Enter a phone number with digits only (e.g. +8801712-345678).';
    }
    final int digits = p.replaceAll(RegExp(r'[^0-9]'), '').length;
    if (digits < 5 || digits > 15) return 'That phone number looks too short.';
    return null;
  }

  /// Marks a sale record being completed as Due Payment for [name]
  /// ([phone] optional). Nothing was tendered.
  static void stamp(
    Map<String, dynamic> sale, {
    required String name,
    String phone = '',
  }) {
    sale['paymentMethod'] = method;
    sale['amountTendered'] = 0.0;
    sale[statusKey] = due;
    sale[nameKey] = name.trim();
    if (phone.trim().isNotEmpty) {
      sale[phoneKey] = phone.trim();
    } else {
      sale.remove(phoneKey);
    }
    sale[amountKey] = ProductPricingHelper.roundMoney(
      ProductPricingHelper.toDouble(sale['grandTotal']),
    );
  }

  /// Every sale still owed, newest first.
  static List<Map<String, dynamic>> outstanding(List history) {
    final List<Map<String, dynamic>> out = [
      for (final dynamic s in history)
        if (s is Map<String, dynamic> && isOutstanding(s)) s,
    ];
    out.sort((a, b) => _soldAt(b).compareTo(_soldAt(a)));
    return out;
  }

  /// Total owed and how many sales.
  static ({double total, int count}) summary(List history) {
    final List<Map<String, dynamic>> list = outstanding(history);
    final double total = list.fold(0.0, (s, e) => s + amountOf(e));
    return (total: ProductPricingHelper.roundMoney(total), count: list.length);
  }

  /// A new revision of [sale], paid with [paidWith] at [at] on this till.
  /// Throws [StateError] when the sale isn't owed any more.
  static Map<String, dynamic> settled(
    Map sale, {
    required String paidWith,
    required DateTime at,
    String deviceId = '',
    String tillId = '',
    String tillName = '',
  }) {
    if (!isOutstanding(sale)) {
      throw StateError('This sale is not waiting for payment.');
    }
    if (paidWith.trim().isEmpty || isMethod(paidWith)) {
      throw ArgumentError('Choose how the customer paid.');
    }
    final Map<String, dynamic> next = Map<String, dynamic>.from(sale);
    next[statusKey] = paid;
    next[paidMethodKey] = paidWith.trim();
    next[paidAtKey] = at.toIso8601String();
    if (deviceId.isNotEmpty) next[paidDeviceKey] = deviceId;
    if (tillId.isNotEmpty) next[paidTillIdKey] = tillId;
    if (tillName.isNotEmpty) next[paidTillNameKey] = tillName;
    next['amountTendered'] = amountOf(sale);
    next['revision'] = SyncLogic.revisionOf(sale) + 1;
    if (deviceId.isNotEmpty) next['revisionDevice'] = deviceId;
    next['updatedAt'] = at.toIso8601String();
    return next;
  }

  /// [history] with [settledSale] in place of its earlier version (matched
  /// by id, else receipt number). Returns null when it isn't there.
  static List? replaceIn(List history, Map<String, dynamic> settledSale) {
    final int i = indexIn(history, settledSale);
    if (i == -1) return null;
    return List<dynamic>.from(history)..[i] = settledSale;
  }

  static int indexIn(List history, Map sale) {
    final String id = sale['id']?.toString() ?? '';
    final String receipt = sale['receiptNumber']?.toString() ?? '';
    return history.indexWhere(
      (s) =>
          s is Map &&
          ((id.isNotEmpty && s['id']?.toString() == id) ||
              (id.isEmpty &&
                  receipt.isNotEmpty &&
                  s['receiptNumber']?.toString() == receipt)),
    );
  }

  /// "2× Banana, 1× Mango" for the due list.
  static String itemsSummary(Map sale) {
    final List<String> parts = [];
    for (final dynamic raw in (sale['items'] as List?) ?? const []) {
      if (raw is! Map || ProductPricingHelper.isDiscountRow(raw)) continue;
      final String name = raw['name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      final int qty = ProductPricingHelper.toInt(raw['quantity'], 1);
      parts.add('$qty× $name');
    }
    return parts.join(', ');
  }

  static DateTime _soldAt(Map sale) {
    final dynamic raw = sale['completedAt'];
    if (raw is DateTime) return raw;
    return DateTime.tryParse(raw?.toString() ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0);
  }
}
