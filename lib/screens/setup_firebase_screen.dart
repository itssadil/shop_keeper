import 'package:flutter/material.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/widgets/setup_steps.dart';

/// New-store setup, step 2 of 3: choose the Firebase project the store is
/// backed up to. "Continue" is only possible once Firebase is running.
class SetupFirebaseScreen extends StatefulWidget {
  const SetupFirebaseScreen({super.key});

  @override
  State<SetupFirebaseScreen> createState() => _SetupFirebaseScreenState();
}

class _SetupFirebaseScreenState extends State<SetupFirebaseScreen> {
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
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _useBuiltIn() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final String? error = await FirebaseService.instance.applyUserConfig(null);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  Future<void> _useOwn() async {
    await Navigator.of(context).pushNamed(AppRoutes.firebaseSettings);
    if (mounted) setState(() => _error = null);
  }

  Widget _choice({
    required bool selected,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback? onTap,
  }) {
    final p = context.pal;
    return Material(
      color: selected ? p.primarySoft : p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected ? p.primary : p.border,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(icon, color: p.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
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
              if (selected)
                Icon(Icons.check_circle_rounded, color: p.success)
              else
                Icon(Icons.radio_button_unchecked_rounded, color: p.border),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Connect to Firebase'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ValueListenableBuilder<FirebaseStatus>(
              valueListenable: FirebaseService.instance.status,
              builder: (context, status, _) {
                final bool ready = AppFlow.instance.firebaseReady;
                final bool own = status.source == FirebaseSource.userConfig;
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    const SetupSteps(current: 2),
                    const SizedBox(height: 16),
                    Text(
                      '"${StoreProfileState.current.name}" will be backed up '
                      'to Firebase, so the same store opens on your phone and '
                      'in the browser, always in sync.',
                      style: TextStyle(color: p.textMuted),
                    ),
                    const SizedBox(height: 16),
                    _choice(
                      selected: ready && !own,
                      icon: Icons.cloud_done_rounded,
                      title: 'Shopkeeper cloud (recommended)',
                      subtitle: 'The app\'s own Firebase project. Nothing to '
                          'set up.',
                      onTap: _busy || (ready && !own) ? null : _useBuiltIn,
                    ),
                    const SizedBox(height: 10),
                    _choice(
                      selected: ready && own,
                      icon: Icons.settings_rounded,
                      title: 'My own Firebase project',
                      subtitle: own
                          ? 'Connected to ${status.projectId}. Tap to change.'
                          : 'For shops that run their own Firebase. You\'ll '
                                'enter its settings next.',
                      onTap: _busy ? null : _useOwn,
                    ),
                    const SizedBox(height: 14),
                    SurfaceCard(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Icon(
                            ready
                                ? Icons.check_circle_rounded
                                : Icons.error_outline_rounded,
                            color: ready ? p.success : p.warning,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              ready
                                  ? 'Connected to Firebase project '
                                        '${status.projectId ?? ''}'
                                  : (status.userConfigError ??
                                        status.message ??
                                        'Firebase is not connected.'),
                              style: TextStyle(
                                fontSize: 12,
                                color: p.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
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
                    const SizedBox(height: 18),
                    ElevatedButton(
                      onPressed: _busy || !ready
                          ? null
                          : () => _run(AppFlow.instance.confirmFirebaseSetup),
                      child: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Continue'),
                    ),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _run(
                              () => AppFlow.instance.goToStep(
                                OnboardingStep.storeDetails,
                              ),
                            ),
                      child: const Text('Back to store details'),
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
