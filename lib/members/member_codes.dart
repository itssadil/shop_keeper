import 'dart:async';
import 'dart:math';

import 'package:barcode_widget/barcode_widget.dart';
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
        // %20 for spaces: some SMS apps show "+" literally.
        query: 'body=${Uri.encodeComponent(text)}',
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

  /// The phone number as WhatsApp wants it: digits only, no `+`.
  static String whatsAppDigits(String phone) =>
      Membership.normalisePhone(phone).replaceAll(RegExp(r'[^0-9]'), '');

  /// A WhatsApp chat to [phone] with the message filled in
  /// (`https://api.whatsapp.com/send?phone=…&text=…`). Staff still tap
  /// Send in WhatsApp.
  static Uri whatsAppLinkFor(String phone, String code, {String? store}) =>
      Uri.parse(
        'https://api.whatsapp.com/send'
        '?phone=${whatsAppDigits(phone)}'
        '&text=${Uri.encodeComponent(messageText(code, store: store))}',
      );

  /// What the QR code holds: `SMSTO:<number>:<message>`. Android and iOS
  /// cameras open the messaging app with the number and message filled in.
  static String qrPayload(String phone, String code, {String? store}) =>
      'SMSTO:${Membership.normalisePhone(phone)}:'
      '${messageText(code, store: store)}';

  /// Google Messages for web: sends texts through a paired Android phone.
  static final Uri googleMessagesWeb = Uri.parse(
    'https://messages.google.com/web',
  );

  /// Windows and the web often have no `sms:` handler (Phone Link not set
  /// up): there a failed text falls back to Google Messages for web.
  static bool get usesWebSmsFallback =>
      onWeb || defaultTargetPlatform == TargetPlatform.windows;

  /// Running in a browser ([debugOnWeb] stands in for it in tests).
  static bool get onWeb => debugOnWeb ?? kIsWeb;

  /// The QR code option and fallback: everywhere but Android, where the
  /// device itself is the phone that sends the text.
  static bool get showsQr =>
      onWeb || defaultTargetPlatform != TargetPlatform.android;

  /// Pretends to run (or not) in a browser, for tests.
  @visibleForTesting
  static bool? debugOnWeb;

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

/// How a confirmation code reaches the member.
enum CodeDelivery {
  /// A text from this device's messaging app (`sms:`).
  sms(MemberChannel.phone),

  /// A WhatsApp chat (`https://api.whatsapp.com/send?phone=…&text=…`).
  whatsApp(MemberChannel.phone),

  /// An email from this device's mail app (`mailto:`).
  email(MemberChannel.email),

  /// A QR code to scan with a phone, which then sends the text itself.
  qr(MemberChannel.phone);

  const CodeDelivery(this.channel);

  /// The contact the code goes to (and the member is verified by).
  final MemberChannel channel;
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

/// Asks how the code should go. With a phone number: Send via SMS (with a
/// "Send via WhatsApp" checkbox under it) and QR Code (Scan with Phone);
/// with an email: Send via Email. An email-only member skips the question.
/// Null when cancelled or when the member has neither.
Future<CodeDelivery?> chooseCodeDelivery(
  BuildContext context,
  Map member, {
  String title = 'Send the confirmation code',
}) async {
  final List<MemberChannel> ways = Membership.channelsOf(member);
  if (ways.isEmpty) return null;
  if (!ways.contains(MemberChannel.phone)) return CodeDelivery.email;
  bool whatsApp = false;
  final String phone = Membership.mask(
    Membership.addressOf(member, MemberChannel.phone),
    MemberChannel.phone,
  );
  return showDialog<CodeDelivery>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => SimpleDialog(
        key: const Key('member-channel-chooser'),
        title: Text(title),
        children: [
          SimpleDialogOption(
            key: const Key('channel-phone'),
            onPressed: () =>
                Navigator.of(context)
                    .pop(whatsApp ? CodeDelivery.whatsApp : CodeDelivery.sms),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.sms_rounded),
              title: const Text('Send via SMS'),
              subtitle: Text(whatsApp ? '$phone · by WhatsApp' : phone),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 40, right: 16),
            child: CheckboxListTile(
              key: const Key('channel-whatsapp-checkbox'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: whatsApp,
              onChanged: (v) => setState(() => whatsApp = v ?? false),
              title: const Text('Send via WhatsApp'),
            ),
          ),
          if (ways.contains(MemberChannel.email))
            SimpleDialogOption(
              key: const Key('channel-email'),
              onPressed: () => Navigator.of(context).pop(CodeDelivery.email),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.email_rounded),
                title: const Text('Send via Email'),
                subtitle: Text(
                  Membership.mask(
                    Membership.addressOf(member, MemberChannel.email),
                    MemberChannel.email,
                  ),
                ),
              ),
            ),
          if (DeviceAppCodeSender.showsQr)
            SimpleDialogOption(
              key: const Key('channel-qr'),
              onPressed: () => Navigator.of(context).pop(CodeDelivery.qr),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.qr_code_2_rounded),
                title: const Text('QR Code (Scan with Phone)'),
                subtitle: Text('A text to $phone, sent from a phone'),
              ),
            ),
        ],
      ),
    ),
  );
}

/// Sends a code to [member] by [delivery] and asks for it. True once the
/// right code was typed in; false when cancelled.
Future<bool> verifyMemberCode(
  BuildContext context,
  Map member,
  CodeDelivery delivery, {
  String title = 'Verify Member',
  String intro =
      'Send a 6-digit code to the member, then enter the code they '
      'received.',
  String confirmLabel = 'Confirm & Activate',
}) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _VerifyCodeDialog(
      member: member,
      delivery: delivery,
      title: title,
      intro: intro,
      confirmLabel: confirmLabel,
    ),
  );
  return ok == true;
}

class _VerifyCodeDialog extends StatefulWidget {
  const _VerifyCodeDialog({
    required this.member,
    required this.delivery,
    required this.title,
    required this.intro,
    required this.confirmLabel,
  });

  final Map member;
  final CodeDelivery delivery;
  final String title;

  /// One line under the title saying what this step is for.
  final String intro;

  /// The main button ("Confirm & Activate").
  final String confirmLabel;

  @override
  State<_VerifyCodeDialog> createState() => _VerifyCodeDialogState();
}

/// The code dialog. Besides opening the SMS / WhatsApp / email app (or
/// showing a QR code), it always shows the link (tap to open again, or copy
/// it) and the full message with the code (copy it, or read it out), so a
/// device without a messaging or mail app still works. On Windows and the
/// web a text that cannot open falls back to Google Messages for web.
class _VerifyCodeDialogState extends State<_VerifyCodeDialog> {
  final TextEditingController _code = TextEditingController();
  late CodeDelivery _delivery = _usable(widget.delivery);
  late bool _whatsApp = widget.delivery == CodeDelivery.whatsApp;
  PendingCode? _pending;
  String? _error;
  bool _sending = false;
  String _status = '';
  bool _failed = false;

  /// The QR code is on screen (chosen, or after the Google Messages
  /// fallback).
  bool _showQr = false;

  /// What was copied last ('Link' / 'Message'), shown on its button for a
  /// moment: a snackbar would be hidden behind the dialog.
  String? _copied;
  Timer? _copiedTimer;
  Uri? _link;
  String _message = '';

  /// Message & link details unfolded: as chosen, else only when nothing
  /// could be opened.
  bool? _details;
  bool get _showDetails => _details ?? _failed;

  MemberChannel get _channel => _delivery.channel;
  bool get _phone => _channel == MemberChannel.phone;
  String get _address => Membership.addressOf(widget.member, _channel);
  String get _where => Membership.mask(_address, _channel);
  String get _phoneAddress =>
      Membership.addressOf(widget.member, MemberChannel.phone);

  @override
  void initState() {
    super.initState();
    _send(_delivery);
  }

  /// No QR code on Android: a text from this device instead.
  static CodeDelivery _usable(CodeDelivery d) =>
      d == CodeDelivery.qr && !DeviceAppCodeSender.showsQr
      ? CodeDelivery.sms
      : d;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _code.dispose();
    super.dispose();
  }

  /// Opens [uri] the way codes are sent (replaceable in tests).
  Future<bool> _open(Uri uri) async {
    final MemberCodeSender sender = MemberCodes.sender;
    try {
      return sender is DeviceAppCodeSender
          ? await sender.launch(uri)
          : await DeviceAppCodeSender.openLink(uri);
    } catch (_) {
      return false;
    }
  }

  Uri? _linkFor(CodeDelivery d, String code) {
    if (_address.isEmpty) return null;
    return switch (d) {
      CodeDelivery.whatsApp => DeviceAppCodeSender.whatsAppLinkFor(
        _address,
        code,
      ),
      CodeDelivery.email => DeviceAppCodeSender.linkFor(
        MemberChannel.email,
        _address,
        code,
      ),
      _ => DeviceAppCodeSender.linkFor(MemberChannel.phone, _address, code),
    };
  }

  /// A new code by [d]: the app opens (or the QR shows), and the link and
  /// message show.
  Future<void> _send(CodeDelivery want) async {
    final CodeDelivery d = _usable(want);
    final String code = MemberCodes.newCode();
    setState(() {
      _delivery = d;
      _sending = d != CodeDelivery.qr;
      _error = null;
      _failed = false;
      _showQr = d == CodeDelivery.qr;
      _pending = PendingCode(code);
      _code.clear();
      _message = DeviceAppCodeSender.messageText(code);
      _link = _linkFor(d, code);
      _status = switch (d) {
        CodeDelivery.sms => 'Opening a text to $_where…',
        CodeDelivery.whatsApp => 'Opening WhatsApp to $_where…',
        CodeDelivery.email => 'Opening an email to $_where…',
        CodeDelivery.qr =>
          'Scan the QR code with a phone camera: it opens a text to '
              '$_where with the code filled in. Tap Send on that phone.',
      };
    });
    if (d == CodeDelivery.qr) return;

    if (d == CodeDelivery.whatsApp) {
      final Uri? link = _link;
      final bool opened = link != null && await _open(link);
      if (!mounted) return;
      final bool local =
          !_phoneAddress.trim().startsWith('+') &&
          !_phoneAddress.trim().startsWith('00');
      setState(() {
        _sending = false;
        _failed = !opened;
        _status = opened
            ? 'WhatsApp is open with a chat to $_where and the message '
                  'filled in: tap Send there.'
                  '${local ? ' (WhatsApp needs the number with its country code.)' : ''}'
            : 'WhatsApp could not be opened on this device. Copy the link '
                  'or the message below, or read the code to the customer.';
      });
      return;
    }

    final String? problem = await MemberCodes.sender.send(
      d.channel,
      _address,
      code,
    );
    if (!mounted) return;
    if (problem != null &&
        d == CodeDelivery.sms &&
        DeviceAppCodeSender.usesWebSmsFallback) {
      await _googleMessages(fallback: true);
      return;
    }
    // A browser, or Windows with a browser as the sms: handler, reports
    // the link as opened even when no text app took it, so there the QR
    // code is shown as well.
    if (problem == null &&
        d == CodeDelivery.sms &&
        DeviceAppCodeSender.usesWebSmsFallback) {
      setState(() {
        _sending = false;
        _showQr = DeviceAppCodeSender.showsQr;
        _status =
            'If a text app opened, tap Send there. Nothing opened? Scan the '
            'QR code with a phone to text $_where, or use Google Messages.';
      });
      return;
    }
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

  /// Google Messages for web, with the message copied to paste there and
  /// the QR code shown to send from a phone instead. Used when Phone Link /
  /// `sms:` is not available on Windows or the web, or when chosen.
  Future<void> _googleMessages({bool fallback = false}) async {
    unawaited(_copy(_message, 'Message'));
    final bool opened = await _open(DeviceAppCodeSender.googleMessagesWeb);
    if (!mounted) return;
    setState(() {
      _sending = false;
      _showQr = DeviceAppCodeSender.showsQr;
      _failed = !opened;
      final String why = fallback
          ? 'No SMS app (Phone Link) is set up on this device. '
          : '';
      _status = opened
          ? '${why}Google Messages for web is open and the message is '
                'copied: start a chat to $_where, paste and send. Or scan '
                'the QR code with a phone.'
          : '${why}Google Messages could not be opened. The message is '
                'copied: send it another way, or scan the QR code with a '
                'phone.';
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

  Widget _sendButton({
    required String key,
    required bool selected,
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
  }) => (selected ? FilledButton.icon : OutlinedButton.icon)(
    key: Key(key),
    onPressed: _sending ? null : onPressed,
    icon: Icon(icon, size: 18),
    label: Text(label),
  );

  /// Small grey heading over a section of the dialog.
  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.8,
        color: context.pal.textMuted,
      ),
    ),
  );

  /// Who the code is for: name, card number and where the code goes.
  Widget _summary() {
    final p = context.pal;
    final String name = widget.member['name']?.toString().trim() ?? '';
    final String card = widget.member['barcode']?.toString() ?? '';
    return Container(
      key: const Key('member-code-summary'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: p.primary.withValues(alpha: 0.12),
            child: Text(
              name.isEmpty ? '?' : name.characters.first.toUpperCase(),
              style: TextStyle(color: p.primary, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  key: const Key('member-code-name'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    color: p.textPrimary,
                  ),
                ),
                if (card.isNotEmpty)
                  Text(
                    'Card $card',
                    key: const Key('member-code-card'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Icon(
                      _phone ? Icons.phone_iphone_rounded : Icons.email_rounded,
                      size: 14,
                      color: p.textMuted,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        _where,
                        key: const Key('member-code-destination'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: p.textPrimary),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The message (code included) and the link, folded away unless asked
  /// for (or nothing could be opened); Copy Message is always in reach.
  /// "Copy Message" / "Copy Link" ("Message copied" for a moment); just
  /// the icon when the dialog is [narrow] (small phones).
  Widget _copyButton({
    required String key,
    required String what,
    required String text,
    required IconData icon,
    required bool narrow,
  }) {
    final bool done = _copied == what;
    final Icon shown = Icon(done ? Icons.check_rounded : icon, size: 16);
    final String label = done ? '$what copied' : 'Copy $what';
    if (narrow) {
      return IconButton(
        key: Key(key),
        tooltip: label,
        onPressed: () => _copy(text, what),
        icon: shown,
      );
    }
    return TextButton.icon(
      key: Key(key),
      onPressed: () => _copy(text, what),
      icon: shown,
      label: Text(label),
    );
  }

  Widget _detailsBox(Uri? link) => LayoutBuilder(
    builder: (context, box) =>
        _detailsContent(link, narrow: box.maxWidth < 300),
  );

  Widget _detailsContent(Uri? link, {required bool narrow}) {
    final p = context.pal;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  key: const Key('member-code-details'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setState(() => _details = !_showDetails),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                    child: Row(
                      children: [
                        Icon(
                          _showDetails
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 20,
                          color: p.textMuted,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            _showDetails ? 'Hide message' : 'Message & link',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              _copyButton(
                key: 'copy-message',
                what: 'Message',
                text: _message,
                icon: Icons.copy_rounded,
                narrow: narrow,
              ),
              const SizedBox(width: 4),
            ],
          ),
          if (_showDetails) ...[
            Divider(height: 1, color: p.border),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The whole message, code included: read it out or paste
                  // it into WhatsApp / SMS / email on any device.
                  Container(
                    key: const Key('member-code-message'),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: p.surfaceAlt,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SelectableText(
                      _message,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.35,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                  if (link != null) ...[
                    const SizedBox(height: 10),
                    Text(switch (_delivery) {
                      CodeDelivery.whatsApp => 'WhatsApp link',
                      CodeDelivery.email => 'Email link',
                      _ => 'SMS link',
                    }, style: TextStyle(fontSize: 11, color: p.textMuted)),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            key: const Key('member-code-link'),
                            onTap: () => _open(link),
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
                        _copyButton(
                          key: 'copy-link',
                          what: 'Link',
                          text: link.toString(),
                          icon: Icons.link_rounded,
                          narrow: narrow,
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final Color statusColor = _failed ? p.danger : p.textMuted;
    final List<MemberChannel> ways = Membership.channelsOf(widget.member);
    final bool hasPhone = ways.contains(MemberChannel.phone);
    final Uri? link = _link;
    final String? qr = _phoneAddress.trim().isEmpty || _pending == null
        ? null
        : DeviceAppCodeSender.qrPayload(_phoneAddress, _pending!.code);
    return AlertDialog(
      key: const Key('member-code-dialog'),
      // 420 px of content at most, however long the texts inside.
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 468),
      titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
      actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
      title: Text(widget.title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.intro,
                  key: const Key('member-code-intro'),
                  style: TextStyle(fontSize: 13, color: p.textMuted),
                ),
                const SizedBox(height: 12),
                _summary(),
                const SizedBox(height: 16),

                // 1. Send the code (again, or another way).
                _heading('Send the code'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.start,
                  children: [
                    // Send via SMS, with the WhatsApp box right under it.
                    if (hasPhone)
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _sendButton(
                            key: 'send-via-phone',
                            selected:
                                _delivery == CodeDelivery.sms ||
                                _delivery == CodeDelivery.whatsApp,
                            icon: Icons.sms_rounded,
                            label: 'Send via SMS',
                            onPressed: () => _send(
                              _whatsApp
                                  ? CodeDelivery.whatsApp
                                  : CodeDelivery.sms,
                            ),
                          ),
                          InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: _sending
                                ? null
                                : () => setState(() => _whatsApp = !_whatsApp),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Checkbox(
                                  key: const Key('whatsapp-toggle'),
                                  value: _whatsApp,
                                  visualDensity: VisualDensity.compact,
                                  onChanged: _sending
                                      ? null
                                      : (v) => setState(
                                          () => _whatsApp = v ?? false,
                                        ),
                                ),
                                Text(
                                  'Send via WhatsApp',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: p.textPrimary,
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                            ),
                          ),
                        ],
                      ),
                    if (ways.contains(MemberChannel.email))
                      _sendButton(
                        key: 'send-via-email',
                        selected: _delivery == CodeDelivery.email,
                        icon: Icons.email_rounded,
                        label: 'Send via Email',
                        onPressed: () => _send(CodeDelivery.email),
                      ),
                    if (hasPhone && DeviceAppCodeSender.showsQr)
                      _sendButton(
                        key: 'send-via-qr',
                        selected: _delivery == CodeDelivery.qr,
                        icon: Icons.qr_code_2_rounded,
                        label: 'QR Code',
                        onPressed: () => _send(CodeDelivery.qr),
                      ),
                  ],
                ),
                // Windows / web: text from Google Messages for web.
                if (hasPhone && DeviceAppCodeSender.usesWebSmsFallback)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const Key('open-google-messages'),
                      onPressed: _sending || !_phone
                          ? null
                          : () => _googleMessages(),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: const Text('No text app? Use Google Messages'),
                    ),
                  ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: (_failed ? p.danger : p.primary).withValues(
                      alpha: 0.06,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1, right: 8),
                        child: _sending
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(
                                _failed
                                    ? Icons.error_outline_rounded
                                    : (_delivery == CodeDelivery.qr
                                          ? Icons.qr_code_scanner_rounded
                                          : Icons.check_circle_outline_rounded),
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
                ),
                if (_showQr && qr != null && DeviceAppCodeSender.showsQr) ...[
                  const SizedBox(height: 12),
                  Center(
                    // White quiet zone round the code so cameras find it.
                    child: Container(
                      key: const Key('member-code-qr'),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: p.border),
                      ),
                      child: BarcodeWidget(
                        barcode: Barcode.qrCode(),
                        data: qr,
                        width: 180,
                        height: 180,
                        color: Colors.black,
                        backgroundColor: Colors.white,
                        drawText: false,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Scan with an Android or iPhone camera to text the code '
                    'from that phone.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: p.textMuted),
                  ),
                ],
                const SizedBox(height: 10),
                _detailsBox(link),
                const SizedBox(height: 16),

                // 2. Type the code the member received.
                _heading('Enter the code'),
                TextField(
                  key: const Key('member-code-field'),
                  controller: _code,
                  enabled: _pending != null && !_sending,
                  // Not for the QR code: a phone keyboard would cover it.
                  autofocus: _delivery != CodeDelivery.qr,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  maxLength: 6,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 8,
                    color: p.textPrimary,
                  ),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  decoration: InputDecoration(
                    labelText: '6-digit code',
                    hintText: '000000',
                    hintStyle: TextStyle(
                      fontSize: 24,
                      letterSpacing: 8,
                      color: p.textMuted.withValues(alpha: 0.4),
                    ),
                    floatingLabelBehavior: FloatingLabelBehavior.always,
                    counterText: '',
                    border: const OutlineInputBorder(),
                    error: _error == null
                        ? null
                        : Text(
                            _error!,
                            key: const Key('member-code-error'),
                            style: TextStyle(color: p.danger, fontSize: 12),
                          ),
                  ),
                  onSubmitted: (_) => _confirm(),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('member-code-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('member-code-confirm'),
          onPressed: _pending == null || _sending ? null : _confirm,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
