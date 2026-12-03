import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shopkeeper/backup/backup_service.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';

/// One backup file in the app's hidden Google Drive folder.
class DriveFile {
  const DriveFile({
    required this.id,
    required this.name,
    this.modifiedTime,
    this.size,
    this.storeName = '',
    this.namespace = '',
  });

  final String id;
  final String name;
  final DateTime? modifiedTime;
  final int? size;

  /// The store that made it (from the file's app properties).
  final String storeName;
  final String namespace;

  static DriveFile fromJson(Map json) {
    final dynamic props = json['appProperties'];
    return DriveFile(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? ''}',
      modifiedTime: DateTime.tryParse('${json['modifiedTime'] ?? ''}'),
      size: int.tryParse('${json['size'] ?? ''}'),
      storeName: props is Map ? '${props['storeName'] ?? ''}' : '',
      namespace: props is Map ? '${props['ns'] ?? ''}' : '',
    );
  }
}

/// Drive said no (expired / revoked access, quota, network).
class DriveException implements Exception {
  const DriveException(this.message, {this.status, this.authExpired = false});
  final String message;
  final int? status;

  /// The access token was refused: ask for access again.
  final bool authExpired;

  @override
  String toString() => message;
}

/// What a backup needs from Google Drive. [RestDriveClient] talks to the
/// Drive v3 REST API; tests use a fake.
abstract class DriveClient {
  Future<DriveFile> upload(
    String name,
    String content, {
    Map<String, String> properties = const {},
  });
  Future<List<DriveFile>> list();
  Future<String> download(String id);
  Future<void> delete(String id);
}

/// Drive v3 over HTTPS with an OAuth access token for the `drive.appdata`
/// scope. Files go to `appDataFolder`: hidden from the owner's Drive file
/// list and only readable by this app.
class RestDriveClient implements DriveClient {
  RestDriveClient(this.accessToken, {http.Client? client})
    : _http = client ?? http.Client();

  final String accessToken;
  final http.Client _http;

  static const String _api = 'https://www.googleapis.com/drive/v3/files';
  static const String _upload =
      'https://www.googleapis.com/upload/drive/v3/files';
  static const String _fields = 'id,name,modifiedTime,size,appProperties';

  Map<String, String> get _auth => {'Authorization': 'Bearer $accessToken'};

  DriveException _fail(http.Response r, String what) {
    String reason = '${r.statusCode}';
    try {
      final dynamic body = jsonDecode(r.body);
      if (body is Map && body['error'] is Map) {
        reason = '${(body['error'] as Map)['message'] ?? reason}';
      }
    } catch (_) {}
    return DriveException(
      'Google Drive could not $what ($reason).',
      status: r.statusCode,
      authExpired: r.statusCode == 401,
    );
  }

  Future<http.Response> _send(Future<http.Response> request) async {
    try {
      return await request.timeout(const Duration(seconds: 60));
    } on TimeoutException {
      throw const DriveException('Google Drive did not answer in time.');
    } catch (e) {
      throw DriveException('Could not reach Google Drive: $e');
    }
  }

  @override
  Future<DriveFile> upload(
    String name,
    String content, {
    Map<String, String> properties = const {},
  }) async {
    const String boundary = 'shopkeeper-backup-boundary';
    final String metadata = jsonEncode({
      'name': name,
      'parents': ['appDataFolder'],
      'mimeType': 'application/json',
      if (properties.isNotEmpty) 'appProperties': properties,
    });
    final String body =
        '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$metadata\r\n'
        '--$boundary\r\n'
        'Content-Type: application/json; charset=UTF-8\r\n\r\n'
        '$content\r\n'
        '--$boundary--';
    final http.Response r = await _send(
      _http.post(
        Uri.parse('$_upload?uploadType=multipart&fields=$_fields'),
        headers: {
          ..._auth,
          'Content-Type': 'multipart/related; boundary=$boundary',
        },
        body: utf8.encode(body),
      ),
    );
    if (r.statusCode != 200) throw _fail(r, 'save the backup');
    return DriveFile.fromJson(jsonDecode(r.body) as Map);
  }

  @override
  Future<List<DriveFile>> list() async {
    final Uri uri = Uri.parse(_api).replace(
      queryParameters: {
        'spaces': 'appDataFolder',
        'q': "name contains 'shopkeeper-backup' and trashed = false",
        'orderBy': 'modifiedTime desc',
        'pageSize': '100',
        'fields': 'files($_fields)',
      },
    );
    final http.Response r = await _send(_http.get(uri, headers: _auth));
    if (r.statusCode != 200) throw _fail(r, 'list the backups');
    final dynamic files = (jsonDecode(r.body) as Map)['files'];
    return [
      if (files is List)
        for (final dynamic f in files)
          if (f is Map) DriveFile.fromJson(f),
    ];
  }

  @override
  Future<String> download(String id) async {
    final http.Response r = await _send(
      _http.get(
        Uri.parse('$_api/${Uri.encodeComponent(id)}?alt=media'),
        headers: _auth,
      ),
    );
    if (r.statusCode != 200) throw _fail(r, 'download the backup');
    return utf8.decode(r.bodyBytes);
  }

  @override
  Future<void> delete(String id) async {
    final http.Response r = await _send(
      _http.delete(
        Uri.parse('$_api/${Uri.encodeComponent(id)}'),
        headers: _auth,
      ),
    );
    if (r.statusCode != 204 && r.statusCode != 200 && r.statusCode != 404) {
      throw _fail(r, 'remove an old backup');
    }
  }
}

/// The owner's auto-backup choices for one store (saved on this device).
@immutable
class DriveBackupSettings {
  const DriveBackupSettings({
    this.enabled = false,
    this.hour = 21,
    this.minute = 0,
    this.wifiOnly = true,
    this.enabledAt,
  });

  final bool enabled;
  final int hour;
  final int minute;

  /// Scheduled backups wait for Wi-Fi (or Ethernet). "Back up now" doesn't.
  final bool wifiOnly;

  /// When auto-backup was switched on: earlier windows are not "missed".
  final DateTime? enabledAt;

  DriveBackupSettings copyWith({
    bool? enabled,
    int? hour,
    int? minute,
    bool? wifiOnly,
    DateTime? enabledAt,
  }) => DriveBackupSettings(
    enabled: enabled ?? this.enabled,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
    wifiOnly: wifiOnly ?? this.wifiOnly,
    enabledAt: enabledAt ?? this.enabledAt,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'hour': hour,
    'minute': minute,
    'wifiOnly': wifiOnly,
    if (enabledAt != null) 'enabledAt': enabledAt!.toIso8601String(),
  };

  static DriveBackupSettings fromJson(dynamic json) {
    if (json is! Map) return const DriveBackupSettings();
    int clampInt(dynamic v, int max, int fallback) {
      final int? n = v is int ? v : int.tryParse('$v');
      return n == null || n < 0 || n > max ? fallback : n;
    }

    return DriveBackupSettings(
      enabled: json['enabled'] == true,
      hour: clampInt(json['hour'], 23, 21),
      minute: clampInt(json['minute'], 59, 0),
      wifiOnly: json['wifiOnly'] != false,
      enabledAt: DateTime.tryParse('${json['enabledAt'] ?? ''}'),
    );
  }

  /// "21:00".
  String get timeLabel =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}

/// What happened last (saved on this device, never in the demo).
@immutable
class DriveBackupStatus {
  const DriveBackupStatus({
    this.lastSuccessfulDriveBackupAt,
    this.lastAttemptAt,
    this.lastError,
    this.lastFileName,
  });

  final DateTime? lastSuccessfulDriveBackupAt;
  final DateTime? lastAttemptAt;
  final String? lastError;
  final String? lastFileName;

  Map<String, dynamic> toJson() => {
    if (lastSuccessfulDriveBackupAt != null)
      'lastSuccessfulDriveBackupAt': lastSuccessfulDriveBackupAt!
          .toIso8601String(),
    if (lastAttemptAt != null) 'lastAttemptAt': lastAttemptAt!.toIso8601String(),
    if (lastError != null) 'lastError': lastError,
    if (lastFileName != null) 'lastFileName': lastFileName,
  };

  static DriveBackupStatus fromJson(dynamic json) {
    if (json is! Map) return const DriveBackupStatus();
    return DriveBackupStatus(
      lastSuccessfulDriveBackupAt: DateTime.tryParse(
        '${json['lastSuccessfulDriveBackupAt'] ?? ''}',
      ),
      lastAttemptAt: DateTime.tryParse('${json['lastAttemptAt'] ?? ''}'),
      lastError: json['lastError']?.toString(),
      lastFileName: json['lastFileName']?.toString(),
    );
  }
}

/// When scheduled backups are due. A phone or PC may be off, asleep or
/// offline at the chosen time (Android / iOS don't promise background runs
/// at an exact time), so a missed window is "caught up" the next time the
/// app is open and online.
class DriveSchedule {
  DriveSchedule._();

  /// The latest scheduled time at or before [now] (null when off).
  static DateTime? lastWindow(DriveBackupSettings s, DateTime now) {
    if (!s.enabled) return null;
    final DateTime today = DateTime(
      now.year,
      now.month,
      now.day,
      s.hour,
      s.minute,
    );
    return now.isBefore(today)
        ? DateTime(now.year, now.month, now.day - 1, s.hour, s.minute)
        : today;
  }

  /// The next scheduled time after [now] (null when off).
  static DateTime? nextWindow(DriveBackupSettings s, DateTime now) {
    if (!s.enabled) return null;
    final DateTime today = DateTime(
      now.year,
      now.month,
      now.day,
      s.hour,
      s.minute,
    );
    return now.isBefore(today)
        ? today
        : DateTime(now.year, now.month, now.day + 1, s.hour, s.minute);
  }

  /// A backup is due when the latest window has no successful backup after
  /// it. Windows before auto-backup was switched on don't count.
  static bool isDue(
    DriveBackupSettings s,
    DateTime? lastSuccess,
    DateTime now,
  ) {
    final DateTime? window = lastWindow(s, now);
    if (window == null) return false;
    final DateTime? since = s.enabledAt;
    if (since != null && window.isBefore(since)) return false;
    return lastSuccess == null || lastSuccess.isBefore(window);
  }

  /// Due and the window passed more than a few minutes ago: the backup was
  /// missed (app closed, offline or not on Wi-Fi) and will catch up.
  static bool isCatchUpPending(
    DriveBackupSettings s,
    DateTime? lastSuccess,
    DateTime now,
  ) {
    if (!isDue(s, lastSuccess, now)) return false;
    final DateTime window = lastWindow(s, now)!;
    return now.difference(window) > const Duration(minutes: 5);
  }
}

/// The result of one backup attempt.
enum DriveOutcome {
  done,
  notDue,
  demo,
  offline,
  needsAccess,
  failed,
  busy,
}

/// Google Drive backup: manual "Back up now", a daily scheduled backup while
/// the app is open, and catch-up of a missed window on open / resume once
/// online. Keeps the newest [keep] backups of this store.
///
/// Nothing is saved (settings, times) and nothing is uploaded in the demo.
class DriveBackupService with WidgetsBindingObserver {
  DriveBackupService._();
  static final DriveBackupService instance = DriveBackupService._();

  /// The Drive scope: only files this app created, in its hidden folder.
  static const String scope = 'https://www.googleapis.com/auth/drive.appdata';

  /// Backups of one store kept on Drive.
  static const int keep = 10;

  // Replaced in tests.
  Future<String?> Function({required bool interactive}) tokenProvider =
      _defaultToken;
  DriveClient Function(String token) clientFactory = RestDriveClient.new;
  Future<bool> Function({required bool wifiOnly}) networkOk = _defaultNetwork;
  DateTime Function() clock = DateTime.now;

  final ValueNotifier<DriveBackupSettings> settings = ValueNotifier(
    const DriveBackupSettings(),
  );
  final ValueNotifier<DriveBackupStatus> status = ValueNotifier(
    const DriveBackupStatus(),
  );
  final ValueNotifier<bool> busy = ValueNotifier(false);

  String? _loadedNs;
  Timer? _ticker;
  bool _observing = false;

  static Future<String?> _defaultToken({required bool interactive}) =>
      AuthService.instance.accessTokenFor(const [
        scope,
      ], interactive: interactive);

  static Future<bool> _defaultNetwork({required bool wifiOnly}) async {
    try {
      final List<ConnectivityResult> r = await Connectivity()
          .checkConnectivity();
      if (wifiOnly) {
        return r.contains(ConnectivityResult.wifi) ||
            r.contains(ConnectivityResult.ethernet);
      }
      return r.any((c) => c != ConnectivityResult.none);
    } catch (_) {
      return true; // unknown: try, and report a network error if it fails
    }
  }

  String get _ns => AppData.instance.namespace;
  bool get isDemo => _ns == AppData.demoNamespace;

  static String _settingsKey(String ns) => 'shop.$ns.driveBackup.settings.v1';
  static String _statusKey(String ns) => 'shop.$ns.driveBackup.status.v1';

  /// Reads this store's settings and status (again when the store changed).
  void ensureLoaded() {
    if (_loadedNs == _ns) return;
    _loadedNs = _ns;
    if (isDemo || !LocalStore.instance.isReady) {
      settings.value = const DriveBackupSettings();
      status.value = const DriveBackupStatus();
      return;
    }
    settings.value = DriveBackupSettings.fromJson(
      LocalStore.instance.readJson(_settingsKey(_ns)),
    );
    status.value = DriveBackupStatus.fromJson(
      LocalStore.instance.readJson(_statusKey(_ns)),
    );
  }

  @visibleForTesting
  void debugReset() {
    _loadedNs = null;
    _ticker?.cancel();
    _ticker = null;
    settings.value = const DriveBackupSettings();
    status.value = const DriveBackupStatus();
    busy.value = false;
    tokenProvider = _defaultToken;
    clientFactory = RestDriveClient.new;
    networkOk = _defaultNetwork;
    clock = DateTime.now;
  }

  /// Saves new settings for this store (in memory only in the demo, where
  /// the switches are disabled anyway).
  Future<void> updateSettings(DriveBackupSettings next) async {
    ensureLoaded();
    final bool turnedOn = next.enabled && !settings.value.enabled;
    if (turnedOn) next = next.copyWith(enabledAt: clock());
    settings.value = next;
    if (isDemo || !LocalStore.instance.isReady) return;
    await LocalStore.instance.writeJson(_settingsKey(_ns), next.toJson());
  }

  Future<void> _setStatus(DriveBackupStatus next) async {
    status.value = next;
    if (isDemo || !LocalStore.instance.isReady) return;
    await LocalStore.instance.writeJson(_statusKey(_ns), next.toJson());
  }

  bool get isDue {
    ensureLoaded();
    return DriveSchedule.isDue(
      settings.value,
      status.value.lastSuccessfulDriveBackupAt,
      clock(),
    );
  }

  bool get isCatchUpPending {
    ensureLoaded();
    return DriveSchedule.isCatchUpPending(
      settings.value,
      status.value.lastSuccessfulDriveBackupAt,
      clock(),
    );
  }

  /// Starts the in-app schedule: checks every minute and when the app comes
  /// back to the front, plus once now (catch-up on open).
  void start() {
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    _ticker ??= Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(runIfDue());
    });
    unawaited(runIfDue());
  }

  void stop() {
    _ticker?.cancel();
    _ticker = null;
    if (_observing) {
      WidgetsBinding.instance.removeObserver(this);
      _observing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(runIfDue());
  }

  /// The scheduled / catch-up backup: quiet (never asks for access), and
  /// only when due, not the demo, and the network allows it.
  Future<DriveOutcome> runIfDue() async {
    ensureLoaded();
    if (isDemo) return DriveOutcome.demo;
    if (!AppData.instance.isAccountLoaded) return DriveOutcome.notDue;
    if (!isDue) return DriveOutcome.notDue;
    if (busy.value) return DriveOutcome.busy;
    if (!await networkOk(wifiOnly: settings.value.wifiOnly)) {
      return DriveOutcome.offline;
    }
    return backupNow(interactive: false);
  }

  String _fileName(DateTime at) {
    String two(int n) => n.toString().padLeft(2, '0');
    final String stamp =
        '${at.year}${two(at.month)}${two(at.day)}-${two(at.hour)}${two(at.minute)}';
    return 'shopkeeper-backup-$stamp.json';
  }

  /// Uploads a full JSON backup now. With [interactive] (a button press)
  /// Google may ask the owner to allow Drive access.
  Future<DriveOutcome> backupNow({bool interactive = true}) async {
    ensureLoaded();
    if (isDemo) return DriveOutcome.demo;
    if (busy.value) return DriveOutcome.busy;
    busy.value = true;
    final DateTime at = clock();
    try {
      final String? token = await tokenProvider(interactive: interactive);
      if (token == null) {
        await _setStatus(
          DriveBackupStatus(
            lastSuccessfulDriveBackupAt:
                status.value.lastSuccessfulDriveBackupAt,
            lastAttemptAt: at,
            lastError:
                'Google Drive access is needed. Tap "Back up now" to allow it.',
            lastFileName: status.value.lastFileName,
          ),
        );
        return DriveOutcome.needsAccess;
      }
      final DriveClient drive = clientFactory(token);
      final String name = _fileName(at);
      try {
        await drive.upload(
          name,
          BackupService.encodeJson(BackupService.buildJson(now: at)),
          properties: {
            'ns': _ns,
            'storeName': StoreProfileState.current.name,
          },
        );
      } on DriveException catch (e) {
        if (e.authExpired) await AuthService.instance.clearAccessToken(token);
        rethrow;
      }
      await _prune(drive);
      await _setStatus(
        DriveBackupStatus(
          lastSuccessfulDriveBackupAt: at,
          lastAttemptAt: at,
          lastFileName: name,
        ),
      );
      return DriveOutcome.done;
    } catch (e) {
      final String message = e is AuthFailure ? e.message : '$e';
      await _setStatus(
        DriveBackupStatus(
          lastSuccessfulDriveBackupAt: status.value.lastSuccessfulDriveBackupAt,
          lastAttemptAt: at,
          lastError: message,
          lastFileName: status.value.lastFileName,
        ),
      );
      return DriveOutcome.failed;
    } finally {
      busy.value = false;
    }
  }

  /// Removes this store's backups beyond the newest [keep] (best effort).
  Future<void> _prune(DriveClient drive) async {
    try {
      final List<DriveFile> mine =
          (await drive.list()).where((f) => f.namespace == _ns).toList()
            ..sort(
              (a, b) => (b.modifiedTime ?? DateTime(2000)).compareTo(
                a.modifiedTime ?? DateTime(2000),
              ),
            );
      for (final DriveFile old in mine.skip(keep)) {
        await drive.delete(old.id);
      }
    } catch (e) {
      debugPrint('DriveBackup: could not remove old backups: $e');
    }
  }

  Future<DriveClient> _client() async {
    final String? token = await tokenProvider(interactive: true);
    if (token == null) {
      throw const DriveException('Google Drive access was not allowed.');
    }
    return clientFactory(token);
  }

  /// Backups on Drive, newest first (asks for access when needed).
  Future<List<DriveFile>> listBackups() async {
    final List<DriveFile> files = await (await _client()).list();
    files.sort(
      (a, b) => (b.modifiedTime ?? DateTime(2000)).compareTo(
        a.modifiedTime ?? DateTime(2000),
      ),
    );
    return files;
  }

  Future<String> download(String id) async => (await _client()).download(id);
}
