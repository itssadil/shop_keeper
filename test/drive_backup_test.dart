import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shopkeeper/backup/backup_service.dart';
import 'package:shopkeeper/backup/drive_backup.dart';
import 'package:shopkeeper/backup/drive_backup_card.dart';
import 'package:shopkeeper/backup/restore_flow.dart';
import 'package:shopkeeper/backup/restore_service.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/data_schema.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/storage/shop_store.dart';
import 'package:shopkeeper/storage/sqlite_shop_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A Google Drive appDataFolder in memory.
class FakeDrive implements DriveClient {
  final Map<String, (DriveFile, String)> files = {};
  int _next = 0;
  bool failUpload = false;
  DateTime clock = DateTime(2026, 12, 1);

  @override
  Future<DriveFile> upload(
    String name,
    String content, {
    Map<String, String> properties = const {},
  }) async {
    if (failUpload) {
      throw const DriveException('Google Drive could not save the backup.');
    }
    clock = clock.add(const Duration(minutes: 1));
    final DriveFile f = DriveFile(
      id: 'f${_next++}',
      name: name,
      modifiedTime: clock,
      size: content.length,
      storeName: properties['storeName'] ?? '',
      namespace: properties['ns'] ?? '',
    );
    files[f.id] = (f, content);
    return f;
  }

  @override
  Future<List<DriveFile>> list() async => [for (final e in files.values) e.$1];

  @override
  Future<String> download(String id) async => files[id]!.$2;

  @override
  Future<void> delete(String id) async => files.remove(id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  final AppData data = AppData.instance;
  final DriveBackupService drive = DriveBackupService.instance;
  late FakeDrive fake;
  late DateTime now;
  String? token;
  bool online = true;
  int counter = 0;
  late String ns;

  Map<String, dynamic> product(String name, String code) => {
    'type': 'product',
    'name': name,
    'barcode': code,
    'price': 10.0,
    'ogPrice': 5.0,
    'stock': 3,
    'discountType': 'amount',
    'discountValue': 0,
  };

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LocalStore.instance.debugReset();
    await LocalStore.instance.init();
    ShopStore.instance = SqliteShopStore(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfiNoIsolate,
    );
    await data.closeAccount();
    StoreProfileState.notifier.value = const StoreProfile(
      name: 'Corner Shop',
      setupComplete: true,
    );
    Currencies.selectByCode('GBP');
    ns = 'shop${++counter}';
    fake = FakeDrive();
    now = DateTime(2026, 12, 2, 22, 0);
    token = 'tok';
    online = true;
    drive.debugReset();
    drive.tokenProvider = ({required bool interactive}) async => token;
    drive.clientFactory = (_) => fake;
    drive.networkOk = ({required bool wifiOnly}) async => online;
    drive.clock = () => now;
  });

  tearDown(() {
    drive.debugReset();
    data.disposeForTest();
  });

  group('schedule', () {
    const DriveBackupSettings on = DriveBackupSettings(
      enabled: true,
      hour: 21,
      minute: 30,
    );

    test('windows: latest at or before now, next after now', () {
      expect(
        DriveSchedule.lastWindow(on, DateTime(2026, 12, 2, 22)),
        DateTime(2026, 12, 2, 21, 30),
      );
      expect(
        DriveSchedule.lastWindow(on, DateTime(2026, 12, 2, 9)),
        DateTime(2026, 12, 1, 21, 30),
      );
      expect(
        DriveSchedule.nextWindow(on, DateTime(2026, 12, 2, 9)),
        DateTime(2026, 12, 2, 21, 30),
      );
      expect(
        DriveSchedule.nextWindow(on, DateTime(2026, 12, 31, 23)),
        DateTime(2027, 1, 1, 21, 30),
      );
      expect(
        DriveSchedule.lastWindow(const DriveBackupSettings(), DateTime(2026)),
        isNull,
      );
    });

    test('due until a backup after the window; catch-up once missed', () {
      final DateTime at = DateTime(2026, 12, 2, 21, 31);
      expect(DriveSchedule.isDue(on, null, at), isTrue);
      expect(DriveSchedule.isCatchUpPending(on, null, at), isFalse);
      expect(
        DriveSchedule.isDue(on, DateTime(2026, 12, 2, 21, 31), at),
        isFalse,
      );
      // Missed yesterday's window (app closed): catch up today.
      final DateTime next = DateTime(2026, 12, 3, 8);
      expect(
        DriveSchedule.isCatchUpPending(on, DateTime(2026, 12, 1, 21, 40), next),
        isTrue,
      );
      // Windows before auto-backup was switched on don't count.
      final DriveBackupSettings fresh = on.copyWith(
        enabledAt: DateTime(2026, 12, 3, 7),
      );
      expect(DriveSchedule.isDue(fresh, null, next), isFalse);
      expect(
        DriveSchedule.isDue(on.copyWith(enabled: false), null, at),
        isFalse,
      );
    });

    test('settings JSON round trip; junk falls back safely', () {
      final DriveBackupSettings s = DriveBackupSettings.fromJson(
        on.copyWith(wifiOnly: false, enabledAt: DateTime(2026)).toJson(),
      );
      expect(s.enabled, isTrue);
      expect(s.timeLabel, '21:30');
      expect(s.wifiOnly, isFalse);
      expect(s.enabledAt, DateTime(2026));
      final DriveBackupSettings junk = DriveBackupSettings.fromJson({
        'hour': 99,
        'minute': -1,
      });
      expect(junk.hour, 21);
      expect(junk.minute, 0);
      expect(junk.wifiOnly, isTrue);
      expect(DriveBackupSettings.fromJson('x').enabled, isFalse);
    });
  });

  group('Drive REST client', () {
    test('upload goes to appDataFolder with the token', () async {
      late http.Request sent;
      final RestDriveClient c = RestDriveClient(
        'abc',
        client: MockClient((r) async {
          sent = r;
          return http.Response(
            jsonEncode({
              'id': 'id1',
              'name': 'shopkeeper-backup-x.json',
              'modifiedTime': '2026-12-02T10:00:00Z',
              'size': '42',
              'appProperties': {'ns': 'shop1', 'storeName': 'Corner'},
            }),
            200,
          );
        }),
      );
      final DriveFile f = await c.upload(
        'shopkeeper-backup-x.json',
        '{"a":1}',
        properties: {'ns': 'shop1'},
      );
      expect(sent.method, 'POST');
      expect(sent.url.path, '/upload/drive/v3/files');
      expect(sent.url.queryParameters['uploadType'], 'multipart');
      expect(sent.headers['Authorization'], 'Bearer abc');
      expect(sent.body, contains('"parents":["appDataFolder"]'));
      expect(sent.body, contains('{"a":1}'));
      expect(f.id, 'id1');
      expect(f.size, 42);
      expect(f.namespace, 'shop1');
      expect(f.storeName, 'Corner');
    });

    test('list, download, delete; a refused token is reported', () async {
      final List<String> calls = [];
      final RestDriveClient c = RestDriveClient(
        'abc',
        client: MockClient((r) async {
          calls.add('${r.method} ${r.url.path}');
          if (r.method == 'GET' && r.url.queryParameters['alt'] == 'media') {
            return http.Response('{"kind":"x"}', 200);
          }
          if (r.method == 'GET') {
            expect(r.url.queryParameters['spaces'], 'appDataFolder');
            return http.Response(
              jsonEncode({
                'files': [
                  {'id': 'a', 'name': 'shopkeeper-backup-1.json'},
                ],
              }),
              200,
            );
          }
          return http.Response('', 204);
        }),
      );
      expect((await c.list()).single.id, 'a');
      expect(await c.download('a'), '{"kind":"x"}');
      await c.delete('a');
      expect(calls, [
        'GET /drive/v3/files',
        'GET /drive/v3/files/a',
        'DELETE /drive/v3/files/a',
      ]);

      final RestDriveClient expired = RestDriveClient(
        'old',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'error': {'message': 'Invalid Credentials'},
            }),
            401,
          ),
        ),
      );
      await expectLater(
        expired.list(),
        throwsA(
          isA<DriveException>()
              .having((e) => e.authExpired, 'authExpired', isTrue)
              .having((e) => e.message, 'message', contains('Invalid')),
        ),
      );
    });
  });

  group('service', () {
    test('back up now: uploads a full backup and records the time', () async {
      await data.useAccount(ns);
      StoreProfileState.notifier.value = const StoreProfile(
        name: 'Corner Shop',
        setupComplete: true,
      );
      Products.products.add(product('Tea', 'T1'));
      expect(await drive.backupNow(), DriveOutcome.done);
      final (DriveFile f, String content) = fake.files.values.single;
      expect(f.name, 'shopkeeper-backup-20261202-2200.json');
      expect(f.namespace, ns);
      expect(f.storeName, 'Corner Shop');
      final Map<String, dynamic> back = BackupService.readJson(content);
      expect((back['data'] as Map)['products'], hasLength(1));
      expect(drive.status.value.lastSuccessfulDriveBackupAt, now);
      expect(drive.status.value.lastError, isNull);

      // Saved on the device: a fresh load reads it back.
      drive.debugReset();
      drive.clock = () => now;
      drive.ensureLoaded();
      expect(drive.status.value.lastSuccessfulDriveBackupAt, now);
    });

    test('keeps the newest backups of this store only', () async {
      await data.useAccount(ns);
      await fake.upload('other.json', '{}', properties: {'ns': 'other'});
      for (int i = 0; i < DriveBackupService.keep + 3; i++) {
        now = now.add(const Duration(minutes: 1));
        expect(await drive.backupNow(), DriveOutcome.done);
      }
      final List<DriveFile> left = await fake.list();
      expect(
        left.where((f) => f.namespace == ns),
        hasLength(DriveBackupService.keep),
      );
      expect(left.where((f) => f.namespace == 'other'), hasLength(1));
    });

    test('no access, or Drive failing: the error is kept, the last good time '
        'stays', () async {
      await data.useAccount(ns);
      await drive.backupNow();
      final DateTime good = now;
      now = now.add(const Duration(days: 1));

      token = null;
      expect(
        await drive.backupNow(interactive: false),
        DriveOutcome.needsAccess,
      );
      expect(drive.status.value.lastError, contains('access'));
      expect(drive.status.value.lastSuccessfulDriveBackupAt, good);

      token = 'tok';
      fake.failUpload = true;
      expect(await drive.backupNow(), DriveOutcome.failed);
      expect(drive.status.value.lastError, contains('could not save'));
      expect(drive.status.value.lastSuccessfulDriveBackupAt, good);
      expect(drive.status.value.lastAttemptAt, now);
    });

    test('scheduled run: only when due and online; catches up later', () async {
      await data.useAccount(ns);
      await drive.updateSettings(
        const DriveBackupSettings(enabled: true, hour: 21, minute: 0),
      );
      expect(drive.settings.value.enabledAt, now, reason: 'stamped when on');
      // Switched on at 22:00, after tonight's window: nothing due yet.
      expect(await drive.runIfDue(), DriveOutcome.notDue);

      // Next evening the device is offline at 21:00 …
      now = DateTime(2026, 12, 3, 21, 1);
      online = false;
      expect(await drive.runIfDue(), DriveOutcome.offline);
      now = DateTime(2026, 12, 4, 7);
      expect(drive.isCatchUpPending, isTrue);
      // … and catches up the next time the app is open and online.
      online = true;
      expect(await drive.runIfDue(), DriveOutcome.done);
      expect(drive.isCatchUpPending, isFalse);
      expect(fake.files, hasLength(1));
      expect(await drive.runIfDue(), DriveOutcome.notDue);
    });

    test('the demo never backs up or saves times', () async {
      await data.useAccount(AppData.demoNamespace);
      await drive.updateSettings(const DriveBackupSettings(enabled: true));
      expect(await drive.backupNow(), DriveOutcome.demo);
      expect(await drive.runIfDue(), DriveOutcome.demo);
      expect(fake.files, isEmpty);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys().where((k) => k.contains('driveBackup')), isEmpty);
    });
  });

  group('restore', () {
    String backupOf(List<Map<String, dynamic>> products) =>
        BackupService.encodeJson({
          'kind': BackupService.kind,
          DataSchema.key: DataSchema.current,
          'exportedAt': DateTime(2026, 11, 30, 18).toIso8601String(),
          'store': {'name': 'Old Shop'},
          'data': {
            'products': products,
            'members': [
              {'name': 'Ann', 'barcode': 'm1'},
            ],
            'history': [
              {
                'receiptNumber': 'R1',
                'completedAt': DateTime(2026, 11, 30).toIso8601String(),
                'grandTotal': 5.0,
              },
            ],
            'cashEntries': const [],
          },
        });

    test('preview: metadata and counts; bad files are refused', () {
      final BackupPreview p = BackupPreview.parse(
        backupOf([product('Tea', 'T1'), product('Jam', 'J1')]),
      );
      expect(p.storeName, 'Old Shop');
      expect(p.exportedAt, DateTime(2026, 11, 30, 18));
      expect(p.schemaVersion, DataSchema.current);
      expect(p.counts['products'], 2);
      expect(p.counts['members'], 1);
      expect(p.counts['sales'], 1);

      expect(() => BackupPreview.parse('not json'), throwsFormatException);
      expect(() => BackupPreview.parse('{"a":1}'), throwsFormatException);
      expect(
        () => BackupPreview.parse(
          jsonEncode({'kind': BackupService.kind, 'data': 'x'}),
        ),
        throwsFormatException,
      );
      expect(
        () => BackupPreview.parse(
          jsonEncode({
            'kind': BackupService.kind,
            'data': {'products': 'oops'},
          }),
        ),
        throwsFormatException,
      );
      expect(
        () => BackupPreview.parse(
          jsonEncode({
            'kind': BackupService.kind,
            DataSchema.key: DataSchema.current + 1,
            'data': {'products': []},
          }),
        ),
        throwsA(isA<SchemaTooNewException>()),
      );
    });

    test('restore replaces the data and saves it; the demo refuses', () async {
      await data.useAccount(ns);
      Products.products.add(product('Current', 'C1'));
      CashBook.instance.load(const []);
      await data.saveNow();

      await RestoreService.restore(
        BackupPreview.parse(backupOf([product('Tea', 'T1')])),
      );
      expect(Products.products.single['name'], 'Tea');
      expect(Members.members.single['name'], 'Ann');

      // It was saved: reloading the store shows the restored data.
      await data.closeAccount();
      Products.products.clear();
      await data.useAccount(ns);
      expect(Products.products.single['name'], 'Tea');

      await data.useAccount(AppData.demoNamespace);
      expect(
        () => RestoreService.restore(
          BackupPreview.parse(backupOf([product('X', 'X1')])),
        ),
        throwsStateError,
      );
    });

    Future<void> pumpHost(WidgetTester tester, Widget child) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      );
      await tester.pump();
    }

    testWidgets('preview dialog: cancel keeps everything; restore needs the '
        'tick', (tester) async {
      await tester.runAsync(() => data.useAccount(ns));
      Products.products.add(product('Current', 'C1'));
      final String file = backupOf([product('Tea', 'T1')]);
      late BuildContext ctx;
      await pumpHost(
        tester,
        Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox(height: 10);
          },
        ),
      );

      // Cancel: nothing changes.
      final Future<bool> first = RestoreFlow.previewAndRestore(ctx, file);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('restore-preview')), findsOneWidget);
      expect(find.text('Store: Old Shop'), findsOneWidget);
      expect(find.byKey(const Key('restore-count-products')), findsOneWidget);
      expect(find.text('1 products'), findsOneWidget);
      await tester.tap(find.byKey(const Key('restore-cancel')));
      await tester.pumpAndSettle();
      expect(await first, isFalse);
      expect(Products.products.single['name'], 'Current');

      // Restore is disabled until the overwrite is ticked.
      final Future<bool> second = RestoreFlow.previewAndRestore(ctx, file);
      await tester.pumpAndSettle();
      FilledButton confirm() =>
          tester.widget(find.byKey(const Key('restore-confirm')));
      expect(confirm().onPressed, isNull);
      await tester.tap(find.byKey(const Key('restore-understand')));
      await tester.pump();
      expect(confirm().onPressed, isNotNull);
      await tester.tap(find.byKey(const Key('restore-confirm')));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      expect(await second, isTrue);
      expect(Products.products.single['name'], 'Tea');
    });

    testWidgets('an invalid file says why and changes nothing', (tester) async {
      Products.products
        ..clear()
        ..add(product('Current', 'C1'));
      late BuildContext ctx;
      await pumpHost(
        tester,
        Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox(height: 10);
          },
        ),
      );
      final Future<bool> r = RestoreFlow.previewAndRestore(ctx, '{"kind":1}');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('restore-invalid')), findsOneWidget);
      expect(find.textContaining('Nothing was changed'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(await r, isFalse);
      expect(Products.products.single['name'], 'Current');
    });

    testWidgets('restore from Drive lists the backups first', (tester) async {
      await tester.runAsync(() => data.useAccount(ns));
      await fake.upload(
        'shopkeeper-backup-1.json',
        backupOf([product('Tea', 'T1')]),
        properties: {'storeName': 'Old Shop'},
      );
      late BuildContext ctx;
      await pumpHost(
        tester,
        Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox(height: 10);
          },
        ),
      );
      final Future<bool> r = RestoreFlow.fromDrive(ctx);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('drive-files')), findsOneWidget);
      await tester.tap(find.byKey(const Key('drive-file-f0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('restore-preview')), findsOneWidget);
      await tester.tap(find.byKey(const Key('restore-cancel')));
      await tester.pumpAndSettle();
      expect(await r, isFalse);
    });
  });

  group('Profile card', () {
    Future<void> pumpCard(WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(
            body: SingleChildScrollView(child: DriveBackupCard()),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('settings, back up now, status and catch-up', (tester) async {
      await tester.runAsync(() => data.useAccount(ns));
      await pumpCard(tester);
      expect(find.text('Not backed up to Drive yet.'), findsOneWidget);
      expect(find.byKey(const Key('drive-time')), findsNothing);

      await tester.tap(find.byKey(const Key('drive-auto')));
      await tester.pump();
      expect(drive.settings.value.enabled, isTrue);
      expect(find.byKey(const Key('drive-time')), findsOneWidget);
      expect(find.text('21:00'), findsOneWidget);
      expect(find.textContaining('Next scheduled'), findsOneWidget);
      await tester.tap(find.byKey(const Key('drive-wifi')));
      await tester.pump();
      expect(drive.settings.value.wifiOnly, isFalse);

      await tester.tap(find.byKey(const Key('drive-backup-now')));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      expect(find.textContaining('Last Drive backup'), findsOneWidget);
      expect(find.text('Backed up to Google Drive.'), findsOneWidget);

      // A window missed while the app was closed shows the catch-up note.
      now = DateTime(2026, 12, 4, 9);
      drive.status.value = DriveBackupStatus(
        lastSuccessfulDriveBackupAt: DateTime(2026, 12, 2, 22),
      );
      await tester.pump();
      expect(find.byKey(const Key('drive-catchup')), findsOneWidget);
    });

    testWidgets('demo: no switches, a note instead', (tester) async {
      await tester.runAsync(() => data.useAccount(AppData.demoNamespace));
      await pumpCard(tester);
      expect(find.byKey(const Key('drive-demo')), findsOneWidget);
      expect(find.byKey(const Key('drive-auto')), findsNothing);
      expect(find.byKey(const Key('drive-backup-now')), findsNothing);
    });
  });
}
