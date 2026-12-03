import 'package:flutter/material.dart';
import 'package:shopkeeper/backup/local_backup.dart';
import 'package:shopkeeper/backup/restore_flow.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';

/// Profile → "Backup & restore" (Android and Windows): save the whole
/// store to a file and restore it later. Hidden on other platforms; in the
/// demo it only explains that the demo isn't backed up.
class BackupCard extends StatefulWidget {
  const BackupCard({super.key});

  @override
  State<BackupCard> createState() => _BackupCardState();
}

class _BackupCardState extends State<BackupCard> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    LocalBackup.refreshLastBackup();
  }

  Future<void> _run(Future<bool> Function(BuildContext) action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action(context);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final bool allowed = LocalBackup.allowed;
    return SurfaceCard(
      key: const Key('backup-card'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: p.primary.withValues(alpha: 0.12),
                child: Icon(Icons.save_alt_rounded, color: p.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Backup file',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                    ValueListenableBuilder<DateTime?>(
                      valueListenable: LocalBackup.lastBackupAt,
                      builder: (context, last, _) => Text(
                        !allowed
                            ? 'The demo store isn\'t backed up.'
                            : last == null
                            ? 'Save the whole store to a file you keep.'
                            : 'Last saved ${ReceiptData.formatDate(last)}',
                        key: const Key('backup-last'),
                        style: TextStyle(fontSize: 12, color: p.textMuted),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                key: const Key('backup-export'),
                onPressed: _busy || !allowed
                    ? null
                    : () => _run(RestoreFlow.export),
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Save backup'),
              ),
              OutlinedButton.icon(
                key: const Key('backup-restore'),
                onPressed: _busy || !allowed
                    ? null
                    : () => _run(RestoreFlow.fromFile),
                icon: const Icon(Icons.restore_rounded, size: 18),
                label: const Text('Restore from file'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
