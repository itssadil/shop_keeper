import 'package:flutter/material.dart';
import 'package:shopkeeper/backup/drive_backup.dart';
import 'package:shopkeeper/backup/restore_service.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/data_schema.dart';

/// Restore screens: pick a backup (Google Drive or this device), see what
/// is in it, confirm the overwrite. Cancel or a bad file changes nothing.
class RestoreFlow {
  RestoreFlow._();

  static void _say(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  static String _size(int? bytes) {
    if (bytes == null) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  /// Picks a backup on Google Drive, then previews and restores it.
  static Future<bool> fromDrive(BuildContext context) async {
    final DriveBackupService drive = DriveBackupService.instance;
    List<DriveFile> files;
    try {
      files = await drive.listBackups();
    } catch (e) {
      if (context.mounted) _say(context, 'Could not list Drive backups: $e');
      return false;
    }
    if (!context.mounted) return false;
    if (files.isEmpty) {
      _say(context, 'No backups on Google Drive yet.');
      return false;
    }
    final DriveFile? picked = await showDialog<DriveFile>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restore from Google Drive'),
        content: SizedBox(
          width: 420,
          child: ListView(
            key: const Key('drive-files'),
            shrinkWrap: true,
            children: [
              for (final DriveFile f in files)
                ListTile(
                  key: Key('drive-file-${f.id}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    f.modifiedTime == null
                        ? f.name
                        : ReceiptData.formatDate(f.modifiedTime!.toLocal()),
                  ),
                  subtitle: Text(
                    [
                      if (f.storeName.isNotEmpty) f.storeName,
                      _size(f.size),
                    ].where((s) => s.isNotEmpty).join(' · '),
                  ),
                  onTap: () => Navigator.pop(context, f),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (picked == null || !context.mounted) return false;
    final String source;
    try {
      source = await drive.download(picked.id);
    } catch (e) {
      if (context.mounted) _say(context, 'Could not download the backup: $e');
      return false;
    }
    if (!context.mounted) return false;
    return previewAndRestore(context, source);
  }

  /// Picks a JSON backup in this device's export folder, then previews and
  /// restores it.
  static Future<bool> fromDevice(BuildContext context) async {
    List<LocalBackupFile> files;
    try {
      files = await RestoreService.localLister();
    } catch (e) {
      if (context.mounted) _say(context, 'Could not read the backup folder: $e');
      return false;
    }
    if (!context.mounted) return false;
    if (files.isEmpty) {
      _say(
        context,
        'No JSON backups on this device. Put a ShopKeeper backup file in the '
        '"ShopKeeper Backups" folder first.',
      );
      return false;
    }
    final LocalBackupFile? picked = await showDialog<LocalBackupFile>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restore from a backup file'),
        content: SizedBox(
          width: 420,
          child: ListView(
            key: const Key('local-files'),
            shrinkWrap: true,
            children: [
              for (final LocalBackupFile f in files)
                ListTile(
                  key: Key('local-file-${f.name}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(f.name, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    '${ReceiptData.formatDate(f.modified)} · ${_size(f.size)}',
                  ),
                  onTap: () => Navigator.pop(context, f),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (picked == null || !context.mounted) return false;
    final String source;
    try {
      source = await RestoreService.localReader(picked.path);
    } catch (e) {
      if (context.mounted) _say(context, 'Could not read ${picked.name}: $e');
      return false;
    }
    if (!context.mounted) return false;
    return previewAndRestore(context, source);
  }

  /// Checks [source], shows what is in it and restores it after an explicit
  /// confirmation. Returns true when the store was restored.
  static Future<bool> previewAndRestore(
    BuildContext context,
    String source,
  ) async {
    final BackupPreview preview;
    try {
      preview = BackupPreview.parse(source);
    } on SchemaTooNewException catch (e) {
      await _invalid(
        context,
        'This backup was made by a newer version of the app (data version '
        '${e.version}; this app reads up to ${DataSchema.current}). Update '
        'the app to restore it.',
      );
      return false;
    } on FormatException catch (e) {
      await _invalid(context, e.message);
      return false;
    }
    if (!context.mounted) return false;
    final bool? ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RestoreConfirmDialog(preview: preview),
    );
    if (ok != true || !context.mounted) return false;
    try {
      await RestoreService.restore(preview);
    } catch (e) {
      if (context.mounted) {
        _say(context, 'Restore failed; nothing was changed. ($e)');
      }
      return false;
    }
    if (context.mounted) _say(context, 'Backup restored.');
    return true;
  }

  static Future<void> _invalid(BuildContext context, String why) =>
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('restore-invalid'),
          title: const Text('Can\'t restore this file'),
          content: Text('$why\n\nNothing was changed.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
}

class _RestoreConfirmDialog extends StatefulWidget {
  const _RestoreConfirmDialog({required this.preview});
  final BackupPreview preview;

  @override
  State<_RestoreConfirmDialog> createState() => _RestoreConfirmDialogState();
}

class _RestoreConfirmDialogState extends State<_RestoreConfirmDialog> {
  bool _understood = false;

  @override
  Widget build(BuildContext context) {
    final BackupPreview b = widget.preview;
    final ThemeData theme = Theme.of(context);
    return AlertDialog(
      key: const Key('restore-preview'),
      title: const Text('Restore this backup?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (b.storeName.isNotEmpty) Text('Store: ${b.storeName}'),
            Text(
              'Made: ${b.exportedAt == null ? 'unknown' : ReceiptData.formatDate(b.exportedAt!.toLocal())}',
            ),
            Text('Data version: ${b.schemaVersion}'),
            const SizedBox(height: 8),
            for (final MapEntry<String, int> c in b.counts.entries)
              Text('${c.value} ${c.key}', key: Key('restore-count-${c.key}')),
            const SizedBox(height: 12),
            Text(
              'This replaces ALL products, discounts, members, sales and cash '
              'book entries on this store with the backup\'s. Store settings '
              'and till PINs stay as they are.',
              style: TextStyle(
                color: theme.colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
            CheckboxListTile(
              key: const Key('restore-understand'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _understood,
              onChanged: (v) => setState(() => _understood = v ?? false),
              title: const Text('I understand the current data is overwritten'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('restore-cancel'),
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('restore-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
          ),
          onPressed: _understood ? () => Navigator.pop(context, true) : null,
          child: const Text('Restore'),
        ),
      ],
    );
  }
}
