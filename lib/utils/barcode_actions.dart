import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

class BarcodeActions {
  static Map<String, dynamic>? applyScannedCodeToForm({
    required BuildContext context,
    TextEditingController? controller,
    TextEditingController? barcodeController,
    TextEditingController? nameController,
    TextEditingController? ogPriceController,
    TextEditingController? sellPriceController,
    TextEditingController? stockController,
    TextEditingController? discountController,
    void Function(String discountType)? onDiscountTypeChanged,
    required String code,
    VoidCallback? onApplied,
  }) {
    final String cleaned = code.trim();
    if (cleaned.isEmpty) return null;

    final TextEditingController? targetBarcodeCtrl =
        barcodeController ?? controller;
    if (targetBarcodeCtrl != null) {
      targetBarcodeCtrl.text = cleaned;
      targetBarcodeCtrl.selection = TextSelection.fromPosition(
        TextPosition(offset: targetBarcodeCtrl.text.length),
      );
    }

    Map<String, dynamic>? matchedProduct;
    final String targetLower = cleaned.toLowerCase();
    final int existingIndex = Products.products.indexWhere(
          (item) =>
      item is Map &&
          (item['barcode']?.toString() ?? '').trim().toLowerCase() ==
              targetLower,
    );

    if (existingIndex != -1 && Products.products[existingIndex] is Map) {
      matchedProduct =
      Map<String, dynamic>.from(Products.products[existingIndex] as Map);

      if (nameController != null && matchedProduct['name'] != null) {
        nameController.text = matchedProduct['name'].toString();
      }
      if (ogPriceController != null && matchedProduct['ogPrice'] != null) {
        ogPriceController.text = matchedProduct['ogPrice'].toString();
      }
      if (sellPriceController != null && matchedProduct['price'] != null) {
        sellPriceController.text = matchedProduct['price'].toString();
      }
      if (stockController != null && matchedProduct['stock'] != null) {
        stockController.text = matchedProduct['stock'].toString();
      }
      if (discountController != null &&
          matchedProduct['discountValue'] != null) {
        discountController.text = matchedProduct['discountValue'].toString();
      }
      if (onDiscountTypeChanged != null &&
          matchedProduct['discountType'] != null) {
        onDiscountTypeChanged(matchedProduct['discountType'].toString());
      }
    }

    onApplied?.call();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Scanned barcode: $cleaned'),
        duration: const Duration(seconds: 1),
      ),
    );

    return matchedProduct;
  }

  static Map<String, dynamic>? findSaleByReceiptBarcode(String code) {
    final String target = code.trim().toLowerCase();
    if (target.isEmpty) return null;

    for (final rawSale in History.historyNotifier.value) {
      if (rawSale is! Map) continue;
      final String saleBarcode =
      (rawSale['receiptBarcode']?.toString() ?? '').trim().toLowerCase();
      if (saleBarcode == target) {
        return rawSale is Map<String, dynamic>
            ? rawSale
            : Map<String, dynamic>.from(rawSale);
      }
    }

    // Exact match only. A partial/substring match could open the wrong
    // receipt, which is risky next to the refund and void actions.
    return null;
  }

  /// Adds a scanned [code] to the active cart and tells the cashier what
  /// happened: a warning (orange) when the item is unknown, out of stock or
  /// already in the cart up to its stock; a short note otherwise.
  static ScanOutcome addScannedCodeToCart({
    required BuildContext context,
    required String code,
    VoidCallback? onCartUpdated,
  }) {
    final ScanOutcome outcome = scanIntoCart(code);
    if (outcome.result == ScanResult.empty) return outcome;
    if (outcome.changedCart) onCartUpdated?.call();
    showScanMessage(context, outcome);
    return outcome;
  }

  /// The cart rules for a scan, without any UI (unit tested):
  /// - unknown barcode → [ScanResult.notFound];
  /// - product with stock ≤ 0 → [ScanResult.outOfStock];
  /// - product not in the cart → added with quantity 1;
  /// - product in the cart → quantity + 1, up to its stock; at the stock
  ///   limit nothing changes → [ScanResult.stockLimit];
  /// - a discount barcode applies that discount (unless expired).
  static ScanOutcome scanIntoCart(String code) {
    final String cleaned = code.trim();
    if (cleaned.isEmpty) return const ScanOutcome(ScanResult.empty, '');
    final String target = cleaned.toLowerCase();
    bool sameBarcode(dynamic item) =>
        item is Map &&
        (item['barcode']?.toString() ?? '').trim().toLowerCase() == target;

    // 1. Products.
    final int productIndex = Products.products.indexWhere(sameBarcode);
    if (productIndex != -1 && Products.products[productIndex] is Map) {
      final Map<String, dynamic> product = Map<String, dynamic>.from(
        Products.products[productIndex] as Map,
      );
      final String name = product['name']?.toString() ?? cleaned;
      final int stock = ProductPricingHelper.toInt(product['stock']);
      if (stock <= 0) {
        return ScanOutcome(ScanResult.outOfStock, name, stock: stock);
      }

      final int cartIndex = Cart.cart.indexWhere(sameBarcode);
      if (cartIndex != -1 && Cart.cart[cartIndex] is Map) {
        final Map<String, dynamic> line = Map<String, dynamic>.from(
          Cart.cart[cartIndex] as Map,
        );
        final bool wasSelected = line['isSelected'] == true;
        final int qty = wasSelected
            ? ProductPricingHelper.toInt(line['quantity'], 1)
            : 0;
        if (qty >= stock) {
          return ScanOutcome(
            ScanResult.stockLimit,
            name,
            quantity: qty,
            stock: stock,
          );
        }
        line['quantity'] = qty + 1;
        line['isSelected'] = true;
        Cart.cart[cartIndex] = line;
        return ScanOutcome(
          qty == 0 ? ScanResult.added : ScanResult.incremented,
          name,
          quantity: qty + 1,
          stock: stock,
        );
      }

      Cart.cart.add({...product, 'quantity': 1, 'isSelected': true});
      return ScanOutcome(ScanResult.added, name, quantity: 1, stock: stock);
    }

    // 2. Discounts.
    final int discountIndex = Discounts.discounts.indexWhere(sameBarcode);
    if (discountIndex != -1 && Discounts.discounts[discountIndex] is Map) {
      final Map<String, dynamic> discount = Map<String, dynamic>.from(
        Discounts.discounts[discountIndex] as Map,
      );
      final String name = discount['name']?.toString() ?? cleaned;
      if (ProductPricingHelper.isDiscountExpired(discount)) {
        return ScanOutcome(
          ScanResult.discountExpired,
          name,
          detail: ProductPricingHelper.discountExpiryReason(discount),
        );
      }
      discount['type'] = 'discount';
      discount['quantity'] = 1;
      discount['isSelected'] = true;
      final int existing = Cart.cart.indexWhere(sameBarcode);
      if (existing != -1) {
        Cart.cart[existing] = discount;
      } else {
        Cart.cart.add(discount);
      }
      return ScanOutcome(ScanResult.discountApplied, name);
    }

    // 3. Unknown.
    return ScanOutcome(ScanResult.notFound, cleaned);
  }

  /// The message for a scan: warnings stand out (orange, warning icon,
  /// longer) so a cashier scanning quickly notices them.
  static void showScanMessage(BuildContext context, ScanOutcome outcome) {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    final bool warning = outcome.isWarning;
    messenger.showSnackBar(
      SnackBar(
        key: ValueKey('scan-${outcome.result.name}'),
        backgroundColor: warning ? Colors.orange.shade800 : null,
        duration: Duration(seconds: warning ? 3 : 1),
        content: Row(
          children: [
            Icon(
              warning
                  ? Icons.warning_amber_rounded
                  : Icons.check_circle_outline_rounded,
              color: Colors.white,
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(outcome.message)),
          ],
        ),
      ),
    );
  }
}

/// What a scan did to the cart.
enum ScanResult {
  empty,
  added,
  incremented,
  stockLimit,
  outOfStock,
  notFound,
  discountApplied,
  discountExpired,
}

@immutable
class ScanOutcome {
  const ScanOutcome(
    this.result,
    this.name, {
    this.quantity = 0,
    this.stock = 0,
    this.detail = '',
  });

  final ScanResult result;

  /// Product or discount name (the barcode when unknown).
  final String name;

  /// Cart quantity after the scan.
  final int quantity;
  final int stock;
  final String detail;

  bool get changedCart =>
      result == ScanResult.added ||
      result == ScanResult.incremented ||
      result == ScanResult.discountApplied;

  bool get isWarning =>
      result == ScanResult.outOfStock ||
      result == ScanResult.stockLimit ||
      result == ScanResult.notFound ||
      result == ScanResult.discountExpired;

  String get message => switch (result) {
    ScanResult.empty => '',
    ScanResult.added => 'Added $name to cart',
    ScanResult.incremented => '$name × $quantity in cart',
    ScanResult.stockLimit =>
      'Only $stock of $name in stock: all of them are already in the cart.',
    ScanResult.outOfStock => '$name is out of stock.',
    ScanResult.notFound => 'Product not found for barcode $name.',
    ScanResult.discountApplied => 'Applied discount: $name',
    ScanResult.discountExpired => '$name unavailable: $detail',
  };
}
