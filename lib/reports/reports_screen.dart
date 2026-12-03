import 'package:flutter/material.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/reports/sales_reports.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';

/// The report periods offered on the Reports screen.
enum ReportPeriod { today, week, month, quarter }

/// Reports: best sellers, profit by product, sales by hour and weekday, and
/// slow movers, for a chosen period.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, this.now});

  /// "Now" for the period (tests).
  final DateTime? now;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  ReportPeriod _period = ReportPeriod.week;
  bool _byRevenue = false;

  static String _label(ReportPeriod p) => switch (p) {
    ReportPeriod.today => 'Today',
    ReportPeriod.week => '7 days',
    ReportPeriod.month => '30 days',
    ReportPeriod.quarter => '90 days',
  };

  ({DateTime from, DateTime to}) _window() {
    final DateTime now = widget.now ?? DateTime.now();
    final DateTime end = DateTime(now.year, now.month, now.day, 23, 59, 59);
    final int days = switch (_period) {
      ReportPeriod.today => 0,
      ReportPeriod.week => 6,
      ReportPeriod.month => 29,
      ReportPeriod.quarter => 89,
    };
    return (from: DateTime(now.year, now.month, now.day - days), to: end);
  }

  String _money(double v) {
    final double r = (v * 100).roundToDouble() / 100 + 0.0;
    final String cur = Currencies.selectedSymbol;
    return r < 0
        ? '-$cur${(-r).toStringAsFixed(2)}'
        : '$cur${r.toStringAsFixed(2)}';
  }

  Widget _tile(String label, String value, {Key? key}) {
    final p = context.pal;
    return SizedBox(
      width: 150,
      child: SurfaceCard(
        key: key,
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 12, color: p.textMuted)),
            const SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: p.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(String title, Key key, List<Widget> children) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: SurfaceCard(
        key: key,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }

  /// A labelled horizontal bar; [fraction] of the widest bar.
  Widget _bar(String label, double fraction, String value) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: p.textMuted),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) => Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  height: 12,
                  width: c.maxWidth * fraction.clamp(0.0, 1.0),
                  decoration: BoxDecoration(
                    color: p.primary,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 92,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 12, color: p.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _empty(String text) => Text(
    text,
    style: TextStyle(color: context.pal.textMuted, fontSize: 13),
  );

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Scaffold(
      appBar: AppBar(title: const Text('Reports')),
      body: ValueListenableBuilder<List>(
        valueListenable: History.historyNotifier,
        builder: (context, sales, _) {
          final w = _window();
          final SalesReport r = SalesReport.build(
            sales: sales,
            from: w.from,
            to: w.to,
          );
          final List<ProductStats> best = _byRevenue
              ? r.bestByRevenue()
              : r.bestByQty();
          final List<ProductStats> profit = r.profitByProduct();
          final List<SlowMover> slow = r
              .slowMovers(Products.products)
              .take(15)
              .toList();
          final double maxHour = r.revenueByHour.fold(
            0.0,
            (m, v) => v > m ? v : m,
          );
          final double maxDay = r.revenueByWeekday.fold(
            0.0,
            (m, v) => v > m ? v : m,
          );
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              Wrap(
                spacing: 8,
                children: [
                  for (final ReportPeriod per in ReportPeriod.values)
                    ChoiceChip(
                      key: Key('report-period-${per.name}'),
                      label: Text(_label(per)),
                      selected: _period == per,
                      onSelected: (_) => setState(() => _period = per),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '${ReceiptData.formatDate(w.from).substring(0, 10)} – '
                '${ReceiptData.formatDate(w.to).substring(0, 10)} · voided and '
                'refunded sales left out · profit is before tax',
                style: TextStyle(fontSize: 12, color: p.textMuted),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _tile(
                    'Sales',
                    '${r.saleCount}',
                    key: const Key('report-sales'),
                  ),
                  _tile(
                    'Revenue',
                    _money(r.revenue),
                    key: const Key('report-revenue'),
                  ),
                  _tile('Revenue ex tax', _money(r.revenueExTax)),
                  _tile(
                    'Gross profit',
                    _money(r.profit),
                    key: const Key('report-profit-total'),
                  ),
                  _tile('Average sale', _money(r.averageSale)),
                ],
              ),
              _section('Best sellers', const Key('report-best'), [
                Row(
                  children: [
                    ChoiceChip(
                      key: const Key('best-by-qty'),
                      label: const Text('By quantity'),
                      selected: !_byRevenue,
                      onSelected: (_) => setState(() => _byRevenue = false),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      key: const Key('best-by-revenue'),
                      label: const Text('By revenue'),
                      selected: _byRevenue,
                      onSelected: (_) => setState(() => _byRevenue = true),
                    ),
                  ],
                ),
                if (best.isEmpty) _empty('No sales in this period.'),
                for (int i = 0; i < best.length; i++)
                  ListTile(
                    key: Key('best-$i'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Text('${i + 1}.'),
                    title: Text(best[i].name),
                    subtitle: best[i].kg > 0
                        ? Text('${best[i].kg.toStringAsFixed(3)} kg')
                        : null,
                    trailing: Text(
                      _byRevenue
                          ? _money(best[i].revenue)
                          : '${best[i].qty} sold',
                    ),
                  ),
              ]),
              _section('Profit by product', const Key('report-profit'), [
                if (profit.isEmpty) _empty('No sales in this period.'),
                for (final ProductStats s in profit)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.name),
                    subtitle: Text(
                      '${s.qty} sold · revenue ex tax ${_money(s.revenueExTax)}'
                      ' · cost ${_money(s.cost)}',
                    ),
                    trailing: Text(
                      '${_money(s.profit)}\n'
                      '${s.marginPercent.toStringAsFixed(0)}%',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        color: s.profit < 0 ? p.danger : p.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ]),
              _section('Sales by hour', const Key('report-hours'), [
                if (r.saleCount == 0) _empty('No sales in this period.'),
                if (r.peakHour != null)
                  Text(
                    'Busiest: ${r.peakHour.toString().padLeft(2, '0')}:00',
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                for (int h = 0; h < 24; h++)
                  if (r.salesByHour[h] > 0)
                    _bar(
                      '${h.toString().padLeft(2, '0')}:00',
                      maxHour == 0 ? 0 : r.revenueByHour[h] / maxHour,
                      '${_money(r.revenueByHour[h])} (${r.salesByHour[h]})',
                    ),
              ]),
              _section('Sales by day of week', const Key('report-weekdays'), [
                if (r.peakWeekday != null)
                  Text(
                    'Busiest: ${SalesReport.weekdayNames[r.peakWeekday!]}',
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                for (int d = 0; d < 7; d++)
                  _bar(
                    SalesReport.weekdayNames[d],
                    maxDay == 0 ? 0 : r.revenueByWeekday[d] / maxDay,
                    '${_money(r.revenueByWeekday[d])} (${r.salesByWeekday[d]})',
                  ),
              ]),
              _section('Slow movers', const Key('report-slow'), [
                Text(
                  'Sold 1 or fewer in this period. Consider a promotion, a '
                  'better spot on the shelf, or ordering less.',
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
                if (slow.isEmpty) _empty('Everything is selling.'),
                for (final SlowMover m in slow)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(m.name),
                    subtitle: Text(
                      [
                        '${m.qty} sold',
                        if (m.stock != null) '${m.stock} in stock',
                        m.lastSoldAt == null
                            ? 'never sold'
                            : 'last sold ${ReceiptData.formatDate(m.lastSoldAt!).substring(0, 10)}',
                      ].join(' · '),
                    ),
                  ),
              ]),
            ],
          );
        },
      ),
    );
  }
}
