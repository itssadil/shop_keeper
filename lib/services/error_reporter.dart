import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shopkeeper/services/local_store.dart';

/// Something that receives errors (e.g. Firebase Crashlytics).
abstract class CrashSink {
  Future<void> record(Object error, StackTrace? stack, {required bool fatal});
  Future<void> log(String message);
}

/// One saved error, shown under Profile → Error log.
@immutable
class ErrorLogEntry {
  const ErrorLogEntry(this.at, this.message, this.fatal);

  final DateTime at;
  final String message;
  final bool fatal;

  Map<String, dynamic> toJson() => {
    'at': at.toIso8601String(),
    'message': message,
    'fatal': fatal,
  };

  static ErrorLogEntry? fromJson(dynamic json) {
    if (json is! Map) return null;
    final DateTime? at = DateTime.tryParse(json['at']?.toString() ?? '');
    if (at == null) return null;
    return ErrorLogEntry(
      at,
      json['message']?.toString() ?? '',
      json['fatal'] == true,
    );
  }
}

/// Catches uncaught errors everywhere in the app.
///
/// Every error is kept in a small on-device log (last 50, all platforms) and
/// forwarded to [sink] when one is set (Crashlytics on Android).
class ErrorReporter {
  ErrorReporter._();
  static final ErrorReporter instance = ErrorReporter._();

  static const String _logKey = 'diagnostics.errorLog.v1';
  static const int _maxEntries = 50;

  CrashSink? sink;
  bool _installed = false;

  /// Hooks Flutter and platform error handlers. Call once, early.
  void install() {
    if (_installed) return;
    _installed = true;

    final FlutterExceptionHandler? previous = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      previous?.call(details);
      report(details.exception, details.stack, fatal: !details.silent);
    };
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      report(error, stack, fatal: true);
      return true; // handled: don't crash the app
    };
  }

  /// Records an error. Never throws.
  Future<void> report(
    Object error,
    StackTrace? stack, {
    bool fatal = false,
    String? context,
  }) async {
    final String message =
        '${context == null ? '' : '$context: '}$error'.trim();
    debugPrint('ErrorReporter${fatal ? ' (fatal)' : ''}: $message');
    try {
      await _append(ErrorLogEntry(DateTime.now(), message, fatal));
    } catch (_) {}
    try {
      await sink?.record(error, stack, fatal: fatal);
    } catch (_) {}
  }

  /// A breadcrumb for crash reports (no personal data).
  void breadcrumb(String message) {
    unawaited(sink?.log(message).catchError((_) {}));
  }

  List<ErrorLogEntry> get entries {
    if (!LocalStore.instance.isReady) return const [];
    final dynamic list = LocalStore.instance.readJson(_logKey);
    if (list is! List) return const [];
    return [
      for (final dynamic e in list) ?ErrorLogEntry.fromJson(e),
    ].reversed.toList();
  }

  Future<void> clear() => LocalStore.instance.writeJson(_logKey, const []);

  Future<void> _append(ErrorLogEntry entry) async {
    if (!LocalStore.instance.isReady) return;
    final dynamic list = LocalStore.instance.readJson(_logKey);
    final List<Map<String, dynamic>> items = [
      if (list is List)
        for (final dynamic e in list)
          if (e is Map) Map<String, dynamic>.from(e),
      entry.toJson(),
    ];
    final int start = items.length > _maxEntries
        ? items.length - _maxEntries
        : 0;
    await LocalStore.instance.writeJson(_logKey, items.sublist(start));
  }
}
