import 'package:flutter/material.dart';
import 'package:shopkeeper/reports/sales_reports.dart';
import 'package:shopkeeper/stock/stock_value.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/sales_filter.dart';

export 'package:shopkeeper/utils/sales_filter.dart';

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

  Future<void> _selectCustomRange() async {
    final DateTime now = DateTime.now();
    final DateTimeRange? picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 5),
      initialDateRange:
          _customRange ??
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

  /// The filtered sales added up, the same way as the Reports screen.
  SaleFigures _calculateTotals(List historyItems) {
    final SalesFilter filter = _filter;
    SaleFigures total = const SaleFigures();
    for (final dynamic sale in historyItems) {
      if (sale is Map && filter.matches(sale)) total += SaleFigures.of(sale);
    }
    return total;
  }

  Widget _buildMetricBox({
    required String label,
    required double amount,
    required Key key,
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
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                StockValue.money(amount),
                key: key,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: valueColor,
                ),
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
    return ValueListenableBuilder<List>(
      valueListenable: History.historyNotifier,
      builder: (context, historyItems, _) {
        final SaleFigures totals = _calculateTotals(historyItems);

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
                '${_rangeSubtitle()} · tax is not counted as profit',
                style: TextStyle(fontSize: 12, color: p.textMuted),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  _buildMetricBox(
                    label: 'Total Sales',
                    amount: totals.revenue,
                    key: const Key('summary-sales'),
                    valueColor: p.primary,
                  ),
                  const SizedBox(width: 8),
                  _buildMetricBox(
                    label: 'Total Profit',
                    amount: totals.profit,
                    key: const Key('summary-profit'),
                    valueColor: totals.profit >= 0 ? p.success : p.danger,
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
