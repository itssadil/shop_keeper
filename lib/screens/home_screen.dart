import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/barcode_actions.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/widgets/cart_search_bar.dart';
import 'package:shopkeeper/widgets/cart_summary_card.dart';
import 'package:shopkeeper/widgets/empty_cart_placeholder.dart';
import 'package:shopkeeper/widgets/inline_barcode_scanner_box.dart';
import 'package:shopkeeper/widgets/print_receipt_widget.dart';
import 'package:shopkeeper/widgets/show_products.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();

  double _subtotal = 0.0;
  double _discounts = 0.0;
  double _tax = 0.0;
  double _grandTotal = 0.0;
  int _activeCart = 0;
  String _searchQuery = '';
  bool _isScanningCart = false;

  @override
  void initState() {
    super.initState();
    _recomputeCartTotals();
  }

  bool _isDiscountRow(dynamic item) {
    if (item is! Map) return false;
    final String type = (item['type'] ?? '').toString().toLowerCase().trim();
    final String barcode =
    (item['barcode']?.toString() ?? '').trim().toLowerCase();
    return type == 'discount' ||
        barcode == Discounts.additionalDiscountBarcode ||
        barcode == 'discount' ||
        item['name'] == 'Additional Discount';
  }

  int _countActiveCartItems() {
    return Cart.cart
        .where(
          (item) =>
      item is Map && item['isSelected'] == true && !_isDiscountRow(item),
    )
        .length;
  }

  void _recomputeCartTotals() {
    final totals = ProductPricingHelper.computeCartTotals(Cart.cart);
    _subtotal = totals['subtotal'] ?? 0.0;
    _discounts = totals['discounts'] ?? 0.0;
    _tax = totals['tax'] ?? 0.0;
    _grandTotal = totals['grandTotal'] ?? 0.0;
    _activeCart = _countActiveCartItems();
  }

  void _resetItems(List items) {
    for (final item in items) {
      if (item is! Map) continue;
      item['isSelected'] = false;
      item['quantity'] = 1;
      if (_isDiscountRow(item)) {
        item['discountValue'] = 0.0;
      }
    }
  }

  void _deductStockFromProducts(List soldItems) {
    for (final soldItem in soldItems) {
      if (soldItem is! Map) continue;
      if (_isDiscountRow(soldItem)) continue;

      final int soldQty = ProductPricingHelper.safeQuantity(soldItem);
      final String barcode =
      (soldItem['barcode']?.toString() ?? '').trim().toLowerCase();
      final String name =
      (soldItem['name']?.toString() ?? '').trim().toLowerCase();

      int targetIndex = -1;
      if (barcode.isNotEmpty) {
        targetIndex = Products.products.indexWhere(
              (product) =>
          product is Map &&
              (product['barcode']?.toString() ?? '').trim().toLowerCase() ==
                  barcode,
        );
      }
      if (targetIndex == -1 && name.isNotEmpty) {
        targetIndex = Products.products.indexWhere(
              (product) =>
          product is Map &&
              (product['name']?.toString() ?? '').trim().toLowerCase() == name,
        );
      }

      if (targetIndex != -1 && Products.products[targetIndex] is Map) {
        final Map<String, dynamic> targetProduct =
        Map<String, dynamic>.from(Products.products[targetIndex] as Map);
        final int currentStock =
        ProductPricingHelper.toInt(targetProduct['stock'], 0);
        targetProduct['stock'] = (currentStock - soldQty).clamp(0, currentStock);
        Products.products[targetIndex] = targetProduct;
      }
    }
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  int _getTodaySaleSequence(DateTime now) {
    final int todayCount = History.historyNotifier.value.where((sale) {
      final DateTime? completedAt = sale['completedAt'] as DateTime?;
      return completedAt != null && _isSameDay(completedAt, now);
    }).length;
    return todayCount + 1;
  }

  Map<String, String> _generateReceiptIdentifiers(DateTime dateTime) {
    final String prefix = CustomTexts.storeNamePrefix;
    final String yy = (dateTime.year % 100).toString().padLeft(2, '0');
    final String mm = dateTime.month.toString().padLeft(2, '0');
    final String dd = dateTime.day.toString().padLeft(2, '0');
    final String hh = dateTime.hour.toString().padLeft(2, '0');
    final String min = dateTime.minute.toString().padLeft(2, '0');
    final String dailySeq =
    _getTodaySaleSequence(dateTime).toString().padLeft(4, '0');

    final String dateTimePart = '$dd$mm$yy$hh$min';
    final String datePart = '$dd$mm$yy';
    final String barcodeNumber = '$dateTimePart$dailySeq';
    final String receiptNumber = '$prefix$datePart-$dailySeq';

    return {
      'receiptNumber': receiptNumber,
      'receiptBarcode': barcodeNumber,
    };
  }

  Map<String, dynamic> _buildSaleRecord(
      DateTime now, {
        required double amountTendered,
        required String paymentMethod,
      }) {
    final Map<String, String> identifiers = _generateReceiptIdentifiers(now);

    final List soldItems = Cart.cart
        .where((item) => item is Map && item['isSelected'] == true)
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();

    final List appliedDiscounts = Cart.cart
        .where(
          (item) =>
      item is Map && item['isSelected'] == true && _isDiscountRow(item),
    )
        .map((d) => Map<String, dynamic>.from(d as Map))
        .toList();

    return {
      'id': now.millisecondsSinceEpoch.toString(),
      'receiptNumber': identifiers['receiptNumber'],
      'receiptBarcode': identifiers['receiptBarcode'],
      'completedAt': now,
      'items': soldItems,
      'discountsList': appliedDiscounts,
      'subtotal': _subtotal,
      'discounts': _discounts,
      'tax': _tax,
      'grandTotal': _grandTotal,
      'amountTendered': amountTendered,
      'paymentMethod': paymentMethod,
    };
  }

  void _completeSale(double amountTendered, String paymentMethod) {
    final DateTime now = DateTime.now();
    final Map<String, dynamic> saleRecord = _buildSaleRecord(
      now,
      amountTendered: amountTendered,
      paymentMethod: paymentMethod,
    );
    final List soldItems = (saleRecord['items'] as List?) ?? const [];

    setState(() {
      History.historyNotifier.value = [
        saleRecord,
        ...History.historyNotifier.value,
      ];
      _deductStockFromProducts(soldItems);
      _resetItems(Products.products);
      _resetItems(Discounts.discounts);
      Cart.cart.clear();
      _subtotal = 0.0;
      _discounts = 0.0;
      _tax = 0.0;
      _grandTotal = 0.0;
      _activeCart = 0;
    });

    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        contentPadding: const EdgeInsets.all(8),
        content: SingleChildScrollView(
          child: PrintReceiptWidget(
            sale: saleRecord,
            buttonLabel: 'Print Receipt',
            amountTendered: amountTendered,
            paymentMethod: paymentMethod,
            onPrint: (sale) async {
              // Call your shared receipt print service here.
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  bool _matchesCartItem(dynamic item) {
    if (item is! Map || item['isSelected'] != true) return false;
    if (_searchQuery.isEmpty) return true;

    final String name = item['name']?.toString().toLowerCase() ?? '';
    final String barcode = item['barcode']?.toString().toLowerCase() ?? '';
    return name.contains(_searchQuery) || barcode.contains(_searchQuery);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(15),
      child: ListView(
        children: [
          CartSearchBar(
            controller: _searchController,
            onChanged: (value) =>
                setState(() => _searchQuery = value.trim().toLowerCase()),
            onScanPressed: () {
              setState(() => _isScanningCart = !_isScanningCart);
            },
          ),
          if (_isScanningCart) ...[
            const SizedBox(height: 10),
            InlineBarcodeScannerBox(
              height: 220,
              onClose: () => setState(() => _isScanningCart = false),
              onBarcodeDetected: (code) {
                BarcodeActions.addScannedCodeToCart(
                  context: context,
                  code: code,
                  onCartUpdated: () => setState(() {
                    _recomputeCartTotals();
                  }),
                );
              },
            ),
          ],
          const SizedBox(height: 10),
          ShowProducts(
            products: Cart.cart,
            title: 'Active Cart',
            isForCart: true,
            filteredCondition: _matchesCartItem,
            onProductEdited: () => setState(() {
              _recomputeCartTotals();
            }),
            onTotalsChanged: (totals) {
              if (!mounted) return;
              setState(() {
                _subtotal = totals['subtotal'] ?? 0.0;
                _discounts = totals['discounts'] ?? 0.0;
                _tax = totals['tax'] ?? 0.0;
                _grandTotal = totals['grandTotal'] ?? 0.0;
                _activeCart = _countActiveCartItems();
              });
            },
          ),
          const SizedBox(height: 10),
          if (_activeCart > 0)
            CartSummaryCard(
              subtotal: _subtotal,
              discounts: _discounts,
              tax: _tax,
              grandTotal: _grandTotal,
              onCartUpdated: () => setState(() {
                _recomputeCartTotals();
              }),
              onCompleteSale: _completeSale,
            )
          else
            const EmptyCartPlaceholder(),
          const SizedBox(height: 10),
        ],
      ),
    );
  }
}