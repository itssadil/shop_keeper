import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// The demo store: always built from the same original ("OG") data, so
/// every demo session starts identical and nothing carries over.
class DemoStore {
  DemoStore._({
    required this.profile,
    required this.products,
    required this.discounts,
    required this.sales,
  });

  static const String deviceId = 'demo';

  static const StoreProfile demoProfile = StoreProfile(
    name: 'Demo Corner Shop',
    receiptPrefix: 'DEMO',
    address: '1 Example Street',
    phone: '0100 000 0000',
    vatNumber: 'DEMO-VAT',
    returnDays: 30,
    taxPercent: 20,
    defaultDiscountPercent: 0,
    currencyCode: 'GBP',
    setupComplete: true,
    tills: [Till(id: 'demo-till', name: 'Demo till')],
  );

  final StoreProfile profile;
  final List products;
  final List discounts;
  final List<Map<String, dynamic>> sales;

  /// [products] and [discounts] are fresh copies of the original sample
  /// catalogue; sample sales are added so History, reports and refunds have
  /// something to show.
  static DemoStore build({
    required List products,
    required List discounts,
    DateTime? now,
  }) {
    final DateTime today = now ?? DateTime.now();
    final List<Map<String, dynamic>> sales = [];

    Map<String, dynamic>? find(String name) {
      for (final dynamic p in products) {
        if (p is Map && p['name'] == name) return Map<String, dynamic>.from(p);
      }
      return null;
    }

    void addSale(
      int number,
      DateTime at,
      List<(String, int)> lines,
      String method,
    ) {
      final List<Map<String, dynamic>> cart = [
        for (final (String name, int qty) in lines)
          if (find(name) case final Map<String, dynamic> p)
            {...p, 'quantity': qty, 'isSelected': true},
      ];
      if (cart.isEmpty) return;
      final Map<String, double> totals = ProductPricingHelper.computeTotals(
        cart,
        (_) => true,
        taxRate: demoProfile.taxRate,
      );
      final String seq = number.toString().padLeft(4, '0');
      String two(int n) => n.toString().padLeft(2, '0');
      final String date = '${two(at.day)}${two(at.month)}${two(at.year % 100)}';
      sales.add({
        'id': 'demo-$number',
        'receiptNumber': '${demoProfile.receiptPrefix}$date-DEMO-$seq',
        'receiptBarcode': '$date${two(at.hour)}${two(at.minute)}DEMO$seq',
        'revision': 0,
        'completedAt': at,
        'updatedAt': at.toIso8601String(),
        'items': ProductPricingHelper.withPaidAmounts(
          cart,
          grandTotal: totals['grandTotal']!,
          tax: totals['tax']!,
        ),
        'discountsList': const [],
        'subtotal': totals['subtotal'],
        'discounts': totals['discounts'],
        'tax': totals['tax'],
        'taxRate': demoProfile.taxRate,
        'grandTotal': totals['grandTotal'],
        'amountTendered': totals['grandTotal'],
        'paymentMethod': method,
        'deviceId': deviceId,
        'deviceName': 'Demo till',
      });
    }

    final DateTime yesterday = DateTime(
      today.year,
      today.month,
      today.day - 1,
      15,
      20,
    );
    addSale(1, yesterday, [('Running Shoes', 1), ('Backpack', 1)], 'Card');
    addSale(
      2,
      today.subtract(const Duration(hours: 2)),
      [('Wireless Headphones', 1)],
      'Cash',
    );
    addSale(
      3,
      today.subtract(const Duration(minutes: 30)),
      [('Rice Cooker', 2)],
      'Cash',
    );
    sales.sort(
      (a, b) =>
          (b['completedAt'] as DateTime).compareTo(a['completedAt'] as DateTime),
    );

    return DemoStore._(
      profile: demoProfile,
      products: products,
      discounts: discounts,
      sales: sales,
    );
  }
}
