import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/history/adjust_reason.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/payments/due_payments.dart';
import 'package:shopkeeper/payments/due_payments_ui.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/barcode_actions.dart';
import 'package:shopkeeper/utils/scanner_settings.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/stock_helper.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/widgets/inline_barcode_scanner_box.dart';
import 'package:shopkeeper/widgets/print_receipt_widget.dart';
import 'package:shopkeeper/widgets/total_sales_filter_card.dart';

part 'history/history_helpers.dart';
part 'history/history_refund.dart';
part 'history/history_replacement.dart';
part 'history/history_refund_dialog.dart';
part 'history/history_sale_details.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final TextEditingController _searchController = TextEditingController();
  bool _showScanner = false;
  String _searchQuery = '';

  /// Date filter chosen in [TotalSalesFilterCard]; applied to the list below
  /// together with [_searchQuery].
  SalesFilter _salesFilter = SalesFilter.all;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text.trim().toLowerCase();
      });
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Set when the cashier chose "Continue anyway" for a sale outside the
  /// return period; written onto that sale when the refund/replacement is
  /// saved, so there's a record of every exception.
  Map<String, dynamic>? _pendingPolicyOverride;

  static String _saleKey(Map sale) =>
      (sale['receiptBarcode'] ?? sale['id'] ?? sale['receiptNumber'] ?? '')
          .toString();

  /// setState for the History screen's parts (extensions in
  /// lib/screens/history/), which can't call the protected setState.
  void _update(VoidCallback fn) => setState(fn);

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String currency = Currencies.selectedSymbol;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Text(
          'Sales History',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: p.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        TotalSalesFilterCard(
          initialFilter: _salesFilter.option,
          onChanged: (filter) {
            if (filter == _salesFilter) return;
            setState(() => _salesFilter = filter);
          },
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _searchController,
          decoration: InputDecoration(
            hintText: 'Search receipt number or barcode...',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_searchQuery.isNotEmpty)
                  IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.clear),
                    onPressed: () => _searchController.clear(),
                  ),
                // The camera only when this device uses it (Profile).
                if (ScannerSettings.cameraEnabled)
                  IconButton(
                    tooltip: 'Scan receipt barcode',
                    icon: Icon(
                      _showScanner ? Icons.videocam_off : Icons.qr_code_scanner,
                    ),
                    onPressed: () =>
                        setState(() => _showScanner = !_showScanner),
                  ),
              ],
            ),
          ),
        ),
        if (_showScanner && ScannerSettings.cameraEnabled) ...[
          const SizedBox(height: 10),
          InlineBarcodeScannerBox(
            height: 210,
            onClose: () => setState(() => _showScanner = false),
            onBarcodeDetected: _handleScannedReceiptCode,
          ),
        ],
        const SizedBox(height: 14),
        ValueListenableBuilder<List>(
          valueListenable: History.historyNotifier,
          builder: (context, historyItems, _) {
            final SalesFilter salesFilter = _salesFilter;
            final List filtered = historyItems
                .where(
                  (item) =>
                      item is Map &&
                      salesFilter.matches(item) &&
                      _matchesQuery(item),
                )
                .toList();

            if (filtered.isEmpty) {
              return SurfaceCard(
                padding: const EdgeInsets.all(28),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconBadge(
                        Icons.receipt_long_outlined,
                        size: 52,
                        color: p.textMuted,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        historyItems.isEmpty
                            ? 'No sales recorded yet.'
                            : 'No receipts match this filter or search.',
                        style: TextStyle(color: p.textMuted),
                      ),
                    ],
                  ),
                ),
              );
            }

            return Column(
              children: filtered.map((rawSale) {
                final Map sale = rawSale as Map;
                final String receiptNo =
                    sale['receiptNumber']?.toString().trim().isNotEmpty == true
                    ? sale['receiptNumber'].toString().trim()
                    : 'Receipt';
                final String receiptBarcode =
                    sale['receiptBarcode']?.toString().trim() ?? '';
                final String status = _saleStatus(sale);
                final bool closed = _isRefundedOrVoided(sale);
                final double total = _saleTotal(sale);
                final int itemCount = _saleItems(sale)
                    .where(
                      (i) => i is Map && !ProductPricingHelper.isDiscountRow(i),
                    )
                    .fold<int>(
                      0,
                      (sum, i) => sum + ProductPricingHelper.safeQuantity(i),
                    );

                return SurfaceCard(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  radius: 14,
                  onTap: () => _showSaleDetailsDialog(sale),
                  child: Row(
                    children: [
                      IconBadge(
                        closed
                            ? Icons.receipt_long_outlined
                            : Icons.receipt_long_rounded,
                        size: 40,
                        color: closed ? p.textMuted : p.primary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              receiptNo,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _formatDateTime(
                                sale['completedAt'] ??
                                    sale['date'] ??
                                    sale['createdAt'] ??
                                    sale['timestamp'],
                              ),
                              style: TextStyle(
                                fontSize: 12,
                                color: p.textMuted,
                              ),
                            ),
                            if (receiptBarcode.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                'code: $receiptBarcode  •  $itemCount '
                                '${itemCount == 1 ? 'item' : 'items'}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: p.textMuted,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '$currency${total.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: closed ? p.textMuted : p.textPrimary,
                              decoration: closed
                                  ? TextDecoration.lineThrough
                                  : TextDecoration.none,
                            ),
                          ),
                          const SizedBox(height: 4),
                          StatusPill(
                            status,
                            color: closed ? p.danger : p.success,
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }
}
