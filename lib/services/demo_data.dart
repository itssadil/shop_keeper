import 'package:shopkeeper/products/product_images.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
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
    receiptPrefix: 'DM',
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

  /// The demo's sample catalogue (all quick keys, so the till shows them).
  /// Every call returns fresh copies, so the
  /// demo always starts from the same original data.
  static List<Map<String, dynamic>> sampleProducts() => [
    {
      'type': 'product',
      'name': 'Wireless Headphones',
      ProductImages.sampleKey: '${ProductImages.sampleFolder}headphones.jpg',
      'barcode': '8901000000011',
      'ogPrice': 99.85,
      'price': 120.0,
      'discountType': 'percentage',
      'discountValue': 15,
      'freeCount': 0,
      'freeProductName': '',
      'freeProductPrice': 0.0,
      'freeProductQty': 0,
      'stock': 5,
      'isSelected': false,
      'quickKey': true,
    },
    {
      'type': 'product',
      'name': 'LED TV',
      ProductImages.sampleKey: '${ProductImages.sampleFolder}tv.jpg',
      'barcode': '8901000000028',
      'ogPrice': 2240.55,
      'price': 2540.0,
      'discountType': 'amount',
      'discountValue': 0,
      'freeCount': 0,
      'freeProductName': '',
      'freeProductPrice': 0.0,
      'freeProductQty': 0,
      'stock': 10,
      'isSelected': false,
      'quickKey': true,
    },
    {
      'type': 'product',
      'name': 'Smart Watch',
      ProductImages.sampleKey: '${ProductImages.sampleFolder}watch.jpg',
      'barcode': '8901000000035',
      'ogPrice': 200.0,
      'price': 250.0,
      'discountType': 'amount',
      'discountValue': 30.0,
      'freeCount': 0,
      'freeProductName': '',
      'freeProductPrice': 0.0,
      'freeProductQty': 0,
      'stock': 1,
      'isSelected': false,
      'quickKey': true,
    },
    {
      'type': 'product',
      'name': 'Rice Cooker',
      ProductImages.sampleKey: '${ProductImages.sampleFolder}ricecooker.jpg',
      'barcode': '8901000000042',
      'ogPrice': 95.99,
      'price': 120.0,
      'discountType': 'free item',
      'discountValue': 0,
      'freeCount': 2,
      'freeProductName': 'CeraVe Cream 250g',
      'freeProductPrice': 80.0,
      'freeProductQty': 1,
      'stock': 5,
      'isSelected': false,
      'quickKey': true,
    },
    {
      'type': 'product',
      'name': 'Running Shoes',
      ProductImages.sampleKey: '${ProductImages.sampleFolder}shoes.jpg',
      'barcode': '8901000000059',
      'ogPrice': 65.0,
      'price': 80.0,
      'discountType': 'percentage',
      'discountValue': 0,
      'freeCount': 0,
      'freeProductName': '',
      'freeProductPrice': 0.0,
      'freeProductQty': 0,
      'stock': 5,
      'isSelected': false,
      'quickKey': true,
    },
    {
      'type': 'product',
      'name': 'Backpack',
      ProductImages.sampleKey: '${ProductImages.sampleFolder}backpack.jpg',
      'barcode': '8901000000066',
      'ogPrice': 30.0,
      'price': 45.0,
      'discountType': 'amount',
      'discountValue': 10.0,
      'freeCount': 0,
      'freeProductName': '',
      'freeProductPrice': 0.0,
      'freeProductQty': 0,
      'stock': 0,
      'isSelected': false,
      'quickKey': true,
    },
  ];

  /// The demo's sample discounts (the "Additional Discount" row every store
  /// has is added by AppData).
  static List<Map<String, dynamic>> sampleDiscounts() => [
    {
      'type': 'discount',
      'name': 'Discount 20',
      'barcode': 'discount20',
      'minSpend': 50.0,
      'discountType': 'amount',
      'discountValue': 20.0,
      'quantity': 1,
      'isSelected': false,
      'isActive': true,
      'expiryType': 'manual',
      'expiryDate': null,
      'remainingUses': 10,
    },
    {
      'type': 'discount',
      'name': 'Discount 20%',
      'barcode': 'save20',
      'minSpend': 100.0,
      'discountType': 'percentages',
      'discountValue': 20.0,
      'quantity': 1,
      'isSelected': false,
      'isActive': true,
      'expiryType': 'manual',
      'expiryDate': null,
      'remainingUses': 10,
    },
  ];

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
        taxIncluded: demoProfile.taxIncluded,
      );
      final String seq = number.toString().padLeft(4, '0');
      String two(int n) => n.toString().padLeft(2, '0');
      final String date = '${two(at.day)}${two(at.month)}${two(at.year % 100)}';
      sales.add({
        'id': 'demo-$number',
        'receiptNumber': '${demoProfile.receiptPrefix}$date-DEMO-$seq',
        'receiptBarcode': SyncLogic.receiptBarcode(
          at: at,
          deviceCode: 'DEMO',
          sequence: number,
        ),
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
        'taxIncluded': demoProfile.taxIncluded,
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
    addSale(2, today.subtract(const Duration(hours: 2)), [
      ('Wireless Headphones', 1),
    ], 'Cash');
    addSale(3, today.subtract(const Duration(minutes: 30)), [
      ('Rice Cooker', 2),
    ], 'Cash');
    sales.sort(
      (a, b) => (b['completedAt'] as DateTime).compareTo(
        a['completedAt'] as DateTime,
      ),
    );

    return DemoStore._(
      profile: demoProfile,
      products: products,
      discounts: discounts,
      sales: sales,
    );
  }
}
