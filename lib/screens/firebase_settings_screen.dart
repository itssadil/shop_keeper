import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/models/firebase_user_config.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';

/// Lets the shop owner connect the app to their own Firebase project.
///
/// The values are saved on this device only and Firebase is restarted with
/// them straight away. "Use built-in settings" forgets them again.
class FirebaseSettingsScreen extends StatefulWidget {
  const FirebaseSettingsScreen({super.key});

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
  }

  Future<void> _useBuiltIn() async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Use built-in Firebase settings?'),
        content: const Text(
          'Your saved Firebase settings will be removed from this device and '
          'you will be signed out. Data saved on this device is kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _busy = true);
    final String? message = await FirebaseService.instance.applyUserConfig(
      null,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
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
        c.clear();
      }
      _error = null;
      _success = message == null
          ? 'Using the app\'s built-in Firebase settings.'
          : 'Custom settings removed. $message';
    });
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
          FirebaseSource.userConfig =>
            'Connected with your settings (${status.projectId})',
          FirebaseSource.builtIn =>
            'Connected with built-in settings (${status.projectId})',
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
                const SizedBox(height: 16),
                Text(
                  'Copy these from the Firebase console: Project settings → '
                  'General → Your apps. Pick the app that matches this device '
                  '(Android or Web). They are saved on this device only.',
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
                    onPressed: _busy ? null : _useBuiltIn,
                    child: const Text('Use built-in settings instead'),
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
