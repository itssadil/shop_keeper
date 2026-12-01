import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/models/firebase_user_config.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';

/// Lets the shop owner connect the app to their own Firebase project.
///
/// The values are saved on this device only and Firebase is restarted with
/// them straight away. "Disconnect this device" forgets them again.
class FirebaseSettingsScreen extends StatefulWidget {
  const FirebaseSettingsScreen({super.key});

  /// What the owner registers as the Android app in their Firebase project
  /// so Google sign-in works with this app's release build. Certificate
  /// fingerprints are public (they are not the signing key).
  static const String androidPackage = 'shop.shopkeeper.shopkeeper';
  static const String releaseSha1 =
      '0F:2C:F8:6A:DC:2B:E9:DE:C2:C2:F6:8C:34:A7:D4:53:5A:68:4B:8E';
  static const String releaseSha256 =
      '2D:85:FA:51:9C:60:BA:8D:14:E5:18:8C:08:73:4A:0F:3D:77:9B:C7:9C:8C:99:'
      '3A:32:A7:CA:71:8D:CE:E5:32';

  @override
  State<FirebaseSettingsScreen> createState() => _FirebaseSettingsScreenState();
}

class _FirebaseSettingsScreenState extends State<FirebaseSettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _apiKey = TextEditingController();
  final _appId = TextEditingController();
  final _senderId = TextEditingController();
  final _projectId = TextEditingController();
  final _authDomain = TextEditingController();
  final _storageBucket = TextEditingController();
  final _databaseUrl = TextEditingController();
  final _webClientId = TextEditingController();

  bool _busy = false;
  bool _showOptional = false;
  String? _error;
  String? _success;

  @override
  void initState() {
    super.initState();
    final FirebaseUserConfig? saved = FirebaseService.instance.savedUserConfig;
    if (saved != null) _fill(saved);
    _showOptional =
        saved != null &&
        (saved.authDomain.isNotEmpty ||
            saved.storageBucket.isNotEmpty ||
            saved.databaseURL.isNotEmpty);
  }

  void _fill(FirebaseUserConfig c) {
    _apiKey.text = c.apiKey;
    _appId.text = c.appId;
    _senderId.text = c.messagingSenderId;
    _projectId.text = c.projectId;
    _authDomain.text = c.authDomain;
    _storageBucket.text = c.storageBucket;
    _databaseUrl.text = c.databaseURL;
    if (c.googleWebClientId.isNotEmpty) _webClientId.text = c.googleWebClientId;
  }

  FirebaseUserConfig get _config => FirebaseUserConfig(
    apiKey: _apiKey.text,
    appId: _appId.text,
    messagingSenderId: _senderId.text,
    projectId: _projectId.text,
    authDomain: _authDomain.text,
    storageBucket: _storageBucket.text,
    databaseURL: _databaseUrl.text,
    googleWebClientId: _webClientId.text,
  );

  Future<void> _pasteSnippet() async {
    final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);
    final String text = data?.text ?? '';
    final FirebaseUserConfig? parsed = FirebaseUserConfig.tryParseSnippet(text);
    if (!mounted) return;
    if (parsed == null) {
      setState(() {
        _error = 'The clipboard does not contain a Firebase config snippet. '
            'Copy the "firebaseConfig = { ... }" block from the Firebase '
            'console first.';
        _success = null;
      });
      return;
    }
    setState(() {
      _fill(parsed);
      _showOptional = true;
      _error = null;
      _success = 'Filled in from the clipboard. Check the values, then save.';
    });
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final List<String> problems = _config.validate();
    if (problems.isNotEmpty) {
      setState(() {
        _error = problems.join('\n');
        _success = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _success = null;
    });
    final String? error = await FirebaseService.instance.applyUserConfig(
      _config,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      _success = error == null
          ? 'Connected to "${_config.trimmed().projectId}". '
                'You can now sign in with Google.'
          : null;
    });
    // Opened from a setup or sign-in step: carry on there.
    if (error == null && Navigator.of(context).canPop()) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_success!)),
      );
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _disconnect() async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Disconnect this device?'),
        content: const Text(
          'The Firebase settings are removed from this device and you are '
          'signed out. Data saved on this device is kept, and your store in '
          'Firebase is not touched.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _busy = true);
    // Close the signed-in store first, then forget the settings.
    await AppFlow.instance.signOut();
    await FirebaseService.instance.applyUserConfig(null);
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil(
      AppRoutes.splash,
      (_) => false,
    );
  }

  Future<void> _copy(String label, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('$label copied.')));
  }

  Future<void> _copyRules() async {
    final String rules = await rootBundle.loadString('firestore.rules');
    await _copy('Security rules', rules);
  }

  /// The one-time steps to create a Firebase project for the shop.
  Widget _guide() {
    final p = context.pal;
    Widget step(String n, String text, {Widget? action}) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 10,
            backgroundColor: p.primarySoft,
            child: Text(n, style: TextStyle(fontSize: 11, color: p.primary)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: TextStyle(fontSize: 12, color: p.textPrimary)),
                ?action,
              ],
            ),
          ),
        ],
      ),
    );
    Widget copyChip(String label, String value) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: ActionChip(
        avatar: const Icon(Icons.copy_rounded, size: 16),
        label: Text(label, style: const TextStyle(fontSize: 11)),
        onPressed: () => _copy(label, value),
      ),
    );
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        shape: const Border(),
        collapsedShape: const Border(),
        initiallyExpanded: FirebaseService.instance.savedUserConfig == null,
        title: const Text(
          'First time? Create your Firebase project',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
        children: [
          step(
            '1',
            'At console.firebase.google.com, create a project (free Spark '
                'plan is enough).',
          ),
          step(
            '2',
            'Authentication → Sign-in method → enable Google. Note the Web '
                'client ID under "Web SDK configuration".',
          ),
          step(
            '3',
            'Firestore Database → Create database (production mode), then '
                'Rules → replace them with the Shopkeeper rules → Publish.',
            action: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: ActionChip(
                avatar: const Icon(Icons.copy_rounded, size: 16),
                label: const Text(
                  'Copy security rules',
                  style: TextStyle(fontSize: 11),
                ),
                onPressed: _copyRules,
              ),
            ),
          ),
          step(
            '4',
            'Project settings → Your apps → add a Web app (for the browser) '
                'and/or an Android app for the phone with this package name '
                'and SHA fingerprints:',
            action: Wrap(
              spacing: 6,
              children: [
                copyChip('Package name', FirebaseSettingsScreen.androidPackage),
                copyChip('SHA-1', FirebaseSettingsScreen.releaseSha1),
                copyChip('SHA-256', FirebaseSettingsScreen.releaseSha256),
              ],
            ),
          ),
          step(
            '5',
            'Copy that app\'s "firebaseConfig" snippet, tap "Paste config '
                'snippet" below, add the Web client ID and save. Do the same '
                'on every device of the shop.',
          ),
        ],
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    bool required = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: controller,
        enabled: !_busy,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: required ? '$label *' : label,
          hintText: hint,
        ),
      ),
    );
  }

  Widget _statusCard() {
    final p = context.pal;
    return ValueListenableBuilder<FirebaseStatus>(
      valueListenable: FirebaseService.instance.status,
      builder: (context, status, _) {
        final bool ready = status.isReady;
        final String title = switch (status.source) {
          FirebaseSource.userConfig => 'Connected to ${status.projectId}',
          FirebaseSource.none => 'Not connected',
        };
        return SurfaceCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                ready ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                color: ready ? p.success : p.warning,
              ),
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
                    if (!ready && status.message != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        status.message!,
                        style: TextStyle(fontSize: 12, color: p.textMuted),
                      ),
                    ],
                    if (status.userConfigError != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        status.userConfigError!,
                        style: TextStyle(fontSize: 12, color: p.danger),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final bool hasSaved = FirebaseService.instance.savedUserConfig != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Firebase settings')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _statusCard(),
                const SizedBox(height: 12),
                _guide(),
                const SizedBox(height: 16),
                Text(
                  'Your shop\'s own Firebase project: Project settings → '
                  'General → Your apps. Pick the app that matches this device '
                  '(${kIsWeb ? 'Web' : 'Android'}). Saved on this device only; '
                  'use the same project on every device of the shop.',
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _pasteSnippet,
                    icon: const Icon(Icons.content_paste_rounded, size: 18),
                    label: const Text('Paste config snippet'),
                  ),
                ),
                const SizedBox(height: 12),
                SurfaceCard(
                  padding: const EdgeInsets.all(16),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _field(_apiKey, 'API key', hint: 'AIza…', required: true),
                        _field(
                          _appId,
                          'App ID',
                          hint: '1:1234567890:android:abc123',
                          required: true,
                        ),
                        _field(
                          _senderId,
                          'Messaging sender ID',
                          hint: '1234567890',
                          required: true,
                        ),
                        _field(
                          _projectId,
                          'Project ID',
                          hint: 'my-shop-1234',
                          required: true,
                        ),
                        _field(
                          _webClientId,
                          'Google Web client ID (for Google Sign-In)',
                          hint: '1234-abc.apps.googleusercontent.com',
                        ),
                        Text(
                          'Needed on Android: Authentication → Sign-in method → '
                          'Google → Web SDK configuration → Web client ID.',
                          style: TextStyle(fontSize: 11, color: p.textMuted),
                        ),
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: () =>
                              setState(() => _showOptional = !_showOptional),
                          icon: Icon(
                            _showOptional
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                          ),
                          label: const Text('Optional settings'),
                        ),
                        if (_showOptional) ...[
                          _field(
                            _authDomain,
                            'Auth domain',
                            hint: 'my-shop-1234.firebaseapp.com',
                          ),
                          _field(
                            _storageBucket,
                            'Storage bucket',
                            hint: 'my-shop-1234.appspot.com',
                          ),
                          _field(
                            _databaseUrl,
                            'Database URL',
                            hint: 'https://my-shop-1234.firebaseio.com',
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: p.danger,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                if (_success != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _success!,
                    style: TextStyle(
                      color: p.success,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  onPressed: _busy ? null : _save,
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cloud_sync_rounded),
                  label: const Text('Save and connect'),
                ),
                if (hasSaved) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _busy ? null : _disconnect,
                    child: Text(
                      'Disconnect this device',
                      style: TextStyle(color: p.danger),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    for (final c in [
      _apiKey,
      _appId,
      _senderId,
      _projectId,
      _authDomain,
      _storageBucket,
      _databaseUrl,
      _webClientId,
    ]) {
      c.dispose();
    }
    super.dispose();
  }
}
