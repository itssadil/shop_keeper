import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/cashbook/cashbook_math.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/utils/lists.dart';

/// The shop's cash book: shifts, cash in/out and expenses.
///
/// Entries are append-only. They're saved with the rest of the shop data
/// (see AppData) and synced one document per entry.
class CashBook {
  CashBook._();
  static final CashBook instance = CashBook._();

  /// Buying goods to sell. Their cost already comes off the gross profit
  /// when they sell, so it is not deducted from it again.
  static const String stockPurchase = 'Stock purchase';

  /// Expense categories offered in the expense form.
  static const List<String> expenseCategories = [
    'Rent',
    'Bill',
    'Staff salary',
    stockPurchase,
    'Supplies',
    'Transport',
    'Food & drink',
    'Repairs',
    'Other',
  ];

  /// Names earlier versions used for the same categories.
  static const Map<String, String> _renamedCategories = {
    'Utilities': 'Bill',
    'Wages': 'Staff salary',
  };

  /// [raw] as it is shown and added up now; "Other" when empty.
  static String expenseCategory(String raw) {
    final String c = raw.trim();
    return c.isEmpty ? 'Other' : _renamedCategories[c] ?? c;
  }

  final ValueNotifier<List<CashEntry>> entries = ValueNotifier(const []);

  String get _deviceId => LocalStore.instance.deviceId;

  /// Shifts on this till, newest first.
  List<Shift> get shiftsOnThisTill =>
      shiftsFrom(entries.value, deviceId: _deviceId);

  /// The open shift on this till, if any.
  Shift? get currentShift {
    final List<Shift> shifts = shiftsOnThisTill;
    return shifts.isNotEmpty && shifts.first.isOpen ? shifts.first : null;
  }

  ShiftSummary summaryFor(Shift shift, {DateTime? now}) => summarizeShift(
    shift: shift,
    entries: entries.value,
    sales: History.historyNotifier.value,
    now: now,
  );

  static String _newId(DateTime at) {
    final Random rng = Random.secure();
    final String suffix = List.generate(
      6,
      (_) => 'abcdefghijklmnopqrstuvwxyz0123456789'[rng.nextInt(36)],
    ).join();
    return 'c${at.millisecondsSinceEpoch}$suffix';
  }

  CashEntry _add({
    required CashEntryType type,
    required double amount,
    required String shiftId,
    String note = '',
    String category = '',
    String removes = '',
    CashEntry? onTillOf,
    String? id,
    DateTime? at,
  }) {
    final DateTime when = at ?? DateTime.now();
    final CashEntry entry = CashEntry(
      id: id ?? _newId(when),
      type: type,
      at: when,
      deviceId: onTillOf?.deviceId ?? _deviceId,
      deviceName: onTillOf?.deviceName ?? LocalStore.instance.deviceName,
      shiftId: shiftId,
      amount: amount.abs(),
      note: note.trim(),
      category: category,
      removes: removes,
    );
    entries.value = [...entries.value, entry];
    return entry;
  }

  /// Opens a shift on this till with [openingFloat] in the drawer.
  /// Throws [StateError] when a shift is already open.
  Shift openShift(double openingFloat, {String note = ''}) {
    if (currentShift != null) {
      throw StateError('A shift is already open on this till.');
    }
    final DateTime now = DateTime.now();
    final String id = _newId(now);
    final CashEntry open = _add(
      type: CashEntryType.shiftOpen,
      amount: openingFloat,
      shiftId: id,
      id: id,
      at: now,
      note: note,
    );
    return Shift(open: open);
  }

  /// Records cash in/out or an expense in the open shift.
  CashEntry record(
    CashEntryType type,
    double amount, {
    String note = '',
    String category = '',
  }) {
    assert(
      type == CashEntryType.cashIn ||
          type == CashEntryType.cashOut ||
          type == CashEntryType.expense,
    );
    final Shift? shift = currentShift;
    if (shift == null) throw StateError('Open a shift first.');
    if (amount <= 0) throw ArgumentError('Amount must be more than zero.');
    return _add(
      type: type,
      amount: amount,
      shiftId: shift.id,
      note: note,
      category: category,
    );
  }

  /// Records an expense. [fromDrawer]: paid with cash from this till's
  /// drawer, so it belongs to the open shift and lowers the cash expected
  /// in it; otherwise (bank, owner's pocket) no shift is needed and no
  /// drawer changes. Stock and sales are never touched.
  CashEntry recordExpense({
    required double amount,
    required String category,
    String note = '',
    DateTime? at,
    bool fromDrawer = false,
  }) {
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError('Amount must be more than zero.');
    }
    final DateTime when = at ?? DateTime.now();
    final Shift? shift = fromDrawer ? currentShift : null;
    if (fromDrawer && (shift == null || when.isBefore(shift.openedAt))) {
      throw StateError('No shift was open at that time.');
    }
    return _add(
      type: CashEntryType.expense,
      amount: amount,
      shiftId: shift?.id ?? '',
      category: category,
      note: note,
      at: when,
    );
  }

  /// Takes the expense [id] back. The book is append-only, so this adds an
  /// opposite entry: the money returns to the drawer when its shift is
  /// still open; a closed shift was already counted and stays as it was.
  /// Returns false when there is no such expense (or it was removed).
  bool removeExpense(String id) {
    final List<CashEntry> all = entries.value;
    final CashEntry? e = all
        .where((e) => e.id == id && e.type == CashEntryType.expense)
        .firstOrNull;
    if (e == null || all.any((x) => x.removes == id)) return false;
    final bool open =
        e.inDrawer && shiftsFrom(all).any((s) => s.id == e.shiftId && s.isOpen);
    _add(
      type: CashEntryType.cashIn,
      amount: e.amount,
      shiftId: open ? e.shiftId : '',
      category: e.category,
      note: e.note,
      removes: id,
      onTillOf: e, // the till whose drawer paid it
    );
    return true;
  }

  /// Closes the open shift with the cash counted in the drawer and returns
  /// the final report.
  ShiftSummary closeShift(double countedCash, {String note = ''}) {
    final Shift? shift = currentShift;
    if (shift == null) throw StateError('No shift is open.');
    final CashEntry close = _add(
      type: CashEntryType.shiftClose,
      amount: countedCash,
      shiftId: shift.id,
      note: note,
    );
    return summaryFor(Shift(open: shift.open, close: close));
  }

  // ---------------------------------------------------------------------------
  // Persistence (called by AppData)
  // ---------------------------------------------------------------------------

  List<Map<String, dynamic>> toJsonList() => [
    for (final e in entries.value) e.toJson(),
  ];

  void load(dynamic list) {
    if (list is! List) {
      entries.value = const [];
      return;
    }
    final Map<String, CashEntry> byId = {};
    for (final dynamic raw in list) {
      if (raw is Map) {
        final CashEntry? e = CashEntry.fromJson(raw);
        if (e != null) byId[e.id] = e;
      }
    }
    entries.value = byId.values.toList()..sort((a, b) => a.at.compareTo(b.at));
  }

  /// Removes the entries [test] matches (the owner's data cleanup). Returns
  /// how many were removed.
  int removeWhere(bool Function(CashEntry e) test) {
    final List<CashEntry> kept = [
      for (final e in entries.value)
        if (!test(e)) e,
    ];
    final int removed = entries.value.length - kept.length;
    if (removed > 0) entries.value = kept;
    return removed;
  }

  /// Adds entries from another device (sync). Existing ids are kept as they
  /// are: entries never change once written.
  void mergeRemote(Iterable<CashEntry> remote) {
    final Map<String, CashEntry> byId = {
      for (final e in entries.value) e.id: e,
    };
    bool changed = false;
    for (final e in remote) {
      if (!byId.containsKey(e.id)) {
        byId[e.id] = e;
        changed = true;
      }
    }
    if (changed) {
      entries.value = byId.values.toList()
        ..sort((a, b) => a.at.compareTo(b.at));
    }
  }
}
