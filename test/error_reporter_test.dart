import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/services/error_reporter.dart';
import 'package:shopkeeper/services/local_store.dart';

class RecordingSink implements CrashSink {
  final List<Object> errors = [];
  final List<String> logs = [];

  @override
  Future<void> record(
    Object error,
    StackTrace? stack, {
    required bool fatal,
  }) async => errors.add(error);

  @override
  Future<void> log(String message) async => logs.add(message);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.instance.init();
    await ErrorReporter.instance.clear();
  });

  test('errors are kept on the device and forwarded to the sink', () async {
    final RecordingSink sink = RecordingSink();
    ErrorReporter.instance.sink = sink;

    await ErrorReporter.instance.report(StateError('boom'), null, fatal: true);
    await ErrorReporter.instance.report('minor', null, context: 'Printing');

    final entries = ErrorReporter.instance.entries;
    expect(entries.first.message, 'Printing: minor'); // newest first
    expect(entries.last.fatal, isTrue);
    expect(sink.errors, hasLength(2));
    ErrorReporter.instance.sink = null;
  });

  test('only the last 50 errors are kept', () async {
    for (int i = 0; i < 60; i++) {
      await ErrorReporter.instance.report('e$i', null);
    }
    final entries = ErrorReporter.instance.entries;
    expect(entries, hasLength(50));
    expect(entries.first.message, 'e59');
  });
}
