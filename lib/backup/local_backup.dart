import 'dart:convert';
import 'dart:io' show Platform;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:shopkeeper/backup/backup_format.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';

/// A backup file the user picked.
class PickedBackup {
  const PickedBackup({required this.name, required this.text});

  final String name;
  final String text;
}

/// Where backup files go: the system's save and open dialogs. Tests swap
/// this for a fake (see [LocalBackup.files]).
abstract class BackupFiles {
  /// Asks where to save [bytes] as [fileName] and saves it there. Returns
  /// where it went (a path or name), or null when the user cancelled.
  Future<String?> save(String fileName, Uint8List bytes);

  /// Asks for a backup file and reads it. Null when the user cancelled.
  Future<PickedBackup?> pick();
}

/// The system dialogs, through `file_picker`: the Storage Access Framework
/// on Android (Downloads, Documents, Drive, a USB stick…), the standard
/// Save/Open dialogs on Windows.
class SystemBackupFiles implements BackupFiles {
  const SystemBackupFiles();

  /// A backup holds the whole store; refuse anything absurdly large.
  static const int maxBytes = 200 * 1024 * 1024;

  @override
  Future<String?> save(String fileName, Uint8List bytes) async {
    final Uri? uri = await FilePicker.saveFile(
      dialogTitle: 'Save Shopkeeper backup',
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/json',
    );
    if (uri == null) return null;
    if (uri.scheme == 'file') return uri.toFilePath();
    // Android hands back a content:// address; its last part is the name.
    final String last = uri.pathSegments.isEmpty
        ? fileName
        : Uri.decodeComponent(uri.pathSegments.last);
    return last.contains(':') ? last.split(':').last : last;
  }

  @override
  Future<PickedBackup?> pick() async {
    final List<PlatformFile> files = await FilePicker.pickFiles(
      dialogTitle: 'Choose a Shopkeeper backup',
      // Android often doesn't know .json files as such, so allow any file
      // there; the content is checked before anything is restored.
      type: Platform.isAndroid ? FileType.any : FileType.custom,
      allowedExtensions: Platform.isAndroid ? null : const ['json'],
    );
    if (files.isEmpty) return null;
    final PlatformFile file = files.first;
    final int? size = await file.length();
    if (size != null && size > maxBytes) {
      throw const FormatException('That file is too large to be a backup.');
    }
    final Uint8List bytes = await file.readAsBytes();
    return PickedBackup(name: file.name, text: utf8.decode(bytes));
  }
}

/// Local backup and restore on Android and Windows: the whole store saved
/// as one JSON file wherever the user chooses, and read back later. No
/// cloud service is involved.
class LocalBackup {
  LocalBackup._();

  static BackupFiles files = const SystemBackupFiles();

  /// Tests: pretend to be on a supported (or unsupported) platform.
  @visibleForTesting
  static bool? debugSupported;

  /// Android and Windows only: the web keeps its data in the browser and
  /// other desktops aren't released.
  static bool get supported =>
      debugSupported ?? (!kIsWeb && (Platform.isAndroid || Platform.isWindows));

  /// The demo is a sandbox: nothing in it is backed up or restored.
  static bool get allowed =>
      supported && AppData.instance.namespace != AppData.demoNamespace;

  static String _lastKey(String namespace) => 'backup.$namespace.lastAt';

  /// When this store was last backed up on this device.
  static final ValueNotifier<DateTime?> lastBackupAt = ValueNotifier(null);

  /// Reads [lastBackupAt] for the open store.
  static void refreshLastBackup() {
    final dynamic raw = LocalStore.instance.readJson(
      _lastKey(AppData.instance.namespace),
    );
    lastBackupAt.value = raw is String ? DateTime.tryParse(raw) : null;
  }

  /// `shopkeeper-backup-<store>-<yyyy-mm-dd-hhmm>.json`
  static String fileName({DateTime? now, String? storeName}) {
    final DateTime t = now ?? DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final String store = (storeName ?? StoreProfileState.current.name)
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final String stamp =
        '${t.year}-${two(t.month)}-${two(t.day)}-${two(t.hour)}${two(t.minute)}';
    return ['shopkeeper-backup', if (store.isNotEmpty) store, stamp].join('-');
  }

  /// Saves the whole store to a file the user chooses. Returns where it
  /// went, or null when cancelled. Throws [StateError] in the demo or on an
  /// unsupported platform.
  static Future<String?> export({DateTime? now}) async {
    if (!supported) {
      throw StateError('Backups are available on Android and Windows.');
    }
    if (!allowed) {
      throw StateError('The demo store can\'t be backed up.');
    }
    final DateTime at = now ?? DateTime.now();
    // Write pending changes first so the file has everything.
    await AppData.instance.saveNow();
    final String json = BackupFormat.encodeJson(
      BackupFormat.buildJson(now: at),
    );
    final String? where = await files.save(
      '${fileName(now: at)}.json',
      Uint8List.fromList(utf8.encode(json)),
    );
    if (where == null) return null;
    await LocalStore.instance.writeJson(
      _lastKey(AppData.instance.namespace),
      at.toIso8601String(),
    );
    lastBackupAt.value = at;
    return where;
  }
}
