import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/eod_report.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/printing/receipt_printer.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/tills/till_service.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/receipt_view.dart';

/// End-of-Day (Z) report: pick a till and a day, count the drawer, see the
/// variance, and print it (system printer, or 58 / 80 mm thermal).
class EodReportScreen extends StatefulWidget {
  const EodReportScreen({super.key, this.day});

  /// The day shown first (today when null).
  final DateTime? day;

  @override
  State<EodReportScreen> createState() => _EodReportScreenState();
}

class _EodReportScreenState extends State<EodReportScreen> {
  static const String _all = '';

  late DateTime _day;
  String _tillId = _all;
  final TextEditingController _counted = TextEditingController();

  @override
  void initState() {
    super.initState();
    _day = widget.day ?? DateTime.now();
    final String current = TillStamp.currentId;
    if (current.isNotEmpty && _tills.any((t) => t.id == current)) {
      _tillId = current;
    }
  }

  @override
  void dispose() {
    _counted.dispose();
    super.dispose();
  }

  List<Till> get _tills => TillService.instance.tills;

  String _money(double v) {
    final String cur = Currencies.selectedSymbol;
    // Rounding then + 0.0 turns -0.0 into 0.0, so nothing shows "-0.00".
    final double r = (v * 100).roundToDouble() / 100 + 0.0;
    return r < 0
        ? '-$cur${(-r).toStringAsFixed(2)}'
        : '$cur${r.toStringAsFixed(2)}';
  }

  /// Devices that worked as [tillId] (from its sales, and this device).
  Set<String> _devicesOf(String tillId) => {
    for (final dynamic s in History.historyNotifier.value)
      if (s is Map && s['tillId']?.toString() == tillId)
        ?s['deviceId']?.toString(),
    if (TillStamp.currentId == tillId) LocalStore.instance.deviceId,
  }..remove('');

  EodSummary _summary() {
    final window = dayWindow(_day);
    final double? counted = double.tryParse(_counted.text.trim());
    final Till? till = _tills.where((t) => t.id == _tillId).firstOrNull;
    return summarizeDay(
      sales: History.historyNotifier.value,
      entries: CashBook.instance.entries.value,
      from: window.from,
      to: window.to,
      tillId: till?.id,
      tillName: till?.name ?? 'All tills',
      deviceIds: till == null ? const {} : _devicesOf(till.id),
      countedCash: counted,
    );
  }

  Future<void> _pickDay() async {
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(now.year - 5),
      lastDate: now,
    );
    if (picked != null && mounted) setState(() => _day = picked);
  }

  Future<void> _print(ReceiptData data) async {
    final PrintResult r = await ReceiptPrinter.instance.printData(
      data,
      jobName: 'Z report',
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(r.message)));
  }

  Widget _variance(EodSummary s) {
    final p = context.pal;
    final CashVariance? status = s.varianceStatus;
    final double? v = s.variance;
    if (status == null || v == null) {
      return Text(
        'Expected cash in the drawer: ${_money(s.expectedCash)}',
        key: const Key('eod-expected'),
        style: TextStyle(color: p.textMuted, fontSize: 13),
      );
    }
    final (String text, Color color) = switch (status) {
      CashVariance.balanced => ('Balanced', p.success),
      CashVariance.over => ('Over by ${_money(v)}', p.warning),
      CashVariance.short => ('Short by ${_money(-v)}', p.danger),
    };
    return Text(
      '$text (expected ${_money(s.expectedCash)})',
      key: const Key('eod-variance'),
      style: TextStyle(fontWeight: FontWeight.w700, color: color),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('End of Day (Z) report')),
      body: ListenableBuilder(
        listenable: Listenable.merge([
          History.historyNotifier,
          CashBook.instance.entries,
        ]),
        builder: (context, _) {
          final EodSummary s = _summary();
          final ReceiptData data = buildEodReport(s);
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 220,
                    child: DropdownButtonFormField<String>(
                      key: const Key('eod-till'),
                      initialValue: _tillId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Till',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: _all,
                          child: Text('All tills'),
                        ),
                        for (final Till t in _tills)
                          DropdownMenuItem(
                            value: t.id,
                            child: Text(
                              t.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => setState(() => _tillId = v ?? _all),
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const Key('eod-day'),
                    onPressed: _pickDay,
                    icon: const Icon(Icons.calendar_today_rounded, size: 16),
                    label: Text(ReceiptData.formatDate(_day).substring(0, 10)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('eod-counted'),
                controller: _counted,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
                decoration: InputDecoration(
                  labelText: 'Counted cash (optional)',
                  prefixText: Currencies.selectedSymbol,
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
                onTapOutside: (_) => FocusScope.of(context).unfocus(),
              ),
              const SizedBox(height: 6),
              _variance(s),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: ElevatedButton.icon(
                  key: const Key('eod-print'),
                  onPressed: () => _print(data),
                  icon: const Icon(Icons.print_rounded, size: 18),
                  label: const Text('Print Z report'),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: ReceiptView(data: data),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
