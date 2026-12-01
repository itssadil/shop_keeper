import 'dart:math';

import 'package:flutter/material.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:url_launcher/url_launcher.dart';

/// Delivers a confirmation code to a member's phone or email.
abstract class MemberCodeSender {
  /// Sends [code] to [address]. Returns null when sent, or a reason.
  Future<String?> send(MemberChannel channel, String address, String code);
}

/// Sends codes through this device's own messaging and email apps: the
/// message opens ready to send (SMS to the phone number, or an email), and
/// the staff member taps Send. Works without any paid SMS/email service;
/// a store with one can plug in another [MemberCodeSender].
class DeviceAppCodeSender implements MemberCodeSender {
  const DeviceAppCodeSender();

  @override
  Future<String?> send(
    MemberChannel channel,
    String address,
    String code,
  ) async {
    final String store = StoreProfileState.current.name.trim().isEmpty
        ? 'Shopkeeper'
        : StoreProfileState.current.name.trim();
    final String text =
        '$store membership code: $code. Show or tell this code at the '
        'till to confirm your membership card.';
    final Uri uri = channel == MemberChannel.phone
        ? Uri(
            scheme: 'sms',
            path: Membership.normalisePhone(address),
            queryParameters: {'body': text},
          )
        : Uri(
            scheme: 'mailto',
            path: address.trim(),
            query: _encodeQuery({
              'subject': '$store membership code',
              'body': text,
            }),
          );
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        return null;
      }
    } catch (_) {}
    return channel == MemberChannel.phone
        ? 'No messaging app could send a text from this device. Try email.'
        : 'No email app could send the code from this device. Try phone.';
  }

  // mailto needs %20 for spaces (Uri.queryParameters would give "+").
  static String _encodeQuery(Map<String, String> params) => params.entries
      .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
      .join('&');
}

/// Confirmation codes: 6 digits, valid for 10 minutes, 5 tries.
class MemberCodes {
  MemberCodes._();

  /// How codes are delivered (replaceable in tests or by a store service).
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

/// Asks which way the code should go. With a single way available it is
/// used straight away (null when cancelled).
Future<MemberChannel?> chooseMemberChannel(
  BuildContext context,
  Map member, {
  String title = 'Send the confirmation code',
  bool alwaysAsk = false,
}) async {
  final List<MemberChannel> ways = Membership.channelsOf(member);
  if (ways.isEmpty) return null;
  if (ways.length == 1 && !alwaysAsk) return ways.single;
  return showDialog<MemberChannel>(
    context: context,
    builder: (context) => SimpleDialog(
      key: const Key('member-channel-chooser'),
      title: Text(title),
      children: [
        for (final MemberChannel c in MemberChannel.values)
          if (ways.contains(c))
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

  String get _address => Membership.addressOf(widget.member, widget.channel);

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
    setState(() {
      _sending = true;
      _error = null;
    });
    final String code = MemberCodes.newCode();
    final String? problem = await MemberCodes.sender.send(
      widget.channel,
      _address,
      code,
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (problem == null) {
        _pending = PendingCode(code);
        _code.clear();
      } else {
        _error = problem;
      }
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
    final String where = Membership.mask(_address, widget.channel);
    return AlertDialog(
      key: const Key('member-code-dialog'),
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _sending
                ? 'Sending a code to $where…'
                : _pending == null
                ? 'The code could not be sent to $where.'
                : widget.channel == MemberChannel.phone
                ? 'A 6-digit code was sent by text to $where.'
                : 'A 6-digit code was sent by email to $where.',
            style: TextStyle(color: p.textMuted),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('member-code-field'),
            controller: _code,
            enabled: _pending != null,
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
          onPressed: _pending == null ? null : _confirm,
          child: const Text('Confirm'),
        ),
      ],
    );
  }
}
