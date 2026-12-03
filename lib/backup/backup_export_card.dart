import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/backup/backup_service.dart';
import 'package:shopkeeper/backup/restore_flow.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/data_schema.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';

/// Profile → "Data backup & export": when the data was last exported (or a
/// gentle reminder), and one-tap JSON / CSV exports.
class BackupExportCard extends StatefulWidget {
  const BackupExportCard({super.key});

  @override
  State<BackupExportCard> createState() => _BackupExportCardState();
}

class _BackupExportCardState extends State<BackupExportCard> {
  bool _busy = false;
  String? _lastFolder;

  @override
  void initState() {
    super.initState();
    BackupService.refresh();
  }

  Future<void> _run(Future<BackupResult> Function() export, String what) async {
    if (_busy) return;
    setState(() => _busy = true);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      final BackupResult r = await export();
      if (!mounted) return;
      setState(() => _lastFolder = r.folder);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('$what saved to ${r.folder}'),
            duration: const Duration(seconds: 5),
            action: SnackBarAction(
              label: 'Copy path',
              onPressed: () => Clipboard.setData(ClipboardData(text: r.folder)),
            ),
          ),
        );
    } catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Export failed: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return ValueListenableBuilder<DateTime?>(
      valueListenable: BackupService.lastBackup,
      builder: (context, last, _) {
        final bool remind = BackupService.needsReminder(last);
        return SurfaceCard(
          key: const Key('backup-card'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.save_alt_rounded, color: p.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Data backup & export',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                key: Key(remind ? 'backup-reminder' : 'backup-last'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: (remind ? p.warning : p.success).withValues(
                    alpha: 0.12,
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  last == null
                      ? 'No backup exported from this device yet. Export a '
                            'copy now and keep it somewhere safe.'
                      : remind
                      ? 'Last backup ${ReceiptData.formatDate(last)}. It has '
                            'been over ${BackupService.reminderAfter.inDays} '
                            'days: export a fresh copy.'
                      : 'Last backup ${ReceiptData.formatDate(last)}.',
                  style: TextStyle(fontSize: 13, color: p.textPrimary),
                ),
              ),
              ValueListenableBuilder<int?>(
                valueListenable: AppData.instance.newerSchema,
                builder: (context, newer, _) => newer == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'This store was saved by a newer version of the app '
                          '(data version $newer, this app: '
                          '${DataSchema.current}). Changes are not saved until '
                          'you update the app.',
                          key: const Key('schema-newer-warning'),
                          style: TextStyle(fontSize: 12, color: p.danger),
                        ),
                      ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const Key('export-json'),
                    onPressed: _busy
                        ? null
                        : () =>
                              _run(() => BackupService.exportJson(), 'Backup'),
                    icon: const Icon(Icons.data_object_rounded, size: 18),
                    label: const Text('Export JSON backup'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('export-csv'),
                    onPressed: _busy
                        ? null
                        : () => _run(
                            () => BackupService.exportCsv(),
                            'CSV files',
                          ),
                    icon: const Icon(Icons.table_chart_rounded, size: 18),
                    label: const Text('Export CSV'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('restore-local'),
                    onPressed:
                        _busy ||
                            AppData.instance.namespace ==
                                AppData.demoNamespace
                        ? null
                        : () => RestoreFlow.fromDevice(context),
                    icon: const Icon(Icons.restore_rounded, size: 18),
                    label: const Text('Restore from file'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                _lastFolder == null
                    ? 'JSON: everything, to keep or move to another device. '
                          'CSV: products, members, sales and cash book for a '
                          'spreadsheet.'
                    : 'Saved in $_lastFolder',
                style: TextStyle(fontSize: 12, color: p.textMuted),
              ),
            ],
          ),
        );
      },
    );
  }
}
