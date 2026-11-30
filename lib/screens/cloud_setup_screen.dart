import 'package:flutter/material.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';

/// Step 2 of setting up a new store: link it to the cloud so it's backed up
/// and the same Google account can use it on every device.
///
/// Google sign-in uses the app's own Firebase project; "Use my own Firebase
/// project" lets the owner enter their own settings first. Where sign-in
/// isn't available (Windows), the store can be kept on this device only.
class CloudSetupScreen extends StatefulWidget {
  const CloudSetupScreen({super.key});

  @override
  State<CloudSetupScreen> createState() => _CloudSetupScreenState();
}

class _CloudSetupScreenState extends State<CloudSetupScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _go(Future<String> Function() action) async {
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

  Future<void> _ownFirebase() async {
    await Navigator.of(context).pushNamed(AppRoutes.firebaseSettings);
    if (mounted) setState(() => _error = null);
  }

  Widget _step(String number, String text) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 10,
            backgroundColor: p.primarySoft,
            child: Text(
              number,
              style: TextStyle(fontSize: 11, color: p.primary),
            ),
          ),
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
    final bool canLink = AppFlow.instance.canLinkToCloud;
    final String storeName = StoreProfileState.current.name;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Back up your store'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ValueListenableBuilder<FirebaseStatus>(
              valueListenable: FirebaseService.instance.status,
              builder: (context, status, _) => ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  SurfaceCard(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.check_circle_rounded,
                              color: p.success,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '"$storeName" is set up',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: p.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Last step: link it to your Google account so that',
                          style: TextStyle(color: p.textMuted),
                        ),
                        const SizedBox(height: 8),
                        _step('1', 'products, sales and the cash book are backed up;'),
                        _step('2', 'you can open the same store on your phone and in '
                            'the browser, always in sync;'),
                        _step('3', 'nothing is lost if this device breaks.'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (canLink) ...[
                    ElevatedButton.icon(
                      onPressed: _busy || !status.isReady
                          ? null
                          : () => _go(
                              () => AppFlow.instance.signInWithGoogle(),
                            ),
                      icon: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.login_rounded),
                      label: const Text('Sign in with Google'),
                    ),
                    if (!status.isReady) ...[
                      const SizedBox(height: 8),
                      Text(
                        status.userConfigError ??
                            status.message ??
                            'Firebase is not connected.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: p.warning),
                      ),
                    ],
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _ownFirebase,
                      icon: const Icon(Icons.settings_rounded),
                      label: Text(
                        status.source == FirebaseSource.userConfig
                            ? 'Using your Firebase project (${status.projectId})'
                            : 'Use my own Firebase project',
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Most shops use the built-in option. Choose your own '
                      'project only if you run your own Firebase.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11, color: p.textMuted),
                    ),
                  ] else ...[
                    Text(
                      'Cloud backup needs Google sign-in, which works in the '
                      'Android and web apps. On this device the store can be '
                      'kept locally; sign in from your phone or browser to '
                      'back up a store.',
                      style: TextStyle(color: p.textMuted),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: _busy
                          ? null
                          : () => _go(() => AppFlow.instance.skipCloudSetup()),
                      child: const Text('Keep it on this device'),
                    ),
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
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
