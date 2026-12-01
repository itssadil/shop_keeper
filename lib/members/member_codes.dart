import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// Where a queued code message stands: [queued] (waiting for the SMS
/// service), [sent] (Twilio accepted it), [delivered] (the phone network
/// confirmed it) or [failed].
enum CodeDeliveryState { queued, sent, delivered, failed }

/// A status update about a queued message.
@immutable
class CodeDeliveryUpdate {
  const CodeDeliveryUpdate(this.state, [this.message = '']);
  final CodeDeliveryState state;
  final String message;
}

/// What happened when a code was handed over for delivery.
@immutable
class CodeDelivery {
  const CodeDelivery.queued({this.updates, this.note = ''})
    : queued = true,
      error = null;
  const CodeDelivery.failed(String this.error)
    : queued = false,
      updates = null,
      note = '';

  final bool queued;

  /// Why it could not be queued.
  final String? error;

  /// Live delivery status from the sending service, when it reports one.
  final Stream<CodeDeliveryUpdate>? updates;

  /// Extra information for staff (e.g. "waiting for connection").
  final String note;
}

/// Delivers a confirmation code to a member's phone (membership is
/// phone-only).
abstract class MemberCodeSender {
  Future<CodeDelivery> send(String phone, String code);
}

/// Queues codes as text messages in the store's own Firebase project, for
/// the *Send Messages with Twilio* extension (`twilio/send-message`, message
/// collection `sms_messages`) to send. Nothing opens on the device.
///
/// Document: `{to, body, type: 'membership_code', uid, createdAt}`. The
/// extension reads `to` (E.164, e.g. `+8801712345667`) and `body`; `type`,
/// `uid` and `createdAt` are for the security rules and the owner.
///
/// The extension writes back `delivery.state`: PENDING → PROCESSING →
/// SUCCESS (Twilio accepted the text) or ERROR (`delivery.errorMessage`).
/// Later, Twilio's status callback sets `delivery.info.status` (queued,
/// sent, delivered, undelivered, failed). Both are shown live.
///
/// The security rules only let the signed-in store user create, and read
/// back, its own texts.
class FirestoreCodeSender implements MemberCodeSender {
  FirestoreCodeSender({
    FirebaseFirestore? Function()? firestore,
    String? Function()? uid,
    this.timeout = const Duration(seconds: 12),
  }) : _firestore = firestore ?? (() => FirebaseService.instance.firestore),
       _uid = uid ?? (() => FirebaseService.instance.auth?.currentUser?.uid);

  static const String smsCollection = 'sms_messages';
  static const String type = 'membership_code';

  final FirebaseFirestore? Function() _firestore;
  final String? Function() _uid;
  final Duration timeout;

  static String storeName() {
    final String n = StoreProfileState.current.name.trim();
    return n.isEmpty ? 'Shopkeeper' : n;
  }

  /// The text message queued for [phone] (also used by tests).
  static Map<String, dynamic> messageFor(
    String phone,
    String code, {
    required String uid,
    String? store,
  }) => {
    'to': Membership.normalisePhone(phone),
    'body':
        '${store ?? storeName()} membership code: $code. Tell this code at '
        'the till to confirm your membership card. It is valid for 10 '
        'minutes.',
    'type': type,
    'uid': uid,
    'createdAt': FieldValue.serverTimestamp(),
  };

  /// Reads the Twilio extension's status fields (see the class comment).
  @visibleForTesting
  static CodeDeliveryUpdate? updateFrom(Map<String, dynamic>? data) {
    final dynamic delivery = data?['delivery'];
    // A lease timeout writes its message outside `delivery`.
    final String looseError = (data?['errorMessage'] ?? '').toString();
    if (delivery is! Map) return null;
    final String state = (delivery['state'] ?? '').toString().toUpperCase();
    final String error =
        (delivery['errorMessage'] ?? delivery['error'] ?? '').toString().trim();
    final dynamic info = delivery['info'];
    final String status = info is Map
        ? (info['status'] ?? '').toString().toLowerCase()
        : '';
    if (state == 'ERROR') {
      return CodeDeliveryUpdate(
        CodeDeliveryState.failed,
        error.isNotEmpty ? error : looseError,
      );
    }
    if (status == 'failed' || status == 'undelivered') {
      return CodeDeliveryUpdate(
        CodeDeliveryState.failed,
        'the phone network reported "$status"',
      );
    }
    if (status == 'delivered' || status == 'read') {
      return const CodeDeliveryUpdate(CodeDeliveryState.delivered);
    }
    if (state == 'SUCCESS') {
      return const CodeDeliveryUpdate(CodeDeliveryState.sent);
    }
    return const CodeDeliveryUpdate(CodeDeliveryState.queued);
  }

  @override
  Future<CodeDelivery> send(String phone, String code) async {
    if (Membership.normalisePhone(phone).isEmpty) {
      return const CodeDelivery.failed('This member has no phone number.');
    }
    if (!Membership.isTextablePhone(phone)) {
      return const CodeDelivery.failed(
        'This number has no country code, so it can\'t be texted. Texts need '
        'the full international number, e.g. +8801712345667.',
      );
    }
    final FirebaseFirestore? db = _firestore();
    final String? uid = _uid();
    if (db == null || uid == null) {
      return const CodeDelivery.failed(
        'This device is not connected to the store database, so the code '
        'can\'t be sent.',
      );
    }
    final DocumentReference<Map<String, dynamic>> doc = db
        .collection(smsCollection)
        .doc();
    final Stream<CodeDeliveryUpdate> updates = doc
        .snapshots()
        .map((s) => updateFrom(s.data()))
        .where((u) => u != null)
        .cast<CodeDeliveryUpdate>()
        .handleError((Object _) {}); // reading back is optional
    try {
      await doc.set(messageFor(phone, code, uid: uid)).timeout(timeout);
      return CodeDelivery.queued(updates: updates);
    } on TimeoutException {
      // Saved on this device; Firestore sends it once online.
      return CodeDelivery.queued(
        updates: updates,
        note:
            'No connection right now: the text goes out when this device '
            'is back online.',
      );
    } on FirebaseException catch (e) {
      return CodeDelivery.failed(
        e.code == 'permission-denied'
            ? 'The store database refused the message. Publish the latest '
                  'Shopkeeper security rules (they allow sms_messages).'
            : 'Could not queue the text: ${e.message ?? e.code}',
      );
    } catch (e) {
      return CodeDelivery.failed('Could not queue the text: $e');
    }
  }
}

/// Confirmation codes: 6 digits, valid for 10 minutes, 5 tries.
class MemberCodes {
  MemberCodes._();

  /// How codes are delivered (replaceable in tests).
  static MemberCodeSender sender = FirestoreCodeSender();

  /// Random source (replaceable in tests).
  static Random random = Random.secure();

  static const Duration validFor = Duration(minutes: 10);
  static const int maxAttempts = 5;

  /// How long to wait for the sending service before offering the
  /// on-screen fallback.
  static Duration noAnswerAfter = const Duration(seconds: 20);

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

/// Texts a code to [member]'s phone and asks for it. True once the right
/// code was typed in; false when cancelled. There is no channel choice:
/// membership codes only go to the member's phone.
Future<bool> verifyMemberCode(
  BuildContext context,
  Map member, {
  String title = 'Enter the confirmation code',
}) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _VerifyCodeDialog(member: member, title: title),
  );
  return ok == true;
}

class _VerifyCodeDialog extends StatefulWidget {
  const _VerifyCodeDialog({required this.member, required this.title});

  final Map member;
  final String title;

  @override
  State<_VerifyCodeDialog> createState() => _VerifyCodeDialogState();
}

class _VerifyCodeDialogState extends State<_VerifyCodeDialog> {
  final TextEditingController _code = TextEditingController();
  PendingCode? _pending;
  String? _error;
  bool _sending = false;

  /// What the sending service reported (or the queue failure).
  String _status = '';
  CodeDeliveryState? _state;

  /// The fallback: show the code here so staff can pass it on.
  bool _canShowCode = false;
  bool _showCode = false;

  StreamSubscription<CodeDeliveryUpdate>? _updates;
  Timer? _noAnswer;

  String get _phone => Membership.phoneOf(widget.member);
  String get _where => Membership.maskPhone(_phone);

  @override
  void initState() {
    super.initState();
    _send();
  }

  @override
  void dispose() {
    _updates?.cancel();
    _noAnswer?.cancel();
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    _updates?.cancel();
    _noAnswer?.cancel();
    final String code = MemberCodes.newCode();
    setState(() {
      _sending = true;
      _error = null;
      _state = null;
      _canShowCode = false;
      _showCode = false;
      _pending = PendingCode(code);
      _code.clear();
      _status = 'Texting a code to $_where…';
    });
    final CodeDelivery delivery = await MemberCodes.sender.send(_phone, code);
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (!delivery.queued) {
        _state = CodeDeliveryState.failed;
        _status = delivery.error ?? 'The code could not be sent.';
        _canShowCode = true;
        return;
      }
      _state = CodeDeliveryState.queued;
      _status = delivery.note.isNotEmpty
          ? delivery.note
          : 'Code queued: a 6-digit code is on its way by text to $_where.';
    });
    if (!delivery.queued) return;
    _updates = delivery.updates?.listen(_onUpdate);
    // No answer from an SMS service (e.g. the extension isn't
    // installed): offer the on-screen fallback.
    _noAnswer = Timer(MemberCodes.noAnswerAfter, () {
      if (!mounted) return;
      // The SMS service answered: no need for the fallback yet.
      if (_state == CodeDeliveryState.sent ||
          _state == CodeDeliveryState.delivered) {
        return;
      }
      setState(() {
        _canShowCode = true;
        _status =
            '$_status\nNo delivery report yet. If SMS sending isn\'t set '
            'up for this store, show the code here.';
      });
    });
  }

  void _onUpdate(CodeDeliveryUpdate u) {
    if (!mounted) return;
    setState(() {
      _state = u.state;
      switch (u.state) {
        case CodeDeliveryState.sent:
          _status = 'Sent by text to $_where.';
          _noAnswer?.cancel();
        case CodeDeliveryState.delivered:
          _status = 'Delivered by text to $_where.';
          _noAnswer?.cancel();
        case CodeDeliveryState.failed:
          _status =
              'Delivery failed${u.message.isEmpty ? '' : ': ${u.message}'}.';
          _canShowCode = true;
        case CodeDeliveryState.queued:
          break;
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
    final Color statusColor = switch (_state) {
      CodeDeliveryState.sent || CodeDeliveryState.delivered => p.success,
      CodeDeliveryState.failed => p.danger,
      _ => p.textMuted,
    };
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
                          switch (_state) {
                            CodeDeliveryState.sent => Icons.send_rounded,
                            CodeDeliveryState.delivered =>
                              Icons.mark_chat_read_rounded,
                            CodeDeliveryState.failed =>
                              Icons.error_outline_rounded,
                            _ => Icons.schedule_send_rounded,
                          },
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
            if (_canShowCode) ...[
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
