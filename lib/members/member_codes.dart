import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:url_launcher/url_launcher.dart';

/// Hands a confirmation code to the member's phone or email.
abstract class MemberCodeSender {
  /// Sends [code] to [address] on [channel]. Returns null when the message
  /// was handed over, or a reason it could not be.
  Future<String?> send(MemberChannel channel, String address, String code);
}

/// Sends codes with this device's own apps through `url_launcher`: an SMS
/// (`sms:`) or an email (`mailto:`) opens with the code filled in, and the
/// staff member taps Send. No paid SMS or email service is needed.
class DeviceAppCodeSender implements MemberCodeSender {
  const DeviceAppCodeSender({this.launch = _launch});

  /// Opens a link (replaceable in tests).
  final Future<bool> Function(Uri uri) launch;

  static Future<bool> _launch(Uri uri) => launchUrl(
    uri,
    // In a browser, open the mail/SMS handler in the same tab, so no empty
    // tab is left behind.
    mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
    webOnlyWindowName: kIsWeb ? '_self' : null,
  );

  static String storeName() {
    final String n = StoreProfileState.current.name.trim();
    return n.isEmpty ? 'Shopkeeper' : n;
  }

  /// The message text (also used by tests).
  static String messageText(String code, {String? store}) =>
      '${store ?? storeName()} membership code: $code. Tell this code at the '
      'till to confirm your membership card. It is valid for 10 minutes.';

  /// The link that opens the message for [channel] (also used by tests).
  static Uri linkFor(
    MemberChannel channel,
    String address,
    String code, {
    String? store,
  }) {
    final String text = messageText(code, store: store);
    if (channel == MemberChannel.phone) {
      return Uri(
        scheme: 'sms',
        path: Membership.normalisePhone(address),
        queryParameters: {'body': text},
      );
    }
    return Uri(
      scheme: 'mailto',
      path: address.trim(),
      // mailto needs %20 for spaces (queryParameters would give "+").
      query: [
        'subject=${Uri.encodeComponent('${store ?? storeName()} membership code')}',
        'body=${Uri.encodeComponent(text)}',
      ].join('&'),
    );
  }

  @override
  Future<String?> send(
    MemberChannel channel,
    String address,
    String code,
  ) async {
    if (address.trim().isEmpty) {
      return channel == MemberChannel.phone
          ? 'This member has no phone number.'
          : 'This member has no email address.';
    }
    try {
      if (await launch(linkFor(channel, address, code))) return null;
    } catch (_) {}
    return channel == MemberChannel.phone
        ? 'No messaging app could send a text from this device.'
        : 'No email app could send the code from this device.';
  }
}

/// Confirmation codes: 6 digits, valid for 10 minutes, 5 tries.
class MemberCodes {
  MemberCodes._();

  /// How codes are sent (replaceable in tests).
  static MemberCodeSender sender = const DeviceAppCodeSender();

  /// Random source (replaceable in tests).
  static Random random = Random.secure();

  static const Duration validFor = Duration(minutes: 10);
  static const int maxAttempts = 5;

  static String newCode() =>
      List<String>.generate(6, (_) => '${random.nextInt(10)}').join();
}

/// One code waiting to be typed in.
class PendingCode {
  PendingCode(this.code, {DateTime? sentAt})
    : sentAt = sentAt ?? DateTime.now();

  final String code;
  final DateTime sentAt;
  int attempts = 0;

  bool get expired => DateTime.now().difference(sentAt) > MemberCodes.validFor;
  bool get locked => attempts >= MemberCodes.maxAttempts;

  /// Checks [typed]. Returns null when it matches, or what went wrong.
  String? check(String typed) {
    if (expired) return 'This code has expired. Send a new one.';
    if (locked) return 'Too many wrong codes. Send a new one.';
    attempts++;
    if (typed.trim() == code) return null;
    final int left = MemberCodes.maxAttempts - attempts;
    return left <= 0
        ? 'Too many wrong codes. Send a new one.'
        : 'That code is not right ($left ${left == 1 ? 'try' : 'tries'} left).';
  }
}

/// Asks which way the code should go when the member has both a phone and
/// an email; with one way it is used straight away. Null when cancelled or
/// when the member has neither.
Future<MemberChannel?> chooseMemberChannel(
  BuildContext context,
  Map member, {
  String title = 'Send the confirmation code',
}) async {
  final List<MemberChannel> ways = Membership.channelsOf(member);
  if (ways.isEmpty) return null;
  if (ways.length == 1) return ways.single;
  return showDialog<MemberChannel>(
    context: context,
    builder: (context) => SimpleDialog(
      key: const Key('member-channel-chooser'),
      title: Text(title),
      children: [
        for (final MemberChannel c in ways)
          SimpleDialogOption(
            key: Key('channel-${c.name}'),
            onPressed: () => Navigator.of(context).pop(c),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                c == MemberChannel.phone
                    ? Icons.sms_rounded
                    : Icons.email_rounded,
              ),
              title: Text(c == MemberChannel.phone ? 'Phone (text)' : 'Email'),
              subtitle: Text(
                Membership.mask(Membership.addressOf(member, c), c),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Sends a code to [member] by [channel] and asks for it. True once the
/// right code was typed in; false when cancelled.
Future<bool> verifyMemberCode(
  BuildContext context,
  Map member,
  MemberChannel channel, {
  String title = 'Enter the confirmation code',
}) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        _VerifyCodeDialog(member: member, channel: channel, title: title),
  );
  return ok == true;
}

class _VerifyCodeDialog extends StatefulWidget {
  const _VerifyCodeDialog({
    required this.member,
    required this.channel,
    required this.title,
  });

  final Map member;
  final MemberChannel channel;
  final String title;

  @override
  State<_VerifyCodeDialog> createState() => _VerifyCodeDialogState();
}

class _VerifyCodeDialogState extends State<_VerifyCodeDialog> {
  final TextEditingController _code = TextEditingController();
  PendingCode? _pending;
  String? _error;
  bool _sending = false;
  String _status = '';
  bool _failed = false;

  /// The fallback: show the code here so staff can pass it on.
  bool _showCode = false;

  bool get _phone => widget.channel == MemberChannel.phone;
  String get _address => Membership.addressOf(widget.member, widget.channel);
  String get _where => Membership.mask(_address, widget.channel);

  @override
  void initState() {
    super.initState();
    _send();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final String code = MemberCodes.newCode();
    setState(() {
      _sending = true;
      _error = null;
      _failed = false;
      _showCode = false;
      _pending = PendingCode(code);
      _code.clear();
      _status = _phone
          ? 'Opening a text to $_where…'
          : 'Opening an email to $_where…';
    });
    final String? problem = await MemberCodes.sender.send(
      widget.channel,
      _address,
      code,
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      _failed = problem != null;
      _status =
          problem ??
          (_phone
              ? 'A text with a 6-digit code to $_where is ready in the '
                    'messaging app: tap Send there.'
              : 'An email with a 6-digit code to $_where is ready in the '
                    'email app: tap Send there.');
    });
  }

  void _confirm() {
    final PendingCode? pending = _pending;
    if (pending == null) return;
    final String? problem = pending.check(_code.text);
    if (problem == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = problem);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final Color statusColor = _failed ? p.danger : p.textMuted;
    return AlertDialog(
      key: const Key('member-code-dialog'),
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1, right: 8),
                  child: _sending
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          _failed
                              ? Icons.error_outline_rounded
                              : (_phone
                                    ? Icons.sms_rounded
                                    : Icons.email_rounded),
                          size: 18,
                          color: statusColor,
                        ),
                ),
                Expanded(
                  child: Text(
                    _status,
                    key: const Key('member-code-status'),
                    style: TextStyle(color: statusColor, fontSize: 13),
                  ),
                ),
              ],
            ),
            // Always available: when the message can't be sent from this
            // device (or the customer is standing at the till), staff can
            // read the code out instead.
            if (!_sending) ...[
              const SizedBox(height: 8),
              if (_showCode)
                Text(
                  'Code: ${_pending?.code ?? ''}',
                  key: const Key('member-code-shown'),
                  style: TextStyle(
                    fontSize: 22,
                    letterSpacing: 4,
                    fontWeight: FontWeight.w800,
                    color: p.textPrimary,
                  ),
                )
              else
                TextButton.icon(
                  key: const Key('member-code-fallback'),
                  onPressed: () => setState(() => _showCode = true),
                  icon: const Icon(Icons.visibility_rounded, size: 18),
                  label: const Text('Show code on this screen'),
                ),
            ],
            const SizedBox(height: 12),
            TextField(
              key: const Key('member-code-field'),
              controller: _code,
              enabled: _pending != null && !_sending,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              decoration: const InputDecoration(
                labelText: 'Confirmation code',
                counterText: '',
              ),
              onSubmitted: (_) => _confirm(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                key: const Key('member-code-error'),
                style: TextStyle(color: p.danger, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _sending ? null : _send,
          child: const Text('Send again'),
        ),
        ElevatedButton(
          key: const Key('member-code-confirm'),
          onPressed: _pending == null || _sending ? null : _confirm,
          child: const Text('Confirm'),
        ),
      ],
    );
  }
}
