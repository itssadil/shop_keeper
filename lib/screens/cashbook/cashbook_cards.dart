part of '../cashbook_screen.dart';

/// The shift cards, cash entries and past shifts on the Cash Book screen.
extension _CashbookCards on _CashbookScreenState {
  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  Widget _line(String label, double value, {bool bold = false, Color? color}) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: bold ? p.textPrimary : p.textMuted,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          Text(
            _money(value),
            style: TextStyle(
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: color ?? p.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _openShiftCard(Shift shift, ShiftSummary s) {
    final p = context.pal;
    final List<String> methods = s.methods.toList()..sort();
    return SurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              StatusPill('Shift open', color: p.success),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'since ${_time(shift.openedAt)}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'Expected in drawer',
            style: TextStyle(fontSize: 12, color: p.textMuted),
          ),
          Text(
            _money(s.expectedCash),
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: p.primary,
            ),
          ),
          const SizedBox(height: 10),
          _line('Opening float', s.openingFloat),
          _line('Cash takings (net)', s.netFor('Cash')),
          _line('Cash in', s.cashIn),
          _line('Cash out', -s.cashOut),
          _line('Expenses', -s.expenses),
          if (methods.isNotEmpty) ...[
            const Divider(height: 20),
            Text(
              'Takings by payment method',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: p.textMuted,
              ),
            ),
            const SizedBox(height: 4),
            for (final m in methods) _line(m, s.netFor(m)),
            _line('Total', s.netTakings, bold: true),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _record(CashEntryType.cashIn),
                icon: const Icon(Icons.add_circle_outline, size: 18),
                label: const Text('Cash in'),
              ),
              OutlinedButton.icon(
                onPressed: () => _record(CashEntryType.cashOut),
                icon: const Icon(Icons.remove_circle_outline, size: 18),
                label: const Text('Cash out'),
              ),
              OutlinedButton.icon(
                onPressed: () => _record(CashEntryType.expense),
                icon: const Icon(Icons.receipt_outlined, size: 18),
                label: const Text('Expense'),
              ),
              TextButton.icon(
                onPressed: () => _showReport(s),
                icon: const Icon(Icons.summarize_outlined, size: 18),
                label: const Text('Report so far'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: p.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: _closeShift,
            icon: const Icon(Icons.lock_clock_rounded),
            label: const Text('Close shift & count cash'),
          ),
        ],
      ),
    );
  }

  Widget _closedCard() {
    final p = context.pal;
    return SurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              StatusPill('No open shift', color: p.textMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _tillName,
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.textMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Open a shift to track the cash drawer: the opening float, cash '
            'sales, cash in/out and expenses, and an end-of-day report.',
            style: TextStyle(fontSize: 13, color: p.textMuted),
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: _openShift,
            icon: const Icon(Icons.lock_open_rounded),
            label: const Text('Open shift'),
          ),
        ],
      ),
    );
  }

  Widget _entryTile(CashEntry e) {
    final p = context.pal;
    final (IconData icon, String label) = switch (e.type) {
      CashEntryType.shiftOpen => (Icons.lock_open_rounded, 'Shift opened'),
      CashEntryType.shiftClose => (Icons.lock_rounded, 'Shift closed'),
      CashEntryType.cashIn when e.removes.isNotEmpty => (
        Icons.undo_rounded,
        'Expense removed · ${CashBook.expenseCategory(e.category)}',
      ),
      CashEntryType.cashIn => (Icons.add_circle_outline, 'Cash in'),
      CashEntryType.cashOut => (Icons.remove_circle_outline, 'Cash out'),
      CashEntryType.expense => (
        Icons.receipt_outlined,
        e.category.isEmpty ? 'Expense' : 'Expense · ${e.category}',
      ),
    };
    final double effect = e.type == CashEntryType.shiftClose
        ? e.amount
        : e.drawerEffect;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: p.primary),
      title: Text(label),
      subtitle: Text(
        '${_time(e.at)}${e.note.isEmpty ? '' : ' · ${e.note}'}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        _money(effect),
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: effect < 0 ? p.danger : p.textPrimary,
        ),
      ),
    );
  }

  Widget _pastShiftTile(Shift shift) {
    final p = context.pal;
    final ShiftSummary s = _book.summaryFor(shift);
    final double? diff = s.overShort;
    final bool balanced = diff == null || diff.abs() < 0.005;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: () => _showReport(s),
      leading: Icon(Icons.history_rounded, color: p.textMuted),
      title: Text(
        '${_time(shift.openedAt)} – ${ReceiptData.formatTime(shift.closedAt!)}',
      ),
      subtitle: Text(
        'Takings ${_money(s.netTakings)} · counted ${_money(s.countedCash ?? 0)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        balanced ? 'Balanced' : (diff > 0 ? '+${_money(diff)}' : _money(diff)),
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: balanced ? p.success : (diff > 0 ? p.warning : p.danger),
        ),
      ),
    );
  }
}
