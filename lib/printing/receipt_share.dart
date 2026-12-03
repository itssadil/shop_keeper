import 'package:flutter/material.dart';
import 'package:shopkeeper/members/member_codes.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// Where a digital receipt is sent.
enum ReceiptChannel { whatsapp, sms, email }

/// Digital receipts: the receipt as text, opened in WhatsApp, the SMS app or
/// the mail app (url_launcher) with the member's phone / email filled in.
/// Staff check it and tap Send; nothing is sent by the app itself.
class ReceiptShare {
  ReceiptShare._();

  /// Opens a link (replaced in tests).
  static Future<bool> Function(Uri uri) launch = DeviceAppCodeSender.openLink;

  /// The receipt as plain text, one line per receipt line.
  static String text(ReceiptData r) {
    final List<String> out = [];
    void add(String s) {
      final String t = s.trim();
      if (t.isNotEmpty) out.add(t);
    }

    add(r.storeName.toUpperCase());
    r.headerLines.forEach(add);
    if (r.seal != null) add(r.seal!);
    for (final ReceiptRow m in r.meta) {
      add('${m.label}: ${m.value}');
    }
    out.add('');
    for (final ReceiptItem i in r.items) {
      add('${i.name} x${i.quantity}  ${i.total}');
      for (final ReceiptRow n in i.notes) {
        add('  ${n.label} ${n.value}');
      }
    }
    for (final ReceiptRow d in r.appliedDiscounts) {
      add('${d.label}  ${d.value}');
    }
    out.add('');
    for (final ReceiptRow t in r.totals) {
      add('${t.label}: ${t.value}');
    }
    add('${r.grandTotal.label}: ${r.grandTotal.value}');
    for (final ReceiptRow p in r.payment) {
      add('${p.label}: ${p.value}');
    }
    for (final ReceiptSection s in r.sections) {
      out.add('');
      add('${s.title} ${s.subtitle}');
      for (final ReceiptRow row in s.rows) {
        add('${row.label} ${row.value}');
      }
    }
    out.add('');
    r.footerLines.forEach(add);
    return out.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n');
  }

  /// The link for [channel]; null when the address is missing or invalid
  /// (WhatsApp may open without a number: the cashier picks the chat).
  static Uri? link(
    ReceiptChannel channel,
    String message, {
    String phone = '',
    String email = '',
    String subject = 'Your receipt',
  }) {
    switch (channel) {
      case ReceiptChannel.whatsapp:
        final String digits = DeviceAppCodeSender.whatsAppDigits(phone);
        return Uri.parse(
          'https://api.whatsapp.com/send'
          '?${digits.isEmpty ? '' : 'phone=$digits&'}'
          'text=${Uri.encodeComponent(message)}',
        );
      case ReceiptChannel.sms:
        final String number = Membership.normalisePhone(phone);
        if (number.replaceAll(RegExp(r'[^0-9]'), '').length < 6) return null;
        return Uri(
          scheme: 'sms',
          path: number,
          query: 'body=${Uri.encodeComponent(message)}',
        );
      case ReceiptChannel.email:
        final String to = email.trim();
        if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(to)) return null;
        return Uri(
          scheme: 'mailto',
          path: to,
          query: [
            'subject=${Uri.encodeComponent(subject)}',
            'body=${Uri.encodeComponent(message)}',
          ].join('&'),
        );
    }
  }

  /// The member on [sale] (still in the members list), if any.
  static Map<String, dynamic>? memberOf(Map sale) {
    final String id = sale['memberId']?.toString() ?? '';
    return id.isEmpty ? null : Membership.findById(id);
  }
}

/// Opens the "Send receipt" sheet for [sale].
Future<void> showSendReceipt(BuildContext context, Map sale) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => SendReceiptSheet(sale: sale),
  );
}

class SendReceiptSheet extends StatefulWidget {
  const SendReceiptSheet({super.key, required this.sale});
  final Map sale;

  @override
  State<SendReceiptSheet> createState() => _SendReceiptSheetState();
}

class _SendReceiptSheetState extends State<SendReceiptSheet> {
  late final Map<String, dynamic>? _member = ReceiptShare.memberOf(widget.sale);
  late final TextEditingController _phone = TextEditingController(
    text: _member?['phone']?.toString() ?? '',
  );
  late final TextEditingController _email = TextEditingController(
    text: _member?['email']?.toString() ?? '',
  );
  String? _problem;

  @override
  void dispose() {
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _send(ReceiptChannel channel) async {
    final ReceiptData data = ReceiptData.fromSale(widget.sale);
    final Uri? uri = ReceiptShare.link(
      channel,
      ReceiptShare.text(data),
      phone: _phone.text,
      email: _email.text,
      subject: 'Receipt ${widget.sale['receiptNumber'] ?? ''} · ${data.storeName}',
    );
    if (uri == null) {
      setState(
        () => _problem = channel == ReceiptChannel.email
            ? 'Enter a valid email address.'
            : 'Enter the customer\'s phone number.',
      );
      return;
    }
    final bool opened = await ReceiptShare.launch(uri);
    if (!mounted) return;
    if (!opened) {
      setState(
        () => _problem = 'No app on this device could open the message.',
      );
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            key: const Key('send-receipt'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Send receipt ${widget.sale['receiptNumber'] ?? ''}',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              if (_member != null)
                Text(
                  'Member: ${_member['name']}',
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('send-phone'),
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone (WhatsApp / SMS)',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('send-email'),
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Email',
                  isDense: true,
                ),
              ),
              if (_problem != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _problem!,
                    key: const Key('send-error'),
                    style: TextStyle(color: p.danger),
                  ),
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const Key('send-whatsapp'),
                    onPressed: () => _send(ReceiptChannel.whatsapp),
                    icon: const Icon(Icons.chat_rounded, size: 18),
                    label: const Text('WhatsApp'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('send-sms'),
                    onPressed: () => _send(ReceiptChannel.sms),
                    icon: const Icon(Icons.sms_rounded, size: 18),
                    label: const Text('SMS'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('send-email-button'),
                    onPressed: () => _send(ReceiptChannel.email),
                    icon: const Icon(Icons.email_rounded, size: 18),
                    label: const Text('Email'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
