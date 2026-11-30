import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/sales_filter.dart';

export 'package:shopkeeper/utils/sales_filter.dart';

class SalesSummaryTotals {
  const SalesSummaryTotals({
    required this.totalSales,
    required this.totalProfit,
  });

  final double totalSales;
  final double totalProfit;
}

class TotalSalesFilterCard extends StatefulWidget {
  const TotalSalesFilterCard({
    super.key,
    this.title = 'Sales & Profit Summary',
    this.initialFilter = SalesFilterOption.all,
    this.onFilterChanged,
    this.onChanged,
  });

  final String title;
  final SalesFilterOption initialFilter;
  final ValueChanged<SalesFilterOption>? onFilterChanged;

  /// Called with the full filter (option and custom date range) every time
  /// the user changes it, so a sales list can be filtered the same way.
  final ValueChanged<SalesFilter>? onChanged;

  @override
  State<TotalSalesFilterCard> createState() => _TotalSalesFilterCardState();
}

class _TotalSalesFilterCardState extends State<TotalSalesFilterCard> {
  late SalesFilterOption _selectedFilter;
  DateTimeRange? _customRange;

  @override
  void initState() {
    super.initState();
    _selectedFilter = widget.initialFilter;
  }

  SalesFilter get _filter =>
      SalesFilter(option: _selectedFilter, customRange: _customRange);

  void _notifyChanged() {
    widget.onFilterChanged?.call(_selectedFilter);
    widget.onChanged?.call(_filter);
  }

  bool _isVoidOrRefunded(Map sale) {
    final String status =
    (sale['status'] ?? sale['paymentStatus'] ?? '').toString().toLowerCase();
    return status == 'void' ||
        status == 'voided' ||
        status == 'refund' ||
        status == 'refunded' ||
        sale['isVoided'] == true ||
        sale['isRefunded'] == true;
  }

  double _saleAmount(Map sale) {
    if (_isVoidOrRefunded(sale)) return 0.0;
    final dynamic rawTotal = sale['grandTotal'] ??
        sale['total'] ??
        sale['amount'] ??
        sale['totalAmount'] ??
        0.0;
    return ProductPricingHelper.toDouble(rawTotal, 0.0);
  }

  List _saleItems(Map sale) {
    final dynamic rawItems = sale['items'] ?? sale['products'] ?? sale['cart'];
    if (rawItems is List) return rawItems;
    return const [];
  }

  double _resolveItemCostPrice(Map item) {
    final dynamic directCost =
        item['ogPrice'] ?? item['costPrice'] ?? item['cost'];
    if (directCost != null) {
      return ProductPricingHelper.toDouble(directCost, 0.0);
    }

    final String barcode =
    (item['barcode']?.toString() ?? '').trim().toLowerCase();
    final String name = (item['name']?.toString() ?? '').trim().toLowerCase();

    for (final rawProduct in Products.products) {
      if (rawProduct is! Map) continue;
      final String pBarcode =
      (rawProduct['barcode']?.toString() ?? '').trim().toLowerCase();
      final String pName =
      (rawProduct['name']?.toString() ?? '').trim().toLowerCase();

      if ((barcode.isNotEmpty && pBarcode == barcode) ||
          (name.isNotEmpty && pName == name)) {
        return ProductPricingHelper.toDouble(
          rawProduct['ogPrice'] ?? rawProduct['costPrice'] ?? rawProduct['cost'],
          0.0,
        );
      }
    }

    return 0.0;
  }

  double _saleProfit(Map sale) {
    if (_isVoidOrRefunded(sale)) return 0.0;

    final List items = _saleItems(sale);
    double grossRevenue = 0.0;
    double totalCost = 0.0;

    for (final rawItem in items) {
      if (rawItem is! Map || ProductPricingHelper.isDiscountRow(rawItem)) {
        continue;
      }

      final int qty = ProductPricingHelper.safeQuantity(rawItem);
      if (qty <= 0) continue;

      final double sellPrice = ProductPricingHelper.toDouble(
        rawItem['price'] ?? rawItem['sellingPrice'],
        0.0,
      );
      final double unitCost = _resolveItemCostPrice(rawItem);

      grossRevenue += sellPrice * qty;
      totalCost += unitCost * qty;
    }

    if (items.isEmpty) {
      return _saleAmount(sale);
    }

    final double saleDiscount = ProductPricingHelper.toDouble(
      sale['discount'] ?? sale['discounts'] ?? sale['discountAmount'],
      0.0,
    );
    final double netRevenue = (grossRevenue - saleDiscount).clamp(
      0.0,
      double.infinity,
    );

    return netRevenue - totalCost;
  }

  Future<void> _selectCustomRange() async {
    final DateTime now = DateTime.now();
    final DateTimeRange? picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 5),
      initialDateRange: _customRange ??
          DateTimeRange(
            start: DateTime(now.year, now.month, now.day),
            end: DateTime(now.year, now.month, now.day),
          ),
    );
    if (picked != null && mounted) {
      setState(() {
        _customRange = picked;
        _selectedFilter = SalesFilterOption.custom;
      });
      _notifyChanged();
    }
  }

  String _formatDate(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  String _rangeSubtitle() {
    switch (_selectedFilter) {
      case SalesFilterOption.all:
        return 'All recorded sales';
      case SalesFilterOption.today:
        return 'Today (${_formatDate(DateTime.now())})';
      case SalesFilterOption.thisYear:
        return 'Year ${DateTime.now().year}';
      case SalesFilterOption.custom:
        if (_customRange == null) return 'Custom date range';
        return '${_formatDate(_customRange!.start)} - ${_formatDate(_customRange!.end)}';
    }
  }

  SalesSummaryTotals _calculateTotals(List historyItems) {
    double salesTotal = 0.0;
    double profitTotal = 0.0;
    final SalesFilter filter = _filter;

    for (final raw in historyItems) {
      if (raw is! Map) continue;
      if (filter.matches(raw)) {
        salesTotal += _saleAmount(raw);
        profitTotal += _saleProfit(raw);
      }
    }

    return SalesSummaryTotals(
      totalSales: salesTotal,
      totalProfit: profitTotal,
    );
  }

  Widget _buildMetricBox({
    required String label,
    required double amount,
    required String currency,
    required Color valueColor,
  }) {
    final p = context.pal;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: p.surfaceAlt,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: p.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: p.textMuted,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '$currency${amount.toStringAsFixed(2)}',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: valueColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChip({
    required String label,
    required SalesFilterOption option,
  }) {
    final p = context.pal;
    final bool selected = _selectedFilter == option;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      selectedColor: p.primary,
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: selected ? p.onPrimary : p.textPrimary,
      ),
      onSelected: (_) async {
        if (option == SalesFilterOption.custom) {
          await _selectCustomRange();
          return;
        }
        setState(() => _selectedFilter = option);
        _notifyChanged();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String currency = Currencies.selectedSymbol;

    return ValueListenableBuilder<List>(
      valueListenable: History.historyNotifier,
      builder: (context, historyItems, _) {
        final SalesSummaryTotals totals = _calculateTotals(historyItems);

        return SurfaceCard(
          padding: const EdgeInsets.all(16),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CustomTexts.titleText(
                  title: widget.title,
                  fontSize: 16,
                  isLightColor: false,
                ),
                const SizedBox(height: 2),
                Text(
                  _rangeSubtitle(),
                  style: TextStyle(
                    fontSize: 12,
                    color: p.textMuted,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _buildMetricBox(
                      label: 'Total Sales',
                      amount: totals.totalSales,
                      currency: currency,
                      valueColor: p.primary,
                    ),
                    const SizedBox(width: 8),
                    _buildMetricBox(
                      label: 'Total Profit',
                      amount: totals.totalProfit,
                      currency: currency,
                      valueColor: totals.totalProfit >= 0
                          ? p.success
                          : p.danger,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _buildFilterChip(label: 'All', option: SalesFilterOption.all),
                    _buildFilterChip(
                      label: 'Today',
                      option: SalesFilterOption.today,
                    ),
                    _buildFilterChip(
                      label: 'This Year',
                      option: SalesFilterOption.thisYear,
                    ),
                    _buildFilterChip(
                      label: _customRange == null
                          ? 'Custom'
                          : '${_formatDate(_customRange!.start)}–${_formatDate(_customRange!.end)}',
                      option: SalesFilterOption.custom,
                    ),
                  ],
                ),
              ],
          ),
        );
      },
    );
  }
}
