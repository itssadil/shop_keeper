import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/models/firebase_user_config.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/shopkeeper_accounts.dart';
import 'package:shopkeeper/services/shopkeeper_firebase_config.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';

/// Connects this device to the shop's store database: the owner's own
/// Firebase project, where products, discounts, sales and the cash book are
/// kept (the account itself lives in the Shopkeeper database).
///
/// The values are saved on this device only and Firebase is restarted with
/// them straight away. "Disconnect this device" forgets them again.
class FirebaseSettingsScreen extends StatefulWidget {
  const FirebaseSettingsScreen({super.key});

  /// The Android app the owner registers in their store project.
  static const String androidPackage = 'shop.shopkeeper.shopkeeper';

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
  }

  FirebaseUserConfig get _config => FirebaseUserConfig(
    apiKey: _apiKey.text,
    appId: _appId.text,
    messagingSenderId: _senderId.text,
    projectId: _projectId.text,
    authDomain: _authDomain.text,
    storageBucket: _storageBucket.text,
    databaseURL: _databaseUrl.text,
  );

  Future<void> _pasteSnippet() async {
    // Reading the clipboard can be refused (e.g. by the browser); then the
    // snippet is pasted into a box instead.
    String text = '';
    try {
      final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);
      text = data?.text ?? '';
    } catch (_) {
      text = '';
    }
    FirebaseUserConfig? parsed = FirebaseUserConfig.tryParseSnippet(text);
    if (!mounted) return;
    if (parsed == null) {
      final String? typed = await _askForSnippet();
      if (!mounted || typed == null) return;
      parsed = FirebaseUserConfig.tryParseSnippet(typed);
    }
    if (parsed == null) {
      setState(() {
        _error =
            'The clipboard does not contain a Firebase config snippet. '
            'Copy the "firebaseConfig = { ... }" block from the Firebase '
            'console first.';
        _success = null;
      });
      return;
    }
    setState(() {
      _fill(parsed!);
      _showOptional = true;
      _error = null;
      _success = 'Filled in from the clipboard. Check the values, then save.';
    });
  }

  /// A box to paste the snippet into (Ctrl+V / long-press → Paste).
  Future<String?> _askForSnippet() => showDialog<String>(
    context: context,
    builder: (_) => const _PasteSnippetDialog(),
  );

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
    if (error == null) {
      await AppFlow.instance.rememberThisDeviceStoreDatabase();
      if (!mounted) return;
    }
    // Opened from a setup or sign-in step: carry on there.
    if (error == null && Navigator.of(context).canPop()) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_success!)));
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
    Navigator.of(context)
        .pushNamedAndRemoveUntil(AppRoutes.splash, (_) => false);
  }

  Future<void> _copy(String label, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('$label copied.')));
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
                Text(
                  text,
                  style: TextStyle(fontSize: 12, color: p.textPrimary),
                ),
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
            'Authentication → Sign-in method → Google: enable it, and under '
                '"Safelist client IDs from external projects" add the '
                'Shopkeeper client ID, so your Shopkeeper sign-in also opens '
                'your store database.',
            action: copyChip(
              'Shopkeeper client ID',
              ShopkeeperFirebaseConfig.googleWebClientId,
            ),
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
                'and/or an Android app for the phone with this package name:',
            action: copyChip(
              'Package name',
              FirebaseSettingsScreen.androidPackage,
            ),
          ),
          step(
            '5',
            'Copy that app\'s "firebaseConfig" snippet, tap "Paste config '
                'snippet" below and save. Your Shopkeeper account remembers '
                'it, so other devices of the same platform connect on their '
                'own when you sign in.',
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
                    if (ready &&
                        !kIsWeb &&
                        (AppFlow.instance.account?.usesWebFallback(
                              ShopkeeperAccounts.platformKey,
                            ) ??
                            false)) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Using your store\'s Web app settings. Save this '
                        'device\'s own app settings below to use those '
                        'instead.',
                        key: const Key('web-fallback-note'),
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
      appBar: AppBar(title: const Text('Store database')),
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
                        _field(
                          _apiKey,
                          'API key',
                          hint: 'AIza…',
                          required: true,
                        ),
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
    ]) {
      c.dispose();
    }
    super.dispose();
  }
}

/// Asks for the firebaseConfig snippet when the clipboard can't be read.
class _PasteSnippetDialog extends StatefulWidget {
  const _PasteSnippetDialog();

  @override
  State<_PasteSnippetDialog> createState() => _PasteSnippetDialogState();
}

class _PasteSnippetDialogState extends State<_PasteSnippetDialog> {
  final TextEditingController _box = TextEditingController();

  @override
  void dispose() {
    _box.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('firebase-paste-dialog'),
    title: const Text('Paste config snippet'),
    content: SizedBox(
      width: 420,
      child: TextField(
        key: const Key('firebase-paste-box'),
        controller: _box,
        autofocus: true,
        minLines: 6,
        maxLines: 10,
        decoration: const InputDecoration(
          hintText: 'const firebaseConfig = { apiKey: "...", ... };',
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('firebase-paste-use'),
        onPressed: () => Navigator.pop(context, _box.text),
        child: const Text('Fill in'),
      ),
    ],
  );
}
