import 'package:flutter/material.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';

/// Welcome screen: sign in to an existing store, set up a new one, or try
/// the demo first.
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

  Widget _option({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback? onTap,
    bool primary = false,
  }) {
    final p = context.pal;
    return SurfaceCard(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          IconBadge(icon, size: 42, selected: primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    color: onTap == null ? p.textMuted : p.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: p.textMuted),
        ],
      ),
    );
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
              constraints: const BoxConstraints(maxWidth: 440),
              child: ValueListenableBuilder<FirebaseStatus>(
                valueListenable: FirebaseService.instance.status,
                builder: (context, status, _) {
                  final bool canSignIn = status.isReady && googleSupported;
                  return Column(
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
                        'POS & cash book for your shop, backed up and in sync '
                        'on all your devices.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: p.textMuted),
                      ),
                      const SizedBox(height: 24),
                      _option(
                        icon: Icons.login_rounded,
                        title: 'Sign in with Google',
                        subtitle: googleSupported
                            ? 'Open your store on this device, or start one '
                                  'linked to your account.'
                            : 'Available in the Android and web apps.',
                        primary: true,
                        onTap: _busy || !canSignIn
                            ? null
                            : () => _run(
                                () => AppFlow.instance.signInWithGoogle(),
                              ),
                      ),
                      const SizedBox(height: 10),
                      _option(
                        icon: Icons.storefront_rounded,
                        title: 'Set up a new store',
                        subtitle: googleSupported
                            ? 'Store details, then Firebase, then sign in '
                                  'with Google to finish.'
                            : 'Needs Google sign-in: set up your store in '
                                  'the Android or web app.',
                        // Setup can only be finished by signing in, so it
                        // isn't offered where Google sign-in doesn't work.
                        onTap: _busy || !googleSupported
                            ? null
                            : () => _run(() => AppFlow.instance.startNewStore()),
                      ),
                      const SizedBox(height: 10),
                      _option(
                        icon: Icons.play_circle_outline_rounded,
                        title: 'Try the demo',
                        subtitle: 'Explore with sample products and sales. '
                            'Nothing is saved; it resets when you leave.',
                        onTap: _busy
                            ? null
                            : () => _run(() => AppFlow.instance.startDemo()),
                      ),
                      if (googleSupported && !status.isReady) ...[
                        const SizedBox(height: 12),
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
                      if (_busy) ...[
                        const SizedBox(height: 16),
                        const Center(child: CircularProgressIndicator()),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 12),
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
                      const SizedBox(height: 16),
                      TextButton.icon(
                        onPressed: _busy ? null : _openFirebaseSettings,
                        icon: const Icon(Icons.settings_rounded, size: 18),
                        label: Text(
                          status.source == FirebaseSource.userConfig
                              ? 'Firebase settings (${status.projectId})'
                              : 'Use my own Firebase project',
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
