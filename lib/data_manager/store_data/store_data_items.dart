part of '../store_data_screen.dart';

/// One row in a category's list.
class _DataItem {
  const _DataItem({
    required this.title,
    required this.subtitle,
    required this.deletable,
    this.whyNot = '',
    this.saleId,
    this.cashId,
    this.row,
  });

  final String title;
  final String subtitle;
  final bool deletable;

  /// Why it can't be deleted (shown instead of the delete button).
  final String whyNot;

  final String? saleId;
  final String? cashId;

  /// The product / discount / member row.
  final Map? row;

  bool matches(String query) {
    if (query.isEmpty) return true;
    final String q = query.toLowerCase();
    return title.toLowerCase().contains(q) ||
        subtitle.toLowerCase().contains(q);
  }

  static String _money(dynamic v) =>
      '${Currencies.selectedSymbol}'
      '${ProductPricingHelper.toDouble(v, 0).toStringAsFixed(2)}';

  /// "3 items": units sold, not counting discount lines.
  static String _itemsLabel(Map sale) {
    final dynamic items = sale['items'];
    int units = 0;
    if (items is List) {
      for (final dynamic i in items) {
        if (i is Map && !ProductPricingHelper.isDiscountRow(i)) {
          units += ProductPricingHelper.safeQuantity(i);
        }
      }
    }
    return '$units ${units == 1 ? 'item' : 'items'}';
  }

  static String _cashLabel(CashEntryType t) => switch (t) {
    CashEntryType.shiftOpen => 'Shift opened',
    CashEntryType.shiftClose => 'Shift closed',
    CashEntryType.cashIn => 'Cash in',
    CashEntryType.cashOut => 'Cash out',
    CashEntryType.expense => 'Expense',
  };

  /// The rows of [category], newest records first.
  static List<_DataItem> of(DataCategory category, {DateTime? now}) {
    switch (category) {
      case DataCategory.sales:
        final List<Map> sales =
            [
              for (final dynamic s in History.historyNotifier.value)
                if (s is Map) s,
            ]..sort(
              (a, b) => DataCleanup.soldAt(b).compareTo(DataCleanup.soldAt(a)),
            );
        return [
          for (final Map s in sales)
            _DataItem(
              title:
                  '${s['receiptNumber'] ?? SyncLogic.saleId(s)} · '
                  '${_money(s['grandTotal'] ?? s['total'])}',
              subtitle:
                  '${ReceiptData.formatDate(DataCleanup.soldAt(s))} · '
                  '${_itemsLabel(s)}',
              deletable: DataCleanup.canDeleteSale(s, now: now),
              whyNot: 'Less than a month old',
              saleId: SyncLogic.saleId(s),
            ),
        ];
      case DataCategory.cash:
        final List<CashEntry> cash = CashBook.instance.entries.value.reversed
            .toList();
        return [
          for (final CashEntry e in cash)
            _DataItem(
              title:
                  '${e.removes.isEmpty ? _cashLabel(e.type) : 'Expense removed'} · ${_money(e.amount)}',
              subtitle: [
                ReceiptData.formatDate(e.at),
                if (e.note.isNotEmpty) e.note,
                if (e.deviceName.isNotEmpty) e.deviceName,
              ].join(' · '),
              deletable: DataCleanup.canDeleteCash(e, now: now),
              whyNot:
                  e.type == CashEntryType.shiftOpen ||
                      e.type == CashEntryType.shiftClose
                  ? 'Removed with its shift (clean up by date)'
                  : 'Recent or in an open shift',
              cashId: e.id,
            ),
        ];
      case DataCategory.products:
        return [
          for (final dynamic p in Products.products)
            if (p is Map)
              _DataItem(
                title: '${p['name'] ?? ''}',
                subtitle:
                    '${p['barcode'] ?? ''} · stock '
                    '${ProductPricingHelper.toInt(p['stock'])}',
                deletable: true,
                row: p,
              ),
        ];
      case DataCategory.discounts:
        return [
          for (final dynamic d in Discounts.discounts)
            if (d is Map)
              _DataItem(
                title: '${d['name'] ?? ''}',
                subtitle: [
                  '${d['barcode'] ?? ''}',
                  ProductPricingHelper.discountExpiryReason(d, now: now),
                ].where((s) => s.isNotEmpty).join(' · '),
                deletable: true,
                row: d,
              ),
        ];
      case DataCategory.members:
        return [
          for (final dynamic m in Members.members)
            if (m is Map)
              _DataItem(
                title: '${m['name'] ?? ''}',
                subtitle: [
                  '${m['phone'] ?? m['email'] ?? ''}',
                  Membership.statusOf(
                    m,
                    sales: History.historyNotifier.value,
                    now: now,
                  ).label,
                ].where((s) => s.isNotEmpty).join(' · '),
                deletable: true,
                row: m,
              ),
        ];
    }
  }
}
