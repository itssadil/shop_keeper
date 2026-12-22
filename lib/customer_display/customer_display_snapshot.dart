import 'package:flutter/foundation.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// What a customer display shows: nothing to pay yet, a sale in progress, or
/// a sale that has just been paid.
enum CustomerDisplayPhase { idle, active, completed }

/// One product line as the customer sees it (no cost price, stock or any
/// other cashier detail).
@immutable
class CustomerDisplayLine {
  const CustomerDisplayLine({
    required this.name,
    required this.quantity,
    required this.unitPrice,
    required this.lineDiscount,
    required this.lineTotal,
    this.id = '',
  });

  /// Tells the same product apart from one update to the next (barcode,
  /// else name), so the display can mark the line that just changed.
  final String id;
  final String name;
  final int quantity;
  final double unitPrice;

  /// The line's own discount (product discount, members-only included).
  final double lineDiscount;

  /// Quantity × unit price − line discount.
  final double lineTotal;

  /// What the line cost before its discount.
  double get grossTotal => unitPrice * quantity;

  String get key => id.isEmpty ? name : id;

  Map<String, dynamic> toJson() => {
    if (id.isNotEmpty) 'id': id,
    'name': name,
    'qty': quantity,
    'unit': unitPrice,
    'disc': lineDiscount,
    'total': lineTotal,
  };

  static CustomerDisplayLine fromJson(Map json) => CustomerDisplayLine(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    quantity: ProductPricingHelper.toInt(json['qty'], 1),
    unitPrice: ProductPricingHelper.toDouble(json['unit']),
    lineDiscount: ProductPricingHelper.toDouble(json['disc']),
    lineTotal: ProductPricingHelper.toDouble(json['total']),
  );
}

/// The state of one till's sale, sent from the till to its customer
/// displays. Plain data: built on the till with the POS's own pricing and
/// tax helpers, so a display never recalculates anything.
@immutable
class CustomerDisplaySnapshot {
  const CustomerDisplaySnapshot({
    required this.tillId,
    required this.tillName,
    required this.storeName,
    required this.currencySymbol,
    required this.phase,
    required this.publisherId,
    required this.seq,
    required this.at,
    this.welcomeMessage = '',
    this.lines = const [],
    this.cartDiscountNames = const [],
    this.subtotal = 0,
    this.discounts = 0,
    this.tax = 0,
    this.taxLabel = '',
    this.taxIncluded = false,
    this.grandTotal = 0,
    this.amountTendered = 0,
    this.change = 0,
    this.paymentMethod = '',
    this.receiptNumber = '',
    this.logoUrl = '',
    this.storeDescription = '',
    this.payMethod = '',
    this.payQr = '',
    this.payQrImage = '',
    this.displays,
    this.displaysAt,
  });

  final String tillId;
  final String tillName;
  final String storeName;
  final String currencySymbol;
  final CustomerDisplayPhase phase;

  /// The till's device session that sent it, and its running number: newer
  /// snapshots from the same session always replace older ones.
  final String publisherId;
  final int seq;

  /// When the till made it (the till's clock).
  final DateTime at;

  final String welcomeMessage;
  final List<CustomerDisplayLine> lines;

  /// Names of the cart-wide discounts on the sale ("Additional Discount").
  final List<String> cartDiscountNames;

  final double subtotal;

  /// Every discount on the sale: line discounts plus cart discounts.
  final double discounts;
  final double tax;

  /// "VAT (20%)" or "VAT (20%) included", as on receipts.
  final String taxLabel;
  final bool taxIncluded;
  final double grandTotal;

  // Paid sale (phase completed).
  final double amountTendered;
  final double change;
  final String paymentMethod;
  final String receiptNumber;

  /// The store logo (custom, or the owner's Google photo). Empty: none.
  final String logoUrl;

  /// A short line about the shop for the display's branding panel (the
  /// store address). Empty: none.
  final String storeDescription;

  /// The payment method the cashier has chosen for the open sale, when it
  /// has a payment QR code ([payQr]), so the customer can scan it. Both
  /// empty otherwise.
  final String payMethod;
  final String payQr;

  /// Or a photo of the QR code: its web address (a Drive thumbnail).
  final String payQrImage;

  bool get showsPayQr =>
      phase == CustomerDisplayPhase.active &&
      (payQr.trim().isNotEmpty || payQrImage.trim().isNotEmpty);

  /// The displays paired with this till when it was made. A display that
  /// is not listed in a snapshot newer than its pairing was unpaired at the
  /// till. Null: not known (an older till).
  final List<String>? displays;

  /// When the till last changed [displays]. Only a list changed after a
  /// display was paired can tell it it was removed: another copy of the
  /// same till (a second tab or device) has an older list. Null: not known.
  final DateTime? displaysAt;

  /// This snapshot with the till's pairing list and the store logo.
  CustomerDisplaySnapshot withExtras({
    List<String>? displays,
    DateTime? displaysAt,
    String? logoUrl,
    String? storeDescription,
    String? payMethod,
    String? payQr,
    String? payQrImage,
  }) => CustomerDisplaySnapshot(
    tillId: tillId,
    tillName: tillName,
    storeName: storeName,
    currencySymbol: currencySymbol,
    phase: phase,
    publisherId: publisherId,
    seq: seq,
    at: at,
    welcomeMessage: welcomeMessage,
    lines: lines,
    cartDiscountNames: cartDiscountNames,
    subtotal: subtotal,
    discounts: discounts,
    tax: tax,
    taxLabel: taxLabel,
    taxIncluded: taxIncluded,
    grandTotal: grandTotal,
    amountTendered: amountTendered,
    change: change,
    paymentMethod: paymentMethod,
    receiptNumber: receiptNumber,
    logoUrl: logoUrl ?? this.logoUrl,
    storeDescription: storeDescription ?? this.storeDescription,
    payMethod: payMethod ?? this.payMethod,
    payQr: payQr ?? this.payQr,
    payQrImage: payQrImage ?? this.payQrImage,
    displays: displays ?? this.displays,
    displaysAt: displaysAt ?? this.displaysAt,
  );

  int get itemCount => lines.fold(0, (sum, l) => sum + l.quantity);

  double get lineDiscounts => lines.fold(0.0, (sum, l) => sum + l.lineDiscount);

  /// The part of [discounts] that comes from cart-wide discounts.
  double get cartDiscount =>
      (discounts - lineDiscounts).clamp(0.0, double.infinity);

  /// True when [other] is a later state of the sale than this one.
  bool isOlderThan(CustomerDisplaySnapshot other) {
    if (other.publisherId == publisherId) return other.seq > seq;
    return other.at.isAfter(at);
  }

  String money(double value) =>
      '$currencySymbol${ProductPricingHelper.roundMoney(value).toStringAsFixed(2)}';

  Map<String, dynamic> toJson() => {
    'v': 1,
    'tillId': tillId,
    'tillName': tillName,
    'storeName': storeName,
    'currency': currencySymbol,
    'phase': phase.name,
    'publisher': publisherId,
    'seq': seq,
    'at': at.millisecondsSinceEpoch,
    'welcome': welcomeMessage,
    'lines': [for (final CustomerDisplayLine l in lines) l.toJson()],
    'cartDiscounts': cartDiscountNames,
    'subtotal': subtotal,
    'discounts': discounts,
    'tax': tax,
    'taxLabel': taxLabel,
    'taxIncluded': taxIncluded,
    'grandTotal': grandTotal,
    'tendered': amountTendered,
    'change': change,
    'payment': paymentMethod,
    'receipt': receiptNumber,
    'logo': logoUrl,
    'desc': storeDescription,
    if (payQr.isNotEmpty || payQrImage.isNotEmpty) 'payMethod': payMethod,
    if (payQr.isNotEmpty) 'payQr': payQr,
    if (payQrImage.isNotEmpty) 'payQrImage': payQrImage,
    'displays': ?displays,
    'displaysAt': ?displaysAt?.millisecondsSinceEpoch,
  };

  /// Null when [json] isn't a snapshot (e.g. a message from another app).
  static CustomerDisplaySnapshot? fromJson(dynamic json) {
    if (json is! Map) return null;
    final String tillId = json['tillId']?.toString() ?? '';
    final String publisher = json['publisher']?.toString() ?? '';
    if (tillId.isEmpty || publisher.isEmpty) return null;
    final dynamic rawLines = json['lines'];
    final dynamic rawNames = json['cartDiscounts'];
    double d(String key) => ProductPricingHelper.toDouble(json[key]);
    return CustomerDisplaySnapshot(
      tillId: tillId,
      tillName: json['tillName']?.toString() ?? '',
      storeName: json['storeName']?.toString() ?? '',
      currencySymbol: json['currency']?.toString() ?? '',
      phase: CustomerDisplayPhase.values.firstWhere(
        (p) => p.name == json['phase'],
        orElse: () => CustomerDisplayPhase.idle,
      ),
      publisherId: publisher,
      seq: ProductPricingHelper.toInt(json['seq']),
      at: DateTime.fromMillisecondsSinceEpoch(
        ProductPricingHelper.toInt(json['at']),
      ),
      welcomeMessage: json['welcome']?.toString() ?? '',
      lines: rawLines is List
          ? [
              for (final dynamic l in rawLines)
                if (l is Map) CustomerDisplayLine.fromJson(l),
            ]
          : const [],
      cartDiscountNames: rawNames is List
          ? [for (final dynamic n in rawNames) n.toString()]
          : const [],
      subtotal: d('subtotal'),
      discounts: d('discounts'),
      tax: d('tax'),
      taxLabel: json['taxLabel']?.toString() ?? '',
      taxIncluded: json['taxIncluded'] == true,
      grandTotal: d('grandTotal'),
      amountTendered: d('tendered'),
      change: d('change'),
      paymentMethod: json['payment']?.toString() ?? '',
      receiptNumber: json['receipt']?.toString() ?? '',
      logoUrl: json['logo']?.toString() ?? '',
      storeDescription: json['desc']?.toString() ?? '',
      payMethod: json['payMethod']?.toString() ?? '',
      payQr: json['payQr']?.toString() ?? '',
      payQrImage: json['payQrImage']?.toString() ?? '',
      displays: json['displays'] is List
          ? [for (final dynamic id in json['displays'] as List) id.toString()]
          : null,
      displaysAt: json['displaysAt'] is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (json['displaysAt'] as num).toInt(),
            )
          : null,
    );
  }

  /// A line's [CustomerDisplayLine.id]: a short hash of its barcode (or
  /// name), so the display can follow a line without ever being sent the
  /// barcode.
  static String lineIdOf(Map row) {
    final String code = row['barcode']?.toString().trim() ?? '';
    final String raw = code.isNotEmpty ? code : row['name']?.toString() ?? '';
    if (raw.isEmpty) return '';
    int h = 0x811c9dc5; // FNV-1a, 32 bit
    for (final int unit in raw.codeUnits) {
      h = ((h ^ unit) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(36);
  }

  /// The customer's view of [cart] (the till's open sale), using the same
  /// pricing and tax rules as the till's own totals.
  static CustomerDisplaySnapshot fromCart(
    List cart, {
    required String tillId,
    required String tillName,
    required String storeName,
    required String currencySymbol,
    required double taxRate,
    required bool taxIncluded,
    required String publisherId,
    required int seq,
    String welcomeMessage = '',
    DateTime? at,
  }) {
    bool inSale(dynamic item) => item is Map && item['isSelected'] != false;

    final List<CustomerDisplayLine> lines = [];
    final List<String> cartDiscountNames = [];
    for (final dynamic item in cart) {
      if (!inSale(item)) continue;
      final Map row = item as Map;
      if (ProductPricingHelper.isDiscountRow(row)) {
        final String name = row['name']?.toString() ?? '';
        if (name.isNotEmpty && !cartDiscountNames.contains(name)) {
          cartDiscountNames.add(name);
        }
        continue;
      }
      final double unit = ProductPricingHelper.toDouble(row['price']);
      final int qty = ProductPricingHelper.safeQuantity(row);
      final double gross = unit * qty;
      final double off = ProductPricingHelper.lineDiscountAmount(
        row,
        baseAmount: gross,
        eligibilityAmount: gross,
      );
      lines.add(
        CustomerDisplayLine(
          id: lineIdOf(row),
          name: row['name']?.toString() ?? '',
          quantity: qty,
          unitPrice: unit,
          lineDiscount: off,
          lineTotal: (gross - off).clamp(0.0, gross),
        ),
      );
    }

    final Map<String, double> totals = ProductPricingHelper.computeTotals(
      cart,
      inSale,
      taxRate: taxRate,
      taxIncluded: taxIncluded,
    );
    final double discounts = totals['discounts'] ?? 0.0;
    final double lineOff = lines.fold(0.0, (s, l) => s + l.lineDiscount);
    return CustomerDisplaySnapshot(
      tillId: tillId,
      tillName: tillName,
      storeName: storeName,
      currencySymbol: currencySymbol,
      phase: lines.isEmpty
          ? CustomerDisplayPhase.idle
          : CustomerDisplayPhase.active,
      publisherId: publisherId,
      seq: seq,
      at: at ?? DateTime.now(),
      welcomeMessage: welcomeMessage,
      lines: lines,
      // Only name cart discounts that actually take money off.
      cartDiscountNames: discounts - lineOff > 0.004
          ? cartDiscountNames
          : const [],
      subtotal: totals['subtotal'] ?? 0.0,
      discounts: discounts,
      tax: totals['tax'] ?? 0.0,
      taxLabel: ProductPricingHelper.taxLineLabel(
        taxRate,
        included: taxIncluded,
      ),
      taxIncluded: taxIncluded,
      grandTotal: totals['grandTotal'] ?? 0.0,
    );
  }

  /// The paid version of [sale] (a sale record saved at checkout).
  static CustomerDisplaySnapshot fromSale(
    Map sale, {
    required String tillId,
    required String tillName,
    required String storeName,
    required String currencySymbol,
    required String publisherId,
    required int seq,
    String welcomeMessage = '',
    DateTime? at,
  }) {
    final dynamic items = sale['items'];
    final CustomerDisplaySnapshot base = fromCart(
      items is List ? items : const [],
      tillId: tillId,
      tillName: tillName,
      storeName: storeName,
      currencySymbol: currencySymbol,
      taxRate: ProductPricingHelper.taxRateOf(sale),
      taxIncluded: ProductPricingHelper.taxIncludedOf(sale),
      publisherId: publisherId,
      seq: seq,
      welcomeMessage: welcomeMessage,
      at: at,
    );
    double d(String key) => ProductPricingHelper.toDouble(sale[key]);
    final double total = d('grandTotal');
    final double tendered = d('amountTendered');
    return CustomerDisplaySnapshot(
      tillId: tillId,
      tillName: tillName,
      storeName: storeName,
      currencySymbol: currencySymbol,
      phase: CustomerDisplayPhase.completed,
      publisherId: publisherId,
      seq: seq,
      at: base.at,
      welcomeMessage: welcomeMessage,
      lines: base.lines,
      cartDiscountNames: base.cartDiscountNames,
      // The amounts the sale was actually charged, not recalculated.
      subtotal: d('subtotal'),
      discounts: d('discounts'),
      tax: d('tax'),
      taxLabel: base.taxLabel,
      taxIncluded: base.taxIncluded,
      grandTotal: total,
      amountTendered: tendered,
      change: (tendered - total).clamp(0.0, double.infinity),
      paymentMethod: sale['paymentMethod']?.toString() ?? '',
      receiptNumber: sale['receiptNumber']?.toString() ?? '',
    );
  }
}
