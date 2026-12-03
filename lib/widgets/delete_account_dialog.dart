import 'package:flutter/material.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/shopkeeper_accounts.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// Profile → Account → "Delete account": asks for the account and its store
/// data to be deleted (or withdraws that request). Google Play requires
/// this inside the app; the developer then deletes the data within 30 days.
Future<void> showDeleteAccountDialog(
  BuildContext context, {
  required String uid,
  String email = '',
}) => showDialog<void>(
  context: context,
  builder: (_) => DeleteAccountDialog(uid: uid, email: email),
);

class DeleteAccountDialog extends StatefulWidget {
  const DeleteAccountDialog({super.key, required this.uid, this.email = ''});

  final String uid;
  final String email;

  /// What has to be typed to confirm.
  static const String confirmWord = 'DELETE';

  @override
  State<DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<DeleteAccountDialog> {
  final TextEditingController _confirm = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  DateTime? _requestedAt;
  String? _problem;

  /// Set after the request is withdrawn here, to say so.
  bool _withdrawn = false;

  ShopkeeperAccounts get _accounts => ShopkeeperAccounts.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final ShopkeeperAccount? account = await _accounts.fetch(widget.uid);
      if (!mounted) return;
      setState(() {
        _requestedAt = account?.deletionRequestedAt;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _problem =
            'Your account could not be checked. Check the internet '
            'connection and try again.';
      });
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(
          () => _problem =
              'That didn\'t go through. Check the internet '
              'connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _request() => _run(() async {
    final DateTime at = await _accounts.requestDeletion(
      widget.uid,
      email: widget.email,
    );
    if (mounted) {
      setState(() {
        _requestedAt = at;
        _withdrawn = false;
      });
    }
  });

  Future<void> _cancelRequest() => _run(() async {
    await _accounts.cancelDeletion(widget.uid);
    if (mounted) {
      setState(() {
        _requestedAt = null;
        _withdrawn = true;
        _confirm.clear();
      });
    }
  });

  Widget _body(BuildContext context) {
    final p = context.pal;
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final DateTime? at = _requestedAt;
    if (at != null) {
      return Column(
        key: const Key('delete-account-requested'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Deletion requested on ${ReceiptData.formatDate(at)}.',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          const Text(
            'Your Shopkeeper account and its store data will be deleted '
            'within 30 days, and you\'ll get an email when it\'s done. Until '
            'then the app keeps working, and you can withdraw the request.',
          ),
        ],
      );
    }
    return Column(
      key: const Key('delete-account-ask'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_withdrawn) ...[
          Text(
            'Deletion request withdrawn: your account and store data stay.',
            key: const Key('delete-account-withdrawn'),
            style: TextStyle(color: p.success, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
        ],
        const Text(
          'This asks us to permanently delete your Shopkeeper account and '
          'all of its store data: products, stock, sales and receipts, the '
          'cash book, members and settings, on every till.',
        ),
        const SizedBox(height: 8),
        const Text(
          'It is done within 30 days and can\'t be undone afterwards. If you '
          'need your sales records (e.g. for tax), keep copies of your '
          'reports first. Data in your own Firebase project, if you use one, '
          'is yours to delete in the Firebase console.',
        ),
        const SizedBox(height: 12),
        Text(
          'Type ${DeleteAccountDialog.confirmWord} to confirm.',
          style: TextStyle(color: p.textMuted, fontSize: 12),
        ),
        const SizedBox(height: 6),
        TextField(
          key: const Key('delete-account-confirm-text'),
          controller: _confirm,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(
            hintText: DeleteAccountDialog.confirmWord,
            isDense: true,
          ),
          onChanged: (_) => setState(() {}),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final bool requested = _requestedAt != null;
    final bool confirmed =
        _confirm.text.trim().toUpperCase() == DeleteAccountDialog.confirmWord;
    return AlertDialog(
      key: const Key('delete-account-dialog'),
      title: Text(requested ? 'Account deletion' : 'Delete account?'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _body(context),
              if (_problem != null) ...[
                const SizedBox(height: 10),
                Text(
                  _problem!,
                  key: const Key('delete-account-error'),
                  style: TextStyle(color: p.danger),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(requested ? 'Close' : 'Cancel'),
        ),
        if (!_loading && requested)
          OutlinedButton(
            key: const Key('delete-account-withdraw'),
            onPressed: _busy ? null : _cancelRequest,
            child: const Text('Withdraw request'),
          ),
        if (!_loading && !requested)
          ElevatedButton(
            key: const Key('delete-account-request'),
            style: ElevatedButton.styleFrom(
              backgroundColor: p.danger,
              foregroundColor: p.onPrimary,
            ),
            onPressed: _busy || !confirmed ? null : _request,
            child: const Text('Request deletion'),
          ),
      ],
    );
  }
}
