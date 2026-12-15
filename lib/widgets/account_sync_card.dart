import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/screens/store_profile_setup_screen.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/cloud_sync.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/shopkeeper_accounts.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/widgets/account_avatar.dart';
import 'package:shopkeeper/widgets/delete_account_dialog.dart';
import 'package:shopkeeper/widgets/google_mark.dart';

/// Profile-tab card: who is signed in, cloud backup state, and the account
/// actions (edit store, switch account, sign out, Firebase settings,
/// delete account).
class AccountSyncCard extends StatefulWidget {
  const AccountSyncCard({super.key});

  @override
  State<AccountSyncCard> createState() => _AccountSyncCardState();
}

class _AccountSyncCardState extends State<AccountSyncCard> {
  bool _busy = false;

  Future<void> _runAndRoute(Future<String> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final String route = await action();
      if (!mounted) return;
      Navigator.of(context).pushNamedAndRemoveUntil(route, (_) => false);
    } on AuthFailure catch (e) {
      if (!mounted) return;
      if (!e.cancelled) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text(
          'Your shop data is saved on this device and in the cloud. '
          'Sign in again to continue where you left off.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _runAndRoute(() async {
      await AppFlow.instance.signOut();
      return AppRoutes.login;
    });
  }

  Future<void> _switchAccount() async {
    await _runAndRoute(() async {
      // Save this shop first; the next account loads its own data.
      await AppFlow.instance.signOut();
      try {
        return await AppFlow.instance.signInWithGoogle(
          forceAccountPicker: true,
        );
      } on AuthFailure {
        // Already signed out, so a cancelled picker goes to the login page.
        return AppRoutes.login;
      }
    });
  }

  Future<void> _editStore() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const StoreProfileSetupScreen(isEditing: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final User? user = AuthService.instance.currentUser;
    final bool signedIn = user != null;
    final bool demo = AppFlow.instance.isDemo;

    if (demo) {
      return SurfaceCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: p.warning.withValues(alpha: 0.15),
                  child: Icon(Icons.science_outlined, color: p.warning),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Demo store',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                      Text(
                        'Nothing here is saved or synced. Everything resets '
                        'to the original demo when you leave.',
                        style: TextStyle(fontSize: 12, color: p.textMuted),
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
                  onPressed: _busy || !AppFlow.instance.canLinkToCloud
                      ? null
                      : () => _runAndRoute(
                          () => AppFlow.instance.startNewStore(),
                        ),
                  icon: const Icon(Icons.storefront_rounded, size: 18),
                  label: const Text('Set up my real store'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _runAndRoute(() => AppFlow.instance.exitDemo()),
                  icon: const Icon(Icons.logout_rounded, size: 18),
                  label: const Text('Exit demo'),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return SurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              // Falls back to initials if Google's photo can't load
              // (e.g. HTTP 429).
              AccountAvatar(
                photoUrl: user?.photoURL,
                name: user?.displayName,
                email: user?.email,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      signedIn
                          ? (user.displayName ?? user.email ?? 'Signed in')
                          : 'Not backed up',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    if (signedIn)
                      ValueListenableBuilder<String?>(
                        valueListenable: CloudSync.instance.lastError,
                        builder: (context, error, _) {
                          return ListenableBuilder(
                            listenable: Listenable.merge([
                              CloudSync.instance.lastSyncedAt,
                              StoreProfileState.notifier, // 12hr / 24hr
                            ]),
                            builder: (context, _) {
                              final DateTime? syncedAt =
                                  CloudSync.instance.lastSyncedAt.value;
                              final String text =
                                  error ??
                                  (syncedAt != null
                                      ? '${user.email ?? ''} · backed up ${ReceiptData.formatTime(syncedAt)}'
                                      : (user.email ?? 'Cloud backup on'));
                              return Text(
                                text,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: error != null
                                      ? p.warning
                                      : p.textMuted,
                                ),
                              );
                            },
                          );
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const ConnectionStatus(),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : _editStore,
                icon: const Icon(Icons.storefront_rounded, size: 18),
                label: const Text('Edit store details'),
              ),
              if (signedIn) ...[
                OutlinedButton.icon(
                  onPressed: _busy ? null : _switchAccount,
                  icon: const GoogleMark(size: 16),
                  label: const Text('Switch account'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _signOut,
                  icon: Icon(Icons.logout_rounded, size: 18, color: p.danger),
                  label: Text('Sign out', style: TextStyle(color: p.danger)),
                ),
              ],
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () =>
                          Navigator.of(context)
                              .pushNamed(AppRoutes.firebaseSettings),
                icon: const Icon(Icons.settings_rounded, size: 18),
                label: const Text('Firebase settings'),
              ),
              if (signedIn)
                TextButton.icon(
                  key: const Key('delete-account-button'),
                  onPressed: _busy
                      ? null
                      : () => showDeleteAccountDialog(
                          context,
                          uid: user.uid,
                          email: user.email ?? '',
                        ),
                  icon: Icon(
                    Icons.delete_forever_outlined,
                    size: 18,
                    color: p.danger,
                  ),
                  label: Text(
                    'Delete account',
                    style: TextStyle(color: p.danger),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Which databases this device is connected to: the Shopkeeper account
/// (store details, tills, settings) and the store database (products,
/// sales, cash book), with the store database's sync state.
class ConnectionStatus extends StatelessWidget {
  const ConnectionStatus({super.key});

  Widget _line(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
    required Color color,
  }) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$label: ',
                    style: TextStyle(color: p.textMuted),
                  ),
                  TextSpan(
                    text: value,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                ],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final User? account = AppFlow.instance.currentUser;
    return ValueListenableBuilder<FirebaseStatus>(
      valueListenable: FirebaseService.instance.status,
      builder: (context, status, _) => ValueListenableBuilder<String?>(
        valueListenable: CloudSync.instance.lastError,
        builder: (context, syncError, _) => ValueListenableBuilder<String?>(
          valueListenable: ShopkeeperAccounts.instance.lastError,
          builder: (context, accountError, _) {
            final bool storeSignedIn = AppFlow.instance.storeUser != null;
            final bool storeOk =
                status.isReady && storeSignedIn && syncError == null;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _line(
                  context,
                  icon: accountError == null
                      ? Icons.verified_user_rounded
                      : Icons.sync_problem_rounded,
                  color: accountError == null ? p.success : p.warning,
                  label: 'Shopkeeper account',
                  value: account?.email ?? 'Not signed in',
                ),
                _line(
                  context,
                  icon: storeOk
                      ? Icons.cloud_done_rounded
                      : Icons.cloud_off_rounded,
                  color: storeOk ? p.success : p.warning,
                  label: 'Store database',
                  value: !status.isReady
                      ? 'Not connected'
                      : !storeSignedIn
                      ? '${status.projectId} · not signed in'
                      : syncError != null
                      ? '${status.projectId} · offline, will retry'
                      : '${status.projectId} · live',
                ),
                if (accountError != null)
                  Text(
                    accountError,
                    style: TextStyle(fontSize: 11, color: p.warning),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
