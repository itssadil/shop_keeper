import 'dart:convert';

/// JSON encoding for the app's loosely typed maps (products, sales, ...).
///
/// Plain `jsonEncode` fails on [DateTime] values (sales store `completedAt`
/// as a DateTime) and `jsonDecode` returns `Map<String, dynamic>` only at the
/// top level of some platforms' results. This codec tags DateTimes so they
/// come back as DateTimes, and rebuilds every map as `Map<String, dynamic>`
/// so existing code that checks `is Map<String, dynamic>` keeps working.
class AppJson {
  AppJson._();

  static const String _typeKey = r'$type';
  static const String _valueKey = r'$value';

  static String encode(Object? value) => jsonEncode(toJsonSafe(value));

  static dynamic decode(String source) => fromJsonSafe(jsonDecode(source));

  static Object? toJsonSafe(Object? value) {
    if (value == null || value is String || value is bool) return value;
    if (value is num) {
      if (value is double && (value.isNaN || value.isInfinite)) return 0.0;
      return value;
    }
    if (value is DateTime) {
      return {_typeKey: 'DateTime', _valueKey: value.toIso8601String()};
    }
    if (value is Map) {
      return {
        for (final entry in value.entries)
          entry.key.toString(): toJsonSafe(entry.value),
      };
    }
    if (value is Iterable) {
      return [for (final item in value) toJsonSafe(item)];
    }
    // Anything else (enums, custom objects) is stored as text.
    return value.toString();
  }

  static dynamic fromJsonSafe(dynamic value) {
    if (value is Map) {
      if (value.length == 2 &&
          value[_typeKey] == 'DateTime' &&
          value[_valueKey] is String) {
        return DateTime.tryParse(value[_valueKey] as String);
      }
      return <String, dynamic>{
        for (final entry in value.entries)
          entry.key.toString(): fromJsonSafe(entry.value),
      };
    }
    if (value is List) {
      return <dynamic>[for (final item in value) fromJsonSafe(item)];
    }
    return value;
  }
}
