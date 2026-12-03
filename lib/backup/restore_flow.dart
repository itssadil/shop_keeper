import 'package:flutter/material.dart';
import 'package:shopkeeper/backup/local_backup.dart';
import 'package:shopkeeper/backup/restore_service.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/data_schema.dart';

/// Backup screens: save the store to a file, or pick a backup file, see
/// what is in it and confirm the restore. Cancel or a bad file changes
/// nothing.
class RestoreFlow {
  RestoreFlow._();

  static void _say(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// Saves a backup file. Returns true when one was saved.
  static Future<bool> export(BuildContext context) async {
    final String? where;
    try {
      where = await LocalBackup.export();
    } on StateError catch (e) {
      if (context.mounted) _say(context, e.message);
      return false;
    } catch (e) {
      if (context.mounted) {
        _say(context, 'The backup could not be saved. ($e)');
      }
      return false;
    }
    if (where == null || !context.mounted) return false;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('backup-saved'),
        title: const Text('Backup saved'),
        content: Text(
          'Saved to:\n$where\n\nKeep a copy somewhere other than this '
          'device too (a USB stick, another computer or your own cloud '
          'storage). The file contains your customers\' details, so keep '
          'it private.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    return true;
  }

  /// Asks for a backup file, then previews and restores it.
  static Future<bool> fromFile(BuildContext context) async {
    if (!LocalBackup.allowed) {
      _say(
        context,
        LocalBackup.supported
            ? 'The demo store can\'t be restored from a backup.'
            : 'Restoring is available on Android and Windows.',
      );
      return false;
    }
    final PickedBackup? picked;
    try {
      picked = await LocalBackup.files.pick();
    } on FormatException catch (e) {
      if (context.mounted) await _invalid(context, e.message);
      return false;
    } catch (_) {
      if (context.mounted) {
        await _invalid(context, 'The file could not be read.');
      }
      return false;
    }
    if (picked == null || !context.mounted) return false;
    return previewAndRestore(context, picked.text);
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
      builder: (_) => RestoreConfirmDialog(
        preview: preview,
        syncing: CloudSync.instance.active,
      ),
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

/// Shows what a backup holds and asks to confirm the restore. Pops true to
/// restore.
class RestoreConfirmDialog extends StatefulWidget {
  const RestoreConfirmDialog({
    super.key,
    required this.preview,
    this.syncing = false,
  });

  final BackupPreview preview;

  /// The store syncs with the cloud: the restore is merged with it.
  final bool syncing;

  @override
  State<RestoreConfirmDialog> createState() => _RestoreConfirmDialogState();
}

class _RestoreConfirmDialogState extends State<RestoreConfirmDialog> {
  bool _understood = false;

  @override
  Widget build(BuildContext context) {
    final BackupPreview b = widget.preview;
    final ThemeData theme = Theme.of(context);
    final String made = b.exportedAt == null
        ? 'unknown'
        : ReceiptData.formatDate(b.exportedAt!.toLocal());
    return AlertDialog(
      key: const Key('restore-preview'),
      title: const Text('Restore this backup?'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (b.storeName.isNotEmpty) Text('Store: ${b.storeName}'),
              Text('Made: $made'),
              Text('Data version: ${b.schemaVersion}'),
              const SizedBox(height: 8),
              for (final MapEntry<String, int> c in b.counts.entries)
                Text('${c.value} ${c.key}', key: Key('restore-count-${c.key}')),
              const SizedBox(height: 12),
              Text(
                'This replaces the products, discounts, members, sales and '
                'cash book on this device with the backup\'s. Store details, '
                'tills and PINs stay as they are.',
                key: const Key('restore-warning'),
                style: TextStyle(
                  color: theme.colorScheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (widget.syncing) ...[
                const SizedBox(height: 8),
                const Text(
                  'Your store syncs with the cloud, so the backup is then '
                  'merged with it: what the backup has is uploaded, and '
                  'sales and cash book entries already in the cloud are '
                  'kept. Other tills get the changes too.',
                  key: Key('restore-sync-note'),
                ),
              ],
              CheckboxListTile(
                key: const Key('restore-understand'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _understood,
                onChanged: (v) => setState(() => _understood = v ?? false),
                title: const Text(
                  'I understand the data on this device is replaced',
                ),
              ),
            ],
          ),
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
