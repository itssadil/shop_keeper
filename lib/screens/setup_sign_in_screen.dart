import 'package:flutter/material.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/widgets/setup_steps.dart';

/// New-store setup, step 3 of 3: Google sign-in. A successful sign-in is
/// what finishes the setup and links the store to the account.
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
    } on AuthFailure catch (e) {
      if (mounted) setState(() => _error = e.cancelled ? null : e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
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
    // Came here through "Sign in with Google": already signed in.
    final String? signedInAs = flow.currentUser?.email;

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
                            signedInAs != null
                                ? 'Signed in as $signedInAs. Finish setting '
                                      'up "$storeName" for this account.'
                                : 'Sign in with Google to finish setting up '
                                      '"$storeName".',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 12),
                          _point(
                            Icons.cloud_done_rounded,
                            'Products, sales and the cash book are backed up '
                            'to ${status.projectId ?? 'Firebase'}.',
                          ),
                          _point(
                            Icons.devices_rounded,
                            'Sign in with the same Google account on your '
                            'phone or in the browser to open this store.',
                          ),
                          _point(
                            Icons.info_outline_rounded,
                            'If this Google account already has a store, '
                            'that store opens instead.',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    if (!canSignIn)
                      Text(
                        'Google sign-in is not available on this device, so '
                        'the setup can\'t be finished here. Set up your store '
                        'in the Android or web app, then sign in there.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: p.warning),
                      )
                    else ...[
                      ElevatedButton.icon(
                        onPressed: _busy || !firebaseReady
                            ? null
                            : () => _run(flow.finishNewStoreSetup),
                        icon: _busy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(
                                signedInAs != null
                                    ? Icons.check_rounded
                                    : Icons.login_rounded,
                              ),
                        label: Text(
                          signedInAs != null
                              ? 'Finish setup'
                              : 'Sign in with Google',
                        ),
                      ),
                      if (!firebaseReady) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Firebase is not connected. Go back to step 2.',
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
                      child: const Text('Back to Firebase setup'),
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
