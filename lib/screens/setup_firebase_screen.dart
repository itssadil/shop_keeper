import 'package:flutter/material.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/widgets/setup_steps.dart';

/// New-store setup, step 2 of 3: connect the shop's own Firebase project.
/// "Continue" is only possible once Firebase is running with it.
class SetupFirebaseScreen extends StatefulWidget {
  const SetupFirebaseScreen({super.key});

  @override
  State<SetupFirebaseScreen> createState() => _SetupFirebaseScreenState();
}

class _SetupFirebaseScreenState extends State<SetupFirebaseScreen> {
  bool _busy = false;
  // Why this step was shown (e.g. the store database refused the sign-in).
  late String? _error = AppFlow.instance.takeNotice();

  /// A signed-in account connecting its store database on this device,
  /// rather than a new store being set up.
  final bool _existing = AppFlow.instance.connectingExistingStore;

  Future<void> _signOut() async {
    await AppFlow.instance.signOut();
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil(AppRoutes.login, (_) => false);
  }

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

  Future<void> _openSettings() async {
    await Navigator.of(context).pushNamed(AppRoutes.firebaseSettings);
    if (mounted) setState(() => _error = null);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(
          _existing ? 'Connect your store database' : 'Your store database',
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ValueListenableBuilder<FirebaseStatus>(
              valueListenable: FirebaseService.instance.status,
              builder: (context, status, _) {
                final bool ready = AppFlow.instance.firebaseReady;
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (!_existing) ...[
                      const SetupSteps(current: 2),
                      const SizedBox(height: 16),
                    ],
                    Text(
                      _existing
                          ? '"${StoreProfileState.current.name}" keeps its '
                                'products, sales and cash book in your store '
                                'database. Connect this device to it once; '
                                'the settings are then saved with your '
                                'Shopkeeper account for your other devices.'
                          : '"${StoreProfileState.current.name}" keeps its '
                                'products, sales and cash book in your store '
                                'database: your own Firebase project. Store '
                                'details and tills are kept with your '
                                'Shopkeeper account.',
                      style: TextStyle(color: p.textMuted),
                    ),
                    const SizedBox(height: 16),
                    SurfaceCard(
                      padding: const EdgeInsets.all(14),
                      onTap: _busy ? null : _openSettings,
                      child: Row(
                        children: [
                          Icon(
                            ready
                                ? Icons.cloud_done_rounded
                                : Icons.cloud_off_rounded,
                            color: ready ? p.success : p.warning,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  ready
                                      ? 'Connected to ${status.projectId}'
                                      : 'Not connected yet',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: p.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  ready
                                      ? 'Tap to change the Firebase settings.'
                                      : (status.userConfigError ??
                                            'Tap to enter your Firebase '
                                                'project settings.'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: status.userConfigError != null &&
                                            !ready
                                        ? p.danger
                                        : p.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded),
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
                    if (ready)
                      ElevatedButton(
                        onPressed: _busy
                            ? null
                            : () => _run(AppFlow.instance.confirmFirebaseSetup),
                        child: Text(_existing ? 'Connect and open my store' : 'Continue'),
                      )
                    else
                      ElevatedButton.icon(
                        onPressed: _busy ? null : _openSettings,
                        icon: const Icon(Icons.settings_rounded),
                        label: const Text('Enter Firebase settings'),
                      ),
                    if (_existing)
                      TextButton(
                        onPressed: _busy ? null : _signOut,
                        child: const Text('Sign out'),
                      )
                    else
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
