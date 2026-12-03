import 'package:flutter/material.dart';
import 'package:shopkeeper/backup/drive_backup.dart';
import 'package:shopkeeper/backup/restore_flow.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';

/// Profile → "Google Drive backup": the account, daily auto-backup time,
/// Wi-Fi only, last result, a catch-up note, "Back up now" and restore.
class DriveBackupCard extends StatefulWidget {
  const DriveBackupCard({super.key});

  @override
  State<DriveBackupCard> createState() => _DriveBackupCardState();
}

class _DriveBackupCardState extends State<DriveBackupCard> {
  DriveBackupService get _drive => DriveBackupService.instance;

  @override
  void initState() {
    super.initState();
    _drive.ensureLoaded();
  }

  Future<void> _backupNow() async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final DriveOutcome r = await _drive.backupNow();
    final String text = switch (r) {
      DriveOutcome.done => 'Backed up to Google Drive.',
      DriveOutcome.demo => 'The demo is never backed up.',
      DriveOutcome.busy => 'A backup is already running.',
      _ => _drive.status.value.lastError ?? 'Backup failed.',
    };
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _pickTime(DriveBackupSettings s) async {
    final TimeOfDay? t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: s.hour, minute: s.minute),
    );
    if (t == null) return;
    await _drive.updateSettings(s.copyWith(hour: t.hour, minute: t.minute));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final bool demo = _drive.isDemo;
    final String account =
        AuthService.instance.currentUser?.email ?? 'the signed-in Google account';
    return ListenableBuilder(
      listenable: Listenable.merge([
        _drive.settings,
        _drive.status,
        _drive.busy,
      ]),
      builder: (context, _) {
        final DriveBackupSettings s = _drive.settings.value;
        final DriveBackupStatus st = _drive.status.value;
        final bool busy = _drive.busy.value;
        final DateTime now = _drive.clock();
        final DateTime? next = DriveSchedule.nextWindow(s, now);
        final bool catchUp = !demo && _drive.isCatchUpPending;
        return SurfaceCard(
          key: const Key('drive-card'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.add_to_drive_rounded, color: p.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Google Drive backup',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (demo)
                Text(
                  'The demo store is never backed up or restored.',
                  key: const Key('drive-demo'),
                  style: TextStyle(fontSize: 13, color: p.textMuted),
                )
              else ...[
                Text(
                  'Account: $account (hidden app folder on Drive, newest '
                  '${DriveBackupService.keep} kept)',
                  key: const Key('drive-account'),
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
                SwitchListTile(
                  key: const Key('drive-auto'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Daily auto-backup'),
                  value: s.enabled,
                  onChanged: (v) =>
                      _drive.updateSettings(s.copyWith(enabled: v)),
                ),
                if (s.enabled) ...[
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Backs up at',
                          style: TextStyle(color: p.textPrimary),
                        ),
                      ),
                      OutlinedButton.icon(
                        key: const Key('drive-time'),
                        onPressed: () => _pickTime(s),
                        icon: const Icon(Icons.schedule_rounded, size: 18),
                        label: Text(s.timeLabel),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    key: const Key('drive-wifi'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Only on Wi-Fi'),
                    value: s.wifiOnly,
                    onChanged: (v) =>
                        _drive.updateSettings(s.copyWith(wifiOnly: v)),
                  ),
                ],
                Container(
                  key: const Key('drive-status'),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: (st.lastError != null ? p.warning : p.success)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        st.lastSuccessfulDriveBackupAt == null
                            ? 'Not backed up to Drive yet.'
                            : 'Last Drive backup: '
                                  '${ReceiptData.formatDate(st.lastSuccessfulDriveBackupAt!)}',
                        style: TextStyle(fontSize: 13, color: p.textPrimary),
                      ),
                      if (st.lastError != null)
                        Text(
                          'Last try failed: ${st.lastError}',
                          key: const Key('drive-error'),
                          style: TextStyle(fontSize: 12, color: p.danger),
                        ),
                      if (next != null)
                        Text(
                          'Next scheduled: ${ReceiptData.formatDate(next)}',
                          style: TextStyle(fontSize: 12, color: p.textMuted),
                        ),
                      if (catchUp)
                        Text(
                          'A scheduled backup was missed. It runs as soon '
                          'as the app is open and ${s.wifiOnly ? 'on Wi-Fi' : 'online'}.',
                          key: const Key('drive-catchup'),
                          style: TextStyle(fontSize: 12, color: p.warning),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      key: const Key('drive-backup-now'),
                      onPressed: busy ? null : _backupNow,
                      icon: busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.cloud_upload_rounded, size: 18),
                      label: const Text('Back up now'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('drive-restore'),
                      onPressed: busy
                          ? null
                          : () => RestoreFlow.fromDrive(context),
                      icon: const Icon(Icons.cloud_download_rounded, size: 18),
                      label: const Text('Restore from Drive'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Scheduled backups run while ShopKeeper is open. If the '
                  'device was off or offline at that time, the backup catches '
                  'up the next time the app is opened.',
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
