import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  /// Opens [uri] straight away. `canLaunchUrl` is deliberately not asked
  /// first: on Android 11+, Windows and the web it can answer false even
  /// when an app (or the system chooser) would open the link. The result
  /// of `launchUrl` itself tells whether it worked.
  static Future<bool> openLink(Uri uri) async {
    try {
      return await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
        // In a browser, hand the link to the mail/SMS handler from this
        // tab, so no empty tab is left behind.
        webOnlyWindowName: kIsWeb ? '_self' : null,
      );
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _launch(Uri uri) => openLink(uri);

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
              title: Text(
                c == MemberChannel.phone ? 'Send via SMS' : 'Send via Email',
              ),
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

/// The code dialog. Besides opening the SMS / email app, it always shows
/// the link it opened (tap to open again, or copy it) and the full message
/// with the code (copy it into WhatsApp, another phone, … or read it out),
/// so a device without a messaging or mail app still works.
class _VerifyCodeDialogState extends State<_VerifyCodeDialog> {
  final TextEditingController _code = TextEditingController();
  late MemberChannel _channel = widget.channel;
  PendingCode? _pending;
  String? _error;
  bool _sending = false;
  String _status = '';
  bool _failed = false;

  /// What was copied last ('Link' / 'Message'), shown on its button for a
  /// moment: a snackbar would be hidden behind the dialog.
  String? _copied;
  Timer? _copiedTimer;
  Uri? _link;
  String _message = '';

  bool get _phone => _channel == MemberChannel.phone;
  String get _address => Membership.addressOf(widget.member, _channel);
  String get _where => Membership.mask(_address, _channel);

  @override
  void initState() {
    super.initState();
    _send(widget.channel);
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _code.dispose();
    super.dispose();
  }

  /// A new code by [channel]: the app opens, and the link and message show.
  Future<void> _send(MemberChannel channel) async {
    final String code = MemberCodes.newCode();
    setState(() {
      _channel = channel;
      _sending = true;
      _error = null;
      _failed = false;
      _pending = PendingCode(code);
      _code.clear();
      _message = DeviceAppCodeSender.messageText(code);
      _link = _address.isEmpty
          ? null
          : DeviceAppCodeSender.linkFor(channel, _address, code);
      _status = _phone
          ? 'Opening a text to $_where…'
          : 'Opening an email to $_where…';
    });
    final String? problem = await MemberCodes.sender.send(
      channel,
      _address,
      code,
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      _failed = problem != null;
      _status = problem != null
          ? '$problem Send the message below another way, or read the '
                'code to the customer.'
          : (_phone
                ? 'A text to $_where is ready in the messaging app: tap '
                      'Send there.'
                : 'An email to $_where is ready in the email app: tap '
                      'Send there.');
    });
  }

  /// Copies [text] and says so on the button straight away (some devices
  /// are slow to answer the clipboard call); a failure undoes that.
  Future<void> _copy(String text, String what) async {
    _copiedTimer?.cancel();
    setState(() => _copied = what);
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = null);
    });
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      if (mounted && _copied == what) setState(() => _copied = null);
    }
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
    final List<MemberChannel> ways = Membership.channelsOf(widget.member);
    final Uri? link = _link;
    return AlertDialog(
      key: const Key('member-code-dialog'),
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Send (or send again / switch) by SMS or email.
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final MemberChannel c in ways)
                    (c == _channel ? FilledButton.icon : OutlinedButton.icon)(
                      key: Key('send-via-${c.name}'),
                      onPressed: _sending ? null : () => _send(c),
                      icon: Icon(
                        c == MemberChannel.phone
                            ? Icons.sms_rounded
                            : Icons.email_rounded,
                        size: 18,
                      ),
                      label: Text(
                        c == MemberChannel.phone
                            ? 'Send via SMS'
                            : 'Send via Email',
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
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
                                : Icons.check_circle_outline_rounded,
                            size: 18,
                            color: _failed ? p.danger : p.success,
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
              if (link != null) ...[
                const SizedBox(height: 10),
                Text(
                  _phone ? 'SMS link' : 'Email link',
                  style: TextStyle(fontSize: 11, color: p.textMuted),
                ),
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        key: const Key('member-code-link'),
                        onTap: () => MemberCodes.sender is DeviceAppCodeSender
                            ? (MemberCodes.sender as DeviceAppCodeSender)
                                  .launch(link)
                            : DeviceAppCodeSender.openLink(link),
                        child: Text(
                          link.toString(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: p.primary,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                    ),
                    TextButton.icon(
                      key: const Key('copy-link'),
                      onPressed: () => _copy(link.toString(), 'Link'),
                      icon: Icon(
                        _copied == 'Link'
                            ? Icons.check_rounded
                            : Icons.link_rounded,
                        size: 16,
                      ),
                      label: Text(
                        _copied == 'Link' ? 'Link copied' : 'Copy Link',
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              // The whole message, code included: read it out or paste it
              // into WhatsApp / SMS / email on any device.
              Container(
                key: const Key('member-code-message'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: p.surfaceAlt,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: p.border),
                ),
                child: SelectableText(
                  _message,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    color: p.textPrimary,
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: const Key('copy-message'),
                  onPressed: () => _copy(_message, 'Message'),
                  icon: Icon(
                    _copied == 'Message'
                        ? Icons.check_rounded
                        : Icons.copy_rounded,
                    size: 16,
                  ),
                  label: Text(
                    _copied == 'Message' ? 'Message copied' : 'Copy Message',
                  ),
                ),
              ),
              const SizedBox(height: 4),
              TextField(
                key: const Key('member-code-field'),
                controller: _code,
                enabled: _pending != null && !_sending,
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: const InputDecoration(
                  labelText: 'Code received',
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
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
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
