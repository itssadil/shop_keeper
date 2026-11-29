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

    for (final rawSale in History.historyNotifier.value) {
      if (rawSale is! Map) continue;
      final String saleBarcode =
      (rawSale['receiptBarcode']?.toString() ?? '').trim().toLowerCase();
      if (saleBarcode.contains(target)) {
        return rawSale is Map<String, dynamic>
            ? rawSale
            : Map<String, dynamic>.from(rawSale);
      }
    }

    return null;
  }

  static void addScannedCodeToCart({
    required BuildContext context,
    required String code,
    VoidCallback? onCartUpdated,
  }) {
    final String cleaned = code.trim();
    if (cleaned.isEmpty) return;

    final String target = cleaned.toLowerCase();

    // 1. Check Products first
    final int productIndex = Products.products.indexWhere(
          (item) =>
      item is Map &&
          (item['barcode']?.toString() ?? '').trim().toLowerCase() == target,
    );

    if (productIndex != -1 && Products.products[productIndex] is Map) {
      final Map<String, dynamic> product =
      Map<String, dynamic>.from(Products.products[productIndex] as Map);
      final int stock = (product['stock'] as num?)?.toInt() ?? 0;

      if (stock <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${product['name'] ?? 'Item'} is out of stock'),
            duration: const Duration(seconds: 2),
          ),
        );
        return;
      }

      final int existingCartIndex = Cart.cart.indexWhere(
            (c) =>
        c is Map &&
            (c['barcode']?.toString() ?? '').trim().toLowerCase() == target,
      );

      if (existingCartIndex != -1 && Cart.cart[existingCartIndex] is Map) {
        final Map<String, dynamic> existingCartItem =
        Map<String, dynamic>.from(Cart.cart[existingCartIndex] as Map);
        final int currentQty =
            (existingCartItem['quantity'] as num?)?.toInt() ?? 1;
        existingCartItem['quantity'] = (currentQty + 1).clamp(1, stock);
        existingCartItem['isSelected'] = true;
        Cart.cart[existingCartIndex] = existingCartItem;
      } else {
        final Map<String, dynamic> newCartItem =
        Map<String, dynamic>.from(product);
        newCartItem['quantity'] = 1;
        newCartItem['isSelected'] = true;
        Cart.cart.add(newCartItem);
      }

      onCartUpdated?.call();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Added ${product['name'] ?? cleaned} to cart'),
          duration: const Duration(seconds: 1),
        ),
      );
      return;
    }

    // 2. Fallback: Check Discounts
    final int discountIndex = Discounts.discounts.indexWhere(
          (item) =>
      item is Map &&
          (item['barcode']?.toString() ?? '').trim().toLowerCase() == target,
    );

    if (discountIndex != -1 && Discounts.discounts[discountIndex] is Map) {
      final Map<String, dynamic> discountMap =
      Map<String, dynamic>.from(Discounts.discounts[discountIndex] as Map);

      if (ProductPricingHelper.isDiscountExpired(discountMap)) {
        final String reason = ProductPricingHelper.discountExpiryReason(discountMap);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${discountMap['name'] ?? 'Discount'} unavailable: $reason',
            ),
            duration: const Duration(seconds: 2),
          ),
        );
        return;
      }

      discountMap['type'] = 'discount';
      discountMap['quantity'] = 1;
      discountMap['isSelected'] = true;

      final int existingDiscountIndex = Cart.cart.indexWhere(
            (c) =>
        c is Map &&
            (c['barcode']?.toString() ?? '').trim().toLowerCase() == target,
      );

      if (existingDiscountIndex != -1) {
        Cart.cart[existingDiscountIndex] = discountMap;
      } else {
        Cart.cart.add(discountMap);
      }

      onCartUpdated?.call();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Applied discount: ${discountMap['name'] ?? cleaned}',
          ),
          duration: const Duration(seconds: 1),
        ),
      );
      return;
    }

    // 3. Not found in either list
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('No product or discount found for barcode: $cleaned'),
        duration: const Duration(seconds: 2),
      ),
    );
  }
}