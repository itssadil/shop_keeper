import 'package:flutter/material.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/shopkeeper_accounts.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/widgets/google_mark.dart';
import 'package:shopkeeper/widgets/setup_steps.dart';

/// New-store setup, step 3 of 3: Google sign-in, which registers the store
/// in the Shopkeeper database and finishes setup. A Google account that
/// already has a store is not registered again: a warning offers to open
/// that store instead.
class SetupSignInScreen extends StatefulWidget {
  const SetupSignInScreen({super.key});

  @override
  State<SetupSignInScreen> createState() => _SetupSignInScreenState();
}

class _SetupSignInScreenState extends State<SetupSignInScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _run(Future<String> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final String route = await action();
      if (!mounted) return;
      Navigator.of(context).pushNamedAndRemoveUntil(route, (_) => false);
    } on DuplicateAccountFailure catch (e) {
      if (mounted) setState(() => _busy = false);
      await _showDuplicate(e);
    } on AuthFailure catch (e) {
      if (mounted) setState(() => _error = e.cancelled ? null : e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The Google account already has a store: nothing was created. Offer to
  /// open that store, or to use another Google account.
  Future<void> _showDuplicate(DuplicateAccountFailure e) async {
    final bool? openExisting = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final p = ctx.pal;
        return AlertDialog(
          icon: Icon(Icons.warning_amber_rounded, color: p.warning, size: 32),
          title: const Text('This Google account already has a store'),
          content: Text(
            '${e.email} is already registered with Shopkeeper'
            '${e.storeName.trim().isEmpty ? '' : ' for "${e.storeName}"'}. '
            'A second store was not created and nothing was changed.\n\n'
            'Sign in to that store, or go back and use another Google '
            'account for this new store.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Use another account'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                e.storeName.trim().isEmpty
                    ? 'Sign in to my store'
                    : 'Sign in to "${e.storeName}"',
              ),
            ),
          ],
        );
      },
    );
    if (!mounted) return;
    if (openExisting == true) {
      await _run(AppFlow.instance.openExistingStoreInstead);
    } else {
      setState(
        () => _error =
            '${e.email} already has a store. Sign in with another Google '
            'account to register this one.',
      );
    }
  }

  Widget _point(IconData icon, String text) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: p.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(color: p.textPrimary)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final AppFlow flow = AppFlow.instance;
    final bool canSignIn = flow.canLinkToCloud;
    final String storeName = StoreProfileState.current.name;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Sign in to finish'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ValueListenableBuilder<FirebaseStatus>(
              valueListenable: FirebaseService.instance.status,
              builder: (context, status, _) {
                final bool firebaseReady = flow.firebaseReady;
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    const SetupSteps(current: 3),
                    const SizedBox(height: 16),
                    SurfaceCard(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Sign in with Google to finish setting up '
                            '"$storeName".',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 12),
                          _point(
                            Icons.person_outline_rounded,
                            'Your Shopkeeper account keeps the store details, '
                            'tills and settings.',
                          ),
                          _point(
                            Icons.cloud_done_rounded,
                            'Products, sales and the cash book go to your '
                            'store database (${status.projectId ?? 'Firebase'}).',
                          ),
                          _point(
                            Icons.devices_rounded,
                            'Sign in with the same Google account on your '
                            'phone or in the browser to open this store.',
                          ),
                          _point(
                            Icons.info_outline_rounded,
                            'A Google account can have one store. If it '
                            'already has one, you\'ll be asked before '
                            'anything happens.',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    if (!canSignIn)
                      Text(
                        'Google sign-in is not available on this device, so '
                        'the setup can\'t be finished here. '
                        '${AuthService.instance.unsupportedReason}',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: p.warning),
                      )
                    else ...[
                      GoogleSignInButton(
                        busy: _busy,
                        onPressed: firebaseReady
                            ? () => _run(flow.finishNewStoreSetup)
                            : null,
                      ),
                      if (_busy && AuthService.instance.signsInWithBrowser) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Finish signing in with Google in your browser, then '
                          'come back here.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: p.textMuted),
                        ),
                        TextButton(
                          onPressed: AuthService.instance.cancelPendingSignIn,
                          child: const Text('Cancel sign-in'),
                        ),
                      ],
                      if (!firebaseReady) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Your store database is not connected. Go back to '
                          'step 2.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: p.warning),
                        ),
                      ],
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: p.danger,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _run(
                              () => flow.goToStep(OnboardingStep.firebase),
                            ),
                      child: const Text('Back to store database'),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
