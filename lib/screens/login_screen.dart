import 'package:flutter/material.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';

/// Sign in with Google (Firebase Auth), or keep using the app offline.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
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
      if (!mounted) return;
      setState(() => _error = e.cancelled ? null : e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openFirebaseSettings() async {
    await Navigator.of(context).pushNamed(AppRoutes.firebaseSettings);
    if (mounted) setState(() => _error = null);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final bool googleSupported = AuthService.instance.isGoogleSignInSupported;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(
                    child: IconBadge(
                      Icons.point_of_sale_rounded,
                      size: 64,
                      selected: true,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Welcome to Shopkeeper',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Sign in to back up your shop and use it on other devices.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: p.textMuted),
                  ),
                  const SizedBox(height: 24),
                  SurfaceCard(
                    padding: const EdgeInsets.all(20),
                    child: ValueListenableBuilder<FirebaseStatus>(
                      valueListenable: FirebaseService.instance.status,
                      builder: (context, status, _) {
                        final bool canSignIn = status.isReady && googleSupported;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ElevatedButton.icon(
                              onPressed: _busy || !canSignIn
                                  ? null
                                  : () => _run(
                                      () => AppFlow.instance.signInWithGoogle(),
                                    ),
                              icon: _busy
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.login_rounded),
                              label: const Text('Sign in with Google'),
                            ),
                            if (!googleSupported) ...[
                              const SizedBox(height: 10),
                              Text(
                                'Google Sign-In is available in the Android '
                                'and web versions of the app.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.textMuted,
                                ),
                              ),
                            ] else if (!status.isReady) ...[
                              const SizedBox(height: 10),
                              Text(
                                status.userConfigError ??
                                    status.message ??
                                    'Firebase is not connected.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: status.userConfigError != null
                                      ? p.danger
                                      : p.warning,
                                ),
                              ),
                            ],
                            if (_error != null) ...[
                              const SizedBox(height: 10),
                              Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.danger,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: _busy ? null : _openFirebaseSettings,
                              icon: const Icon(Icons.settings_rounded),
                              label: Text(
                                status.source == FirebaseSource.userConfig
                                    ? 'Firebase settings (${status.projectId})'
                                    : 'Set up Firebase',
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _run(() => AppFlow.instance.continueOffline()),
                    child: const Text('Continue without an account'),
                  ),
                  Text(
                    'Offline data is saved on this device only.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: p.textMuted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
