import 'package:flutter/material.dart';

enum SalesFilterOption { all, today, thisYear, custom }

/// The active date filter for sales history and sales totals.
///
/// [TotalSalesFilterCard] reports one of these whenever the user changes the
/// filter, and the history list uses [matches] to decide which receipts to
/// show, so the totals card and the list always agree.
@immutable
class SalesFilter {
  const SalesFilter({this.option = SalesFilterOption.all, this.customRange});

  static const SalesFilter all = SalesFilter();

  final SalesFilterOption option;

  /// Only used when [option] is [SalesFilterOption.custom].
  final DateTimeRange? customRange;

  bool get isAll =>
      option == SalesFilterOption.all ||
      (option == SalesFilterOption.custom && customRange == null);

  /// True when [sale] falls inside this filter.
  bool matches(Map sale, {DateTime? now}) {
    if (isAll) return true;
    return matchesDate(saleDate(sale), now: now);
  }

  bool matchesDate(DateTime? date, {DateTime? now}) {
    if (isAll) return true;
    if (date == null) return false;

    final DateTime ref = now ?? DateTime.now();
    final DateTime saleDay = DateTime(date.year, date.month, date.day);

    switch (option) {
      case SalesFilterOption.all:
        return true;
      case SalesFilterOption.today:
        return saleDay == DateTime(ref.year, ref.month, ref.day);
      case SalesFilterOption.thisYear:
        return date.year == ref.year;
      case SalesFilterOption.custom:
        final DateTimeRange range = customRange!;
        final DateTime startDay = DateTime(
          range.start.year,
          range.start.month,
          range.start.day,
        );
        final DateTime endDay = DateTime(
          range.end.year,
          range.end.month,
          range.end.day,
        );
        return !saleDay.isBefore(startDay) && !saleDay.isAfter(endDay);
    }
  }

  /// When the sale was originally completed. Replacements and refunds keep the
  /// original sale date, so a refunded sale stays in the period it was sold.
  static DateTime? saleDate(Map sale) {
    const List<String> candidateKeys = [
      'completedAt',
      'originalDate',
      'date',
      'createdAt',
      'timestamp',
      'dateTime',
      'saleDate',
    ];
    for (final String key in candidateKeys) {
      final DateTime? parsed = parseDate(sale[key]);
      if (parsed != null) return parsed;
    }
    // Sales created at checkout use the epoch milliseconds as their id.
    return parseDate(sale['id']);
  }

  static DateTime? parseDate(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw.toLocal();

    if (raw is num) {
      final int n = raw.toInt();
      if (n <= 0) return null;
      // 10-digit Unix seconds vs 13-digit milliseconds.
      final int ms = n < 10000000000 ? n * 1000 : n;
      return DateTime.fromMillisecondsSinceEpoch(ms);
    }

    final String text = raw.toString().trim();
    if (text.isEmpty) return null;

    final int? numeric = int.tryParse(text);
    if (numeric != null) return parseDate(numeric);

    final DateTime? iso = DateTime.tryParse(text);
    if (iso != null) return iso.toLocal();

    // dd/MM/yyyy or dd-MM-yyyy with optional HH:mm[:ss].
    final RegExp slashDash = RegExp(
      r'^(\d{1,2})[/-](\d{1,2})[/-](\d{2,4})(?:[,\s]+(\d{1,2}):(\d{2})(?::(\d{2}))?)?$',
    );
    final Match? match = slashDash.firstMatch(text);
    if (match != null) {
      final int day = int.parse(match.group(1)!);
      final int month = int.parse(match.group(2)!);
      int year = int.parse(match.group(3)!);
      if (year < 100) year += 2000;
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
        return DateTime(
          year,
          month,
          day,
          int.tryParse(match.group(4) ?? '0') ?? 0,
          int.tryParse(match.group(5) ?? '0') ?? 0,
          int.tryParse(match.group(6) ?? '0') ?? 0,
        );
      }
    }
    return null;
  }

  SalesFilter copyWith({
    SalesFilterOption? option,
    DateTimeRange? customRange,
  }) {
    return SalesFilter(
      option: option ?? this.option,
      customRange: customRange ?? this.customRange,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SalesFilter &&
      other.option == option &&
      other.customRange == customRange;

  @override
  int get hashCode => Object.hash(option, customRange);
}
