import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/lists.dart';

class BarcodeActions {
  /// Finds the matching item map in [Products.products] by barcode.
  static Map<String, dynamic>? findProductByBarcode(String barcode) {
    final String target = barcode.trim().toLowerCase();
    if (target.isEmpty) return null;

    for (final item in Products.products) {
      if (item is Map<String, dynamic>) {
        final String itemBarcode =
        (item['barcode']?.toString() ?? '').trim().toLowerCase();
        if (itemBarcode == target) {
          return item;
        }
      }
    }
    return null;
  }

  /// Add Product only:
  /// - Sets [barcodeController.text] to [code].
  /// - If found in [Products.products], auto-fills name, prices, stock, and discount.
  /// - Does NOT modify [Cart.cart].
  static Map<String, dynamic>? applyScannedCodeToForm({
    required String code,
    required TextEditingController barcodeController,
    required TextEditingController nameController,
    required TextEditingController ogPriceController,
    required TextEditingController sellPriceController,
    required TextEditingController stockController,
    required TextEditingController discountController,
    required void Function(String discountType) onDiscountTypeChanged,
  }) {
    final String cleaned = code.trim();
    if (cleaned.isEmpty) return null;

    barcodeController.text = cleaned;

    final Map<String, dynamic>? existing = findProductByBarcode(cleaned);
    if (existing != null) {
      nameController.text = existing['name']?.toString() ?? '';
      ogPriceController.text = (existing['ogPrice'] ?? 0.0).toString();
      sellPriceController.text = (existing['price'] ?? 0.0).toString();
      stockController.text = (existing['stock'] ?? 1).toString();
      discountController.text = (existing['discountValue'] ?? 0).toString();

      final String rawType =
          existing['discountType']?.toString() ?? 'percentage';
      final String mappedType = rawType == 'free item' ? 'free' : rawType;
      onDiscountTypeChanged(mappedType);
    }

    return existing;
  }

  /// Home / Cart screen only:
  /// - Checks if [code] already exists in [Cart.cart]; if so, increases `'quantity'` by 1.
  /// - Otherwise looks up [Products.products] and adds a new entry with `'quantity': 1`.
  static bool addScannedCodeToCart({
    required BuildContext context,
    required String code,
    VoidCallback? onCartUpdated,
  }) {
    final String cleaned = code.trim();
    if (cleaned.isEmpty) return false;

    final int existingCartIndex = Cart.cart.indexWhere(
          (item) =>
      (item['barcode']?.toString() ?? '').trim().toLowerCase() ==
          cleaned.toLowerCase(),
    );

    if (existingCartIndex != -1) {
      final Map<String, dynamic> cartItem =
      Map<String, dynamic>.from(Cart.cart[existingCartIndex] as Map);
      final int currentQty = (cartItem['quantity'] as num?)?.toInt() ?? 0;
      cartItem['quantity'] = currentQty + 1;
      cartItem['isSelected'] = true;
      Cart.cart[existingCartIndex] = cartItem;

      onCartUpdated?.call();
      return true;
    }

    final Map<String, dynamic>? product = findProductByBarcode(cleaned);
    if (product == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No product found for barcode: $cleaned')),
      );
      return false;
    }

    Cart.cart.add({
      ...Map<String, dynamic>.from(product),
      'quantity': 1,
      'isSelected': true,
    });

    onCartUpdated?.call();
    return true;
  }

  /// History screen:
  /// Finds the matching sale record in [History.historyNotifier] by [receiptBarcode].
  static Map<String, dynamic>? findSaleByReceiptBarcode(String barcode) {
    final String target = barcode.trim().toLowerCase();
    if (target.isEmpty) return null;

    for (final sale in History.historyNotifier.value) {
      final String saleBarcode =
      (sale['receiptBarcode']?.toString() ?? '').trim().toLowerCase();
      if (saleBarcode == target) {
        return sale;
      }
    }
    return null;
  }
}