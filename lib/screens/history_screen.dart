import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/barcode_actions.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/inline_barcode_scanner_box.dart';
import 'package:shopkeeper/widgets/print_receipt_widget.dart';

enum _HistoryFilter { all, today, thisYear, betweenDates }

class HistoryScreen extends StatefulWidget {
  final Future<void> Function(Map<String, dynamic> sale)? onPrintReceipt;

  const HistoryScreen({super.key, this.onPrintReceipt});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final TextEditingController _searchController = TextEditingController();

  bool _isSearching = false;
  bool _isScanning = false;
  String _barcodeQuery = '';

  _HistoryFilter _selectedFilter = _HistoryFilter.all;
  DateTime _selectedDate = DateTime.now();
  bool _useSelectedDate = false;
  DateTimeRange? _customDateRange;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _pad2(int n) => n.toString().padLeft(2, '0');

  String _formatDate(DateTime dt) =>
      '${dt.year}-${_pad2(dt.month)}-${_pad2(dt.day)}';

  String _formatDateTime(DateTime dt) =>
      '${_pad2(dt.day)}/${_pad2(dt.month)}/${dt.year} ${_pad2(dt.hour)}:${_pad2(dt.minute)}';

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  DateTime _startOfDay(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  DateTime _endOfDay(DateTime dt) =>
      DateTime(dt.year, dt.month, dt.day, 23, 59, 59, 999);

  Future<void> _pickCalendarDate() async {
    final DateTime now = DateTime.now();
    final DateTime initialDate = _useSelectedDate ? _selectedDate : now;

    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 5),
    );

    if (picked == null || !mounted) return;
    setState(() {
      _selectedDate = picked;
      _useSelectedDate = true;
      _selectedFilter = _HistoryFilter.today;
      _customDateRange = null;
    });
  }

  Future<void> _pickDateRange() async {
    final DateTime now = DateTime.now();
    final DateTimeRange initialRange =
        _customDateRange ??
        DateTimeRange(start: DateTime(now.year, now.month, 1), end: now);

    final DateTimeRange? picked = await showDateRangePicker(
      context: context,
      initialDateRange: initialRange,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 5),
    );

    if (picked == null || !mounted) return;
    setState(() {
      _customDateRange = picked;
      _selectedFilter = _HistoryFilter.betweenDates;
      _useSelectedDate = false;
    });
  }

  void _applyFilter(_HistoryFilter filter) {
    if (filter == _HistoryFilter.betweenDates) {
      _pickDateRange();
      return;
    }

    setState(() {
      _selectedFilter = filter;
      if (filter == _HistoryFilter.today) {
        _useSelectedDate = true;
        _selectedDate = DateTime.now();
        _customDateRange = null;
      } else {
        _useSelectedDate = false;
        _customDateRange = null;
      }
    });
  }

  void _toggleSearch() {
    setState(() {
      _isSearching = !_isSearching;
      if (!_isSearching) {
        _isScanning = false;
        _searchController.clear();
        _barcodeQuery = '';
      }
    });
  }

  void _toggleScanner() {
    setState(() {
      _isScanning = !_isScanning;
      if (_isScanning) {
        _isSearching = true;
      }
    });
  }

  void _onReceiptBarcodeScanned(String code) {
    final String cleaned = code.trim();
    if (cleaned.isEmpty || !_isScanning) return;

    final Map<String, dynamic>? matchedSale =
        BarcodeActions.findSaleByReceiptBarcode(cleaned);

    setState(() {
      _isScanning = false;
      _isSearching = true;
      _searchController.text = cleaned;
      _barcodeQuery = cleaned.toLowerCase();
    });

    if (matchedSale == null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No receipt found for barcode: $cleaned'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  List _filterSales(List sales) {
    final DateTime now = DateTime.now();

    return sales.where((sale) {
      final DateTime completedAt = (sale['completedAt'] as DateTime?) ?? now;

      if (_useSelectedDate && !_isSameDay(completedAt, _selectedDate)) {
        return false;
      }

      switch (_selectedFilter) {
        case _HistoryFilter.all:
          break;
        case _HistoryFilter.today:
          final DateTime targetDay = _useSelectedDate ? _selectedDate : now;
          if (!_isSameDay(completedAt, targetDay)) return false;
          break;
        case _HistoryFilter.thisYear:
          if (completedAt.year != now.year) return false;
          break;
        case _HistoryFilter.betweenDates:
          if (_customDateRange != null) {
            final DateTime start = _startOfDay(_customDateRange!.start);
            final DateTime end = _endOfDay(_customDateRange!.end);
            if (completedAt.isBefore(start) || completedAt.isAfter(end)) {
              return false;
            }
          }
          break;
      }

      if (_barcodeQuery.isNotEmpty) {
        final String barcode =
            sale['receiptBarcode']?.toString().toLowerCase() ?? '';
        if (!barcode.contains(_barcodeQuery)) return false;
      }

      return true;
    }).toList();
  }

  Map<String, Map<String, dynamic>> _aggregateSoldProductsThisYear(
    List allSales,
  ) {
    final int currentYear = DateTime.now().year;
    final Map<String, Map<String, dynamic>> summary = {};

    for (final sale in allSales) {
      final DateTime completedAt =
          (sale['completedAt'] as DateTime?) ?? DateTime.now();
      if (completedAt.year != currentYear) continue;

      final List items = (sale['items'] as List?) ?? const [];
      for (final rawItem in items) {
        if (rawItem is! Map) continue;
        final String key = (rawItem['barcode']?.toString().isNotEmpty == true)
            ? rawItem['barcode'].toString()
            : (rawItem['name']?.toString() ?? 'Unknown');
        final String name = rawItem['name']?.toString() ?? 'Item';
        final int qty = (rawItem['quantity'] as num?)?.toInt() ?? 1;
        final double price = (rawItem['price'] as num?)?.toDouble() ?? 0.0;
        final double lineTotal = price * qty;

        if (!summary.containsKey(key)) {
          summary[key] = {'name': name, 'qty': 0, 'revenue': 0.0};
        }
        summary[key]!['qty'] = (summary[key]!['qty'] as int) + qty;
        summary[key]!['revenue'] =
            (summary[key]!['revenue'] as double) + lineTotal;
      }
    }

    return summary;
  }

  void _showProductsSoldThisYearDialog(List allSales) {
    final int year = DateTime.now().year;
    final Map<String, Map<String, dynamic>> productMap =
        _aggregateSoldProductsThisYear(allSales);
    final List rows = productMap.values.toList()
      ..sort((a, b) => (b['qty'] as int).compareTo(a['qty'] as int));

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Products Sold in $year'),
        content: SizedBox(
          width: double.maxFinite,
          child: rows.isEmpty
              ? const Text('No products sold this year yet.')
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const Divider(height: 12),
                  itemBuilder: (_, i) {
                    final row = rows[i];
                    final String name = row['name']?.toString() ?? 'Item';
                    final int qty = (row['qty'] as int?) ?? 0;
                    final double revenue = (row['revenue'] as double?) ?? 0.0;
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(child: Text('$name  (x$qty)')),
                        Text('\$${revenue.toStringAsFixed(2)}'),
                      ],
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  double _calculateTotalSales(List sales) {
    return sales.fold<double>(
      0.0,
      (sum, sale) => sum + ((sale['grandTotal'] as num?)?.toDouble() ?? 0.0),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List>(
      valueListenable: History.historyNotifier,
      builder: (context, sales, _) {
        final filteredSales = _filterSales(sales);
        final double totalSalesAmount = _calculateTotalSales(filteredSales);

        return ListView(
          padding: const EdgeInsets.all(15),
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                CustomTexts.titleText(title: 'Sales History'),
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Calendar (default: today)',
                      onPressed: _pickCalendarDate,
                      icon: const Icon(Icons.calendar_today),
                    ),
                    IconButton(
                      tooltip: 'Scan receipt barcode',
                      onPressed: _toggleScanner,
                      icon: Icon(
                        _isScanning
                            ? Icons.videocam_off
                            : Icons.qr_code_scanner,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Search by barcode',
                      onPressed: _toggleSearch,
                      icon: Icon(_isSearching ? Icons.close : Icons.search),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CustomTexts.subTitleText(
                          title: _useSelectedDate
                              ? 'Date: ${_formatDate(_selectedDate)}'
                              : _selectedFilter ==
                                        _HistoryFilter.betweenDates &&
                                    _customDateRange != null
                              ? '${_formatDate(_customDateRange!.start)} -> ${_formatDate(_customDateRange!.end)}'
                              : _selectedFilter == _HistoryFilter.thisYear
                              ? 'Year: ${DateTime.now().year}'
                              : 'All Filtered Sales',
                        ),
                        CustomTexts.subTitleText(
                          title: '${filteredSales.length} sale(s)',
                        ),
                      ],
                    ),
                    CustomTexts.titleText(
                      title: '\$${totalSalesAmount.toStringAsFixed(2)}',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('All'),
                    selected:
                        _selectedFilter == _HistoryFilter.all &&
                        !_useSelectedDate,
                    onSelected: (_) => _applyFilter(_HistoryFilter.all),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: Text(
                      _useSelectedDate ? _formatDate(_selectedDate) : 'Today',
                    ),
                    selected:
                        _selectedFilter == _HistoryFilter.today ||
                        _useSelectedDate,
                    onSelected: (_) => _applyFilter(_HistoryFilter.today),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('This Year'),
                    selected: _selectedFilter == _HistoryFilter.thisYear,
                    onSelected: (_) => _applyFilter(_HistoryFilter.thisYear),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('Between Dates'),
                    selected: _selectedFilter == _HistoryFilter.betweenDates,
                    onSelected: (_) =>
                        _applyFilter(_HistoryFilter.betweenDates),
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    label: const Text('Products This Year'),
                    avatar: const Icon(Icons.inventory_2, size: 16),
                    onPressed: () => _showProductsSoldThisYearDialog(sales),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (_isScanning) ...[
              InlineBarcodeScannerBox(
                height: 220,
                onBarcodeDetected: _onReceiptBarcodeScanned,
                onClose: () {
                  if (mounted) {
                    setState(() => _isScanning = false);
                  }
                },
              ),
              const SizedBox(height: 10),
            ],
            if (_isSearching) ...[
              TextField(
                controller: _searchController,
                autofocus: !_isScanning,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  hintText: 'Search or scan receipt barcode...',
                  prefixIcon: const Icon(Icons.receipt_long),
                  suffixIcon: _barcodeQuery.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _barcodeQuery = '');
                          },
                        )
                      : null,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onChanged: (value) {
                  setState(() => _barcodeQuery = value.trim().toLowerCase());
                },
              ),
              const SizedBox(height: 10),
            ],
            if (filteredSales.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Center(
                  child: CustomTexts.subTitleText(
                    title: sales.isEmpty
                        ? 'No completed sales yet.'
                        : 'No matching sales found.',
                  ),
                ),
              )
            else
              ...filteredSales.map((sale) {
                final String receiptBarcode =
                    sale['receiptBarcode']?.toString() ?? 'N/A';
                final DateTime completedAt =
                    (sale['completedAt'] as DateTime?) ?? DateTime.now();
                final double grandTotal =
                    (sale['grandTotal'] as num?)?.toDouble() ?? 0.0;

                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ExpansionTile(
                    initiallyExpanded: _barcodeQuery.isNotEmpty,
                    title: CustomTexts.titleText(
                      title:
                          'Barcode: $receiptBarcode  •  \$${grandTotal.toStringAsFixed(2)}',
                    ),
                    subtitle: CustomTexts.subTitleText(
                      title: _formatDateTime(completedAt),
                    ),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        child: PrintReceiptWidget(
                          sale: sale,
                          buttonLabel: 'Reprint Receipt',
                          onPrint: widget.onPrintReceipt,
                        ),
                      ),
                    ],
                  ),
                );
              }),
          ],
        );
      },
    );
  }
}
