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

part 'dialogs/verify_code_dialog.dart';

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
