import 'package:flutter/material.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/utils/time_format.dart';

/// Asks for a day, then a time (in the store's 12hr / 24hr format), never
/// before [earliest] or after [now]. Cancelling the time keeps the one in
/// [initial]; cancelling the day returns null. [of] completes the titles:
/// "Date of the sale".
Future<DateTime?> pickPastDateTime(
  BuildContext context, {
  required DateTime initial,
  required DateTime now,
  required DateTime earliest,
  required String of,
}) async {
  DateTime clamp(DateTime t) => t.isAfter(now)
      ? now
      : t.isBefore(earliest)
      ? earliest
      : t;
  final DateTime? day = await showDatePicker(
    context: context,
    initialDate: clamp(initial),
    firstDate: earliest,
    lastDate: now,
    helpText: 'Date of the $of',
  );
  if (day == null || !context.mounted) return null;
  final TimeOfDay? time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(initial),
    helpText: 'Time of the $of',
    // The clock face follows the store's 12hr / 24hr setting.
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        alwaysUse24HourFormat:
            StoreProfileState.current.timeFormat == TimeFormat.h24,
      ),
      child: child!,
    ),
  );
  final TimeOfDay t = time ?? TimeOfDay.fromDateTime(initial);
  return clamp(DateTime(day.year, day.month, day.day, t.hour, t.minute));
}
