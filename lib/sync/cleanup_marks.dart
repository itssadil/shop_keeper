import 'dart:convert';

/// What the shop owner deleted from the append-only records (sales and the
/// cash book), shared with every device through `settings/dataCleanup` so
/// each till removes the same records and none uploads them again.
///
/// Cut-offs only ever move later and id lists only grow, so two devices
/// cleaning up at the same time always end with the union of both.
class CleanupMarks {
  CleanupMarks({
    this.salesBefore,
    this.cashBefore,
    Set<String>? saleIds,
    Set<String>? cashIds,
  }) : saleIds = saleIds ?? <String>{},
       cashIds = cashIds ?? <String>{};

  /// Sales completed before this were deleted.
  DateTime? salesBefore;

  /// Cash book entries made before this were deleted.
  DateTime? cashBefore;

  /// Single sales that were deleted.
  final Set<String> saleIds;

  /// Single cash book entries that were deleted.
  final Set<String> cashIds;

  bool get isEmpty =>
      salesBefore == null &&
      cashBefore == null &&
      saleIds.isEmpty &&
      cashIds.isEmpty;

  /// Whether a sale (by id and completion time) was deleted.
  bool coversSale(String id, DateTime soldAt) =>
      saleIds.contains(id) ||
      (salesBefore != null && soldAt.isBefore(salesBefore!));

  /// Whether a cash book entry (by id and time) was deleted.
  bool coversCash(String id, DateTime at) =>
      cashIds.contains(id) || (cashBefore != null && at.isBefore(cashBefore!));

  static DateTime? _later(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return b.isAfter(a) ? b : a;
  }

  /// Adds [other] into these marks. Returns true when anything changed.
  bool mergeFrom(CleanupMarks other) {
    final String before = encode();
    salesBefore = _later(salesBefore, other.salesBefore);
    cashBefore = _later(cashBefore, other.cashBefore);
    saleIds.addAll(other.saleIds);
    cashIds.addAll(other.cashIds);
    return encode() != before;
  }

  Map<String, dynamic> toJson() => {
    if (salesBefore != null) 'salesBefore': salesBefore!.toIso8601String(),
    if (cashBefore != null) 'cashBefore': cashBefore!.toIso8601String(),
    'saleIds': (saleIds.toList()..sort()),
    'cashIds': (cashIds.toList()..sort()),
  };

  /// A stable text form (used to see whether anything changed).
  String encode() => jsonEncode(toJson());

  static CleanupMarks fromJson(dynamic json) {
    if (json is! Map) return CleanupMarks();
    Set<String> ids(dynamic v) =>
        v is List ? {for (final e in v) e.toString()} : <String>{};
    return CleanupMarks(
      salesBefore: DateTime.tryParse('${json['salesBefore'] ?? ''}'),
      cashBefore: DateTime.tryParse('${json['cashBefore'] ?? ''}'),
      saleIds: ids(json['saleIds']),
      cashIds: ids(json['cashIds']),
    );
  }
}
