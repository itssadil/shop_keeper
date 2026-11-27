import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/barcode_actions.dart';
import 'package:shopkeeper/utils/lists.dart';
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
  int _activeCart = Cart.cart.length;
  String _searchQuery = '';

  void _resetItems(List items) {
    for (final item in items) {
      item['isSelected'] = false;
      item['quantity'] = 1;
      if (item['name'] == 'Additional Discount' ||
          item['barcode'] == 'discount') {
        item['discountValue'] = 0.0;
      }
    }
  }


  String _generateReceiptBarcode(DateTime dateTime) {
    final String year = dateTime.year.toString().padLeft(4, '0');
    final String month = dateTime.month.toString().padLeft(2, '0');
    final String day = dateTime.day.toString().padLeft(2, '0');
    final String hour = dateTime.hour.toString().padLeft(2, '0');
    final String minute = dateTime.minute.toString().padLeft(2, '0');
    final String second = dateTime.second.toString().padLeft(2, '0');
    return '$year$month$day$hour$minute$second';
  }

  Map<String, dynamic> _buildSaleRecord(DateTime now) {
    final List soldItems = Cart.cart
        .where((item) => item['isSelected'] == true)
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();

    final List appliedDiscounts = Discounts.discounts
        .where((d) => d['isSelected'] == true)
        .map((d) => Map<String, dynamic>.from(d as Map))
        .toList();

    return {
    'id': now.millisecondsSinceEpoch.toString(),
    'receiptBarcode': _generateReceiptBarcode(now),
    'completedAt': now,
    'items': soldItems,
    'discountsList': appliedDiscounts,
    'subtotal': _subtotal,
    'discounts': _discounts,
    'tax': _tax,
    'grandTotal': _grandTotal,
    };
  }

  void _completeSale() {
    final DateTime now = DateTime.now();
    final Map<String, dynamic> saleRecord = _buildSaleRecord(now);

    setState(() {
      History.historyNotifier.value = [
        saleRecord,
        ...History.historyNotifier.value,
      ];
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
    if (item['isSelected'] != true) return false;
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

  bool _isScanningCart = false;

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
            onScanPressed:  () {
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
                  onCartUpdated: () => setState(() {}),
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
            onTotalsChanged: (totals) {
              setState(() {
                _subtotal = totals['subtotal'] ?? 0.0;
                _discounts = totals['discounts'] ?? 0.0;
                _tax = totals['tax'] ?? 0.0;
                _grandTotal = totals['grandTotal'] ?? 0.0;
                _activeCart = Cart.cart.length;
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