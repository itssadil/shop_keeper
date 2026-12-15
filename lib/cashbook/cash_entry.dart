import 'package:flutter/foundation.dart';

/// Kinds of cash book entries. Entries are never edited or deleted (a
/// mistake is fixed with a new, opposite entry), so the book can be synced
/// between devices without conflicts.
enum CashEntryType {
  /// Start of a shift, with the opening float counted into the drawer.
  shiftOpen,

  /// End of a shift, with the cash counted in the drawer.
  shiftClose,

  /// Money put into the drawer that isn't a sale (e.g. change from the bank).
  cashIn,

  /// Money taken out that isn't an expense (e.g. banking the takings).
  cashOut,

  /// A business expense (paid from the drawer when it belongs to a shift).
  expense,
}

@immutable
class CashEntry {
  const CashEntry({
    required this.id,
    required this.type,
    required this.at,
    required this.deviceId,
    required this.shiftId,
    this.amount = 0.0,
    this.note = '',
    this.category = '',
    this.deviceName = '',
    this.createdBy = '',
    this.removes = '',
  });

  final String id;
  final CashEntryType type;
  final DateTime at;

  /// The till this entry belongs to.
  final String deviceId;
  final String deviceName;

  /// The shift this entry belongs to (the id of its [CashEntryType.shiftOpen]).
  /// Empty: an expense not paid from a till's cash drawer.
  final String shiftId;

  /// Always positive. For shiftOpen: opening float; shiftClose: counted cash.
  final double amount;
  final String note;

  /// Expense category ("Supplies", "Rent", ...).
  final String category;
  final String createdBy;

  /// The id of the expense this entry takes back (a removed expense). Saved
  /// as a cash in, so app versions without this field still count the
  /// drawer correctly.
  final String removes;

  /// Whether the money moved through a till's cash drawer.
  bool get inDrawer => shiftId.isNotEmpty;

  /// Effect on the cash in the drawer (opening float counts as cash in).
  double get drawerEffect => !inDrawer
      ? 0.0
      : switch (type) {
          CashEntryType.shiftOpen => amount,
          CashEntryType.cashIn => amount,
          CashEntryType.cashOut => -amount,
          CashEntryType.expense => -amount,
          CashEntryType.shiftClose => 0.0,
        };

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.name,
    'at': at.toIso8601String(),
    'deviceId': deviceId,
    'deviceName': deviceName,
    'shiftId': shiftId,
    'amount': amount,
    'note': note,
    'category': category,
    'createdBy': createdBy,
    if (removes.isNotEmpty) 'removes': removes,
  };

  static CashEntry? fromJson(Map json) {
    final CashEntryType? type = CashEntryType.values
        .where((t) => t.name == json['type'])
        .firstOrNull;
    final dynamic rawAt = json['at'];
    final DateTime? at = rawAt is DateTime
        ? rawAt
        : DateTime.tryParse(rawAt?.toString() ?? '');
    final String id = json['id']?.toString() ?? '';
    if (type == null || at == null || id.isEmpty) return null;
    final dynamic amount = json['amount'];
    return CashEntry(
      id: id,
      type: type,
      at: at,
      deviceId: json['deviceId']?.toString() ?? '',
      deviceName: json['deviceName']?.toString() ?? '',
      shiftId: json['shiftId']?.toString() ?? id,
      amount: amount is num ? amount.toDouble().abs() : 0.0,
      note: json['note']?.toString() ?? '',
      category: json['category']?.toString() ?? '',
      createdBy: json['createdBy']?.toString() ?? '',
      removes: json['removes']?.toString() ?? '',
    );
  }
}
