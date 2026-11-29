import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_colors.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

enum SalesFilterOption { all, today, thisYear, custom }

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
  });

  final String title;
  final SalesFilterOption initialFilter;
  final ValueChanged<SalesFilterOption>? onFilterChanged;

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

  DateTime? _parseSingleDate(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw.toLocal();

    if (raw is num) {
      final int n = raw.toInt();
      if (n <= 0) return null;
      // Handle 10-digit Unix seconds vs 13-digit milliseconds
      final int ms = n < 10000000000 ? n * 1000 : n;
      return DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    }

    final String text = raw.toString().trim();
    if (text.isEmpty) return null;

    // Numeric string timestamp
    final int? numeric = int.tryParse(text);
    if (numeric != null && numeric > 0) {
      final int ms = numeric < 10000000000 ? numeric * 1000 : numeric;
      return DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    }

    // Standard ISO / RFC date strings
    final DateTime? iso = DateTime.tryParse(text);
    if (iso != null) return iso.toLocal();

    // Common UK/slash/dash date formats: dd/MM/yyyy or dd-MM-yyyy (with optional HH:mm[:ss])
    final RegExp slashDashRegex = RegExp(
      r'^(\d{1,2})[/-](\d{1,2})[/-](\d{2,4})(?:[,\s]+(\d{1,2}):(\d{2})(?::(\d{2}))?)?$',
    );
    final Match? match = slashDashRegex.firstMatch(text);
    if (match != null) {
      final int day = int.parse(match.group(1)!);
      final int month = int.parse(match.group(2)!);
      int year = int.parse(match.group(3)!);
      if (year < 100) year += 2000;
      final int hour = int.tryParse(match.group(4) ?? '0') ?? 0;
      final int minute = int.tryParse(match.group(5) ?? '0') ?? 0;
      final int second = int.tryParse(match.group(6) ?? '0') ?? 0;
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
        return DateTime(year, month, day, hour, minute, second);
      }
    }

    return null;
  }

  DateTime? _parseSaleDate(Map sale) {
    const List<String> candidateKeys = [
      'date',
      'createdAt',
      'timestamp',
      'dateTime',
      'datetime',
      'saleDate',
      'orderDate',
      'time',
    ];

    for (final String key in candidateKeys) {
      if (sale.containsKey(key) && sale[key] != null) {
        final DateTime? parsed = _parseSingleDate(sale[key]);
        if (parsed != null) return parsed;
      }
    }

    // Fallback: scan any map value that parses as a DateTime
    for (final dynamic value in sale.values) {
      if (value is DateTime || value is int) {
        final DateTime? parsed = _parseSingleDate(value);
        if (parsed != null) return parsed;
      } else if (value is String) {
        final DateTime? parsed = _parseSingleDate(value);
        if (parsed != null) return parsed;
      }
    }

    return null;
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

  bool _matchesFilter(DateTime? date) {
    if (_selectedFilter == SalesFilterOption.all) return true;
    if (date == null) return false;

    final DateTime now = DateTime.now();
    final DateTime saleDay = DateTime(date.year, date.month, date.day);

    if (_selectedFilter == SalesFilterOption.today) {
      final DateTime today = DateTime(now.year, now.month, now.day);
      return saleDay == today;
    }
    if (_selectedFilter == SalesFilterOption.thisYear) {
      return date.year == now.year;
    }
    if (_selectedFilter == SalesFilterOption.custom) {
      if (_customRange == null) return true;
      final DateTime startDay = DateTime(
        _customRange!.start.year,
        _customRange!.start.month,
        _customRange!.start.day,
      );
      final DateTime endDay = DateTime(
        _customRange!.end.year,
        _customRange!.end.month,
        _customRange!.end.day,
      );
      return !saleDay.isBefore(startDay) && !saleDay.isAfter(endDay);
    }
    return true;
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
      widget.onFilterChanged?.call(_selectedFilter);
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

    for (final raw in historyItems) {
      if (raw is! Map) continue;
      final DateTime? saleDate = _parseSaleDate(raw);
      if (_matchesFilter(saleDate)) {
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
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.grey.shade50,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Colors.grey.shade600,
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
    final bool selected = _selectedFilter == option;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      selectedColor: CustomColors.primaryColor,
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: selected ? Colors.white : Colors.black87,
      ),
      onSelected: (_) async {
        if (option == SalesFilterOption.custom) {
          await _selectCustomRange();
          return;
        }
        setState(() => _selectedFilter = option);
        widget.onFilterChanged?.call(option);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final String currency = Currencies.selectedSymbol;

    return ValueListenableBuilder<List>(
      valueListenable: History.historyNotifier,
      builder: (context, historyItems, _) {
        final SalesSummaryTotals totals = _calculateTotals(historyItems);

        return Card(
          elevation: 1,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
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
                    color: Colors.grey.shade600,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _buildMetricBox(
                      label: 'Total Sales',
                      amount: totals.totalSales,
                      currency: currency,
                      valueColor: CustomColors.primaryColor,
                    ),
                    const SizedBox(width: 8),
                    _buildMetricBox(
                      label: 'Total Profit',
                      amount: totals.totalProfit,
                      currency: currency,
                      valueColor: totals.totalProfit >= 0
                          ? Colors.green.shade700
                          : Colors.red.shade700,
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
          ),
        );
      },
    );
  }
}