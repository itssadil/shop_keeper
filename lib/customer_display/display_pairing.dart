import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:shopkeeper/customer_display/customer_display_service.dart';
import 'package:shopkeeper/customer_display/display_channel.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/tills/till_service.dart';

/// Pairing a customer display with a till, or removing it again.
enum PairingKind { pair, unpair }

/// Why the till turned a code down.
enum PairingFailure {
  /// The code doesn't match (more tries left).
  wrongCode,

  /// The code ran out of time, or the till has a newer request.
  expired,

  /// The cashier pressed Reject / Cancel on the till.
  rejected,

  /// Too many wrong codes: ask for a new one.
  tooManyTries,

  /// Unpair: the cashier hasn't pressed "Approve unpair" yet.
  notApproved,

  /// The till didn't answer (closed, offline, or in another store).
  noAnswer,
}

/// A request a display made to this till, waiting for its code. Shown in
/// the till's pairing dialog.
class TillPairingRequest {
  TillPairingRequest({
    required this.requestId,
    required this.kind,
    required this.tillId,
    required this.displayId,
    required this.displayName,
    required this.code,
    required this.expiresAt,
    required this.replyTo,
  });

  final String requestId;
  final PairingKind kind;
  final String tillId;
  final String displayId;

  /// What the display calls itself ("Chrome on Windows"), for the dialog.
  final String displayName;

  /// The one-time code; only ever shown on the till, never sent.
  final String code;
  final DateTime expiresAt;

  /// The display's address for answers.
  final String replyTo;

  int attempts = 0;

  /// Unpair: the cashier pressed "Approve unpair".
  bool approved = false;

  bool get expired => !DateTime.now().isBefore(expiresAt);
}

/// A display paired with one of this device's tills.
@immutable
class PairedDisplay {
  const PairedDisplay({
    required this.tillId,
    required this.displayId,
    required this.name,
    required this.pairedAt,
  });

  final String tillId;
  final String displayId;
  final String name;
  final DateTime pairedAt;

  Map<String, dynamic> toJson() => {
    'tillId': tillId,
    'displayId': displayId,
    'name': name,
    'pairedAt': pairedAt.millisecondsSinceEpoch,
  };

  static PairedDisplay? fromJson(dynamic json) {
    if (json is! Map) return null;
    final String tillId = json['tillId']?.toString() ?? '';
    final String displayId = json['displayId']?.toString() ?? '';
    final dynamic at = json['pairedAt'];
    if (tillId.isEmpty || displayId.isEmpty || at is! num) return null;
    return PairedDisplay(
      tillId: tillId,
      displayId: displayId,
      name: json['name']?.toString() ?? '',
      pairedAt: DateTime.fromMillisecondsSinceEpoch(at.toInt()),
    );
  }
}

/// Code-checked pairing between customer displays and tills.
///
/// 1. The display sends a pair (or unpair) request to `till:{tillId}`.
/// 2. The till makes a 6-digit one-time code (2 minutes, 5 tries), shows it
///    in a dialog and tells the display to ask for it. The code itself never
///    leaves the till.
/// 3. The display sends what was typed; the till checks it and answers.
///
/// Messages travel inside the app (a display on this device), between tabs
/// of the same browser (BroadcastChannel) and through the store database
/// (`users/{uid}/displayMessages`) for other devices signed in to the store.
/// Every message has an id, so one that arrives by two routes is handled
/// once.
class DisplayPairing {
  DisplayPairing._();
  static final DisplayPairing instance = DisplayPairing._();

  static const String messageCollection = 'displayMessages';

  /// How long a code works (tests shorten it).
  static Duration codeLifetime = const Duration(minutes: 2);
  static const int maxAttempts = 5;
  static const int codeLength = 6;

  /// How long a display waits for the till before saying it didn't answer.
  static Duration answerTimeout = const Duration(seconds: 8);

  /// Messages older than this are ignored (a device that was off).
  static const Duration messageLifetime = Duration(minutes: 5);

  CustomerDisplay get _hub => CustomerDisplay.instance;

  static String tillAddress(String tillId) => 'till:$tillId';
  static String displayAddress(String displayId) => 'display:$displayId';

  // ---------------------------------------------------------------------------
  // Transport
  // ---------------------------------------------------------------------------

  final StreamController<Map<String, dynamic>> _local =
      StreamController<Map<String, dynamic>>.broadcast(sync: false);

  /// Sends [msg] (with `to` and `type`) by every route that is open.
  void send(Map<String, dynamic> msg) {
    final Map<String, dynamic> m = {
      ...msg,
      'msgId': msg['msgId'] ?? CustomerDisplay.token(16),
      'at': DateTime.now().millisecondsSinceEpoch,
    };
    _local.add(m);
    _hub.openChannel()?.post(jsonEncode({'type': 'pairing', 'msg': m}));
    final CollectionReference<Map<String, dynamic>>? box = _cloudBox();
    if (box != null) {
      unawaited(
        box
            .doc(m['msgId'] as String)
            .set({...m, 'createdAt': FieldValue.serverTimestamp()})
            .catchError((Object e) {
              debugPrint('DisplayPairing: could not send: $e');
            }),
      );
    }
  }

  CollectionReference<Map<String, dynamic>>? _cloudBox() {
    if (!_hub.cloudAvailable) return null;
    // cloudDoc builds users/{uid}/liveCarts/{id}; its parent's parent is
    // the user document.
    final DocumentReference<Map<String, dynamic>>? doc = _hub.cloudDoc('x');
    return doc?.parent.parent?.collection(messageCollection);
  }

  /// Messages for [address] from every route, each once.
  PairingSubscription listen(
    String address,
    void Function(Map<String, dynamic> msg) onMessage,
  ) {
    // Per listener: a message that came by two routes counts once, and
    // every listener of the address still gets it.
    final Set<String> handled = {};
    void accept(dynamic raw) {
      if (raw is! Map) return;
      final Map<String, dynamic> m = Map<String, dynamic>.from(raw);
      if (m['to'] != address) return;
      final String id = m['msgId']?.toString() ?? '';
      if (id.isEmpty || !handled.add(id)) return;
      final dynamic at = m['at'];
      if (at is num &&
          DateTime.now().difference(
                DateTime.fromMillisecondsSinceEpoch(at.toInt()),
              ) >
              messageLifetime) {
        return;
      }
      onMessage(m);
    }

    final List<StreamSubscription<dynamic>> subs = [
      _local.stream.listen(accept),
    ];
    final DisplayChannel? ch = _hub.openChannel();
    if (ch != null) {
      subs.add(
        ch.messages.listen((raw) {
          final dynamic decoded = CustomerDisplay.decode(raw);
          if (decoded is Map && decoded['type'] == 'pairing') {
            accept(decoded['msg']);
          }
        }),
      );
    }
    final CollectionReference<Map<String, dynamic>>? box = _cloudBox();
    if (box != null) {
      subs.add(
        box.where('to', isEqualTo: address).snapshots().listen(
          (q) {
            for (final DocumentChange<Map<String, dynamic>> c in q.docChanges) {
              if (c.type != DocumentChangeType.added) continue;
              final Map<String, dynamic>? data = c.doc.data();
              // Read once: the recipient tidies up.
              unawaited(c.doc.reference.delete().catchError((_) {}));
              if (data != null) accept(data);
            }
          },
          onError: (Object e) =>
              debugPrint('DisplayPairing: listen failed: $e'),
        ),
      );
    }
    return PairingSubscription._(subs);
  }

  // ---------------------------------------------------------------------------
  // The till
  // ---------------------------------------------------------------------------

  /// The request waiting for its code on this till (shown in a dialog).
  final ValueNotifier<TillPairingRequest?> pending = ValueNotifier(null);

  /// The last request this till finished, and how (for the dialog to show
  /// "Paired" before closing).
  final ValueNotifier<String?> lastOutcome = ValueNotifier(null);

  PairingSubscription? _tillSub;
  String _tillListening = '';
  Timer? _expiryTimer;

  /// Starts answering pairing requests for this device's active till. Called
  /// by the main screen; follows till changes.
  void listenAsTill() {
    TillService.instance.activeTillChanged.removeListener(_followTill);
    TillService.instance.activeTillChanged.addListener(_followTill);
    _followTill();
  }

  void stopTill() {
    TillService.instance.activeTillChanged.removeListener(_followTill);
    _tillSub?.cancel();
    _tillSub = null;
    _tillListening = '';
  }

  void _followTill() {
    final String id = TillService.instance.activeTill?.id ?? '';
    if (id == _tillListening && _tillSub != null) return;
    _tillSub?.cancel();
    _tillSub = null;
    _tillListening = id;
    if (id.isEmpty) return;
    _tillSub = listen(tillAddress(id), _onTillMessage);
  }

  void _onTillMessage(Map<String, dynamic> m) {
    final String tillId = _tillListening;
    final String from = m['from']?.toString() ?? '';
    final String requestId = m['requestId']?.toString() ?? '';
    if (from.isEmpty || requestId.isEmpty) return;
    final String? targetTill = m['tillDevice']?.toString();
    // Another till device (same till open twice) is handling it.
    if (targetTill != null && targetTill != _hub.publisherId) return;

    switch (m['type']) {
      case 'pairRequest':
      case 'unpairRequest':
        final PairingKind kind = m['type'] == 'pairRequest'
            ? PairingKind.pair
            : PairingKind.unpair;
        final String displayId = m['displayId']?.toString() ?? '';
        if (displayId.isEmpty) return;
        // Unpairing a display this till doesn't have: nothing to protect.
        if (kind == PairingKind.unpair &&
            !displaysOf(tillId).contains(displayId)) {
          _answer(from, requestId, ok: true, kind: kind);
          return;
        }
        final TillPairingRequest req = TillPairingRequest(
          requestId: requestId,
          kind: kind,
          tillId: tillId,
          displayId: displayId,
          displayName: m['displayName']?.toString() ?? '',
          code: newCode(),
          expiresAt: DateTime.now().add(codeLifetime),
          replyTo: from,
        );
        _setPending(req);
        send({
          'to': from,
          'from': tillAddress(tillId),
          'type': 'requestShown',
          'requestId': requestId,
          'tillDevice': _hub.publisherId,
          'expiresInMs': codeLifetime.inMilliseconds,
        });
      case 'verify':
        final TillPairingRequest? req = pending.value;
        if (req == null || req.requestId != requestId) {
          _answer(from, requestId, failure: PairingFailure.expired);
          return;
        }
        if (req.expired) {
          _answer(from, requestId, failure: PairingFailure.expired);
          _setPending(null);
          return;
        }
        if (req.kind == PairingKind.unpair && !req.approved) {
          _answer(from, requestId, failure: PairingFailure.notApproved);
          return;
        }
        final String typed = (m['code']?.toString() ?? '').trim();
        if (typed != req.code) {
          req.attempts++;
          final int left = maxAttempts - req.attempts;
          if (left <= 0) {
            _answer(from, requestId, failure: PairingFailure.tooManyTries);
            _setPending(null);
          } else {
            _answer(
              from,
              requestId,
              failure: PairingFailure.wrongCode,
              triesLeft: left,
            );
          }
          return;
        }
        final DateTime now = DateTime.now();
        if (req.kind == PairingKind.pair) {
          _addDisplay(
            PairedDisplay(
              tillId: req.tillId,
              displayId: req.displayId,
              name: req.displayName,
              pairedAt: now,
            ),
          );
        } else {
          _removeDisplay(req.tillId, req.displayId);
        }
        lastOutcome.value = req.kind == PairingKind.pair
            ? 'Customer display paired'
            : 'Customer display unpaired';
        _setPending(null);
        _answer(from, requestId, ok: true, kind: req.kind, at: now);
        _hub.republish();
      case 'cancel':
        if (pending.value?.requestId == requestId) _setPending(null);
    }
  }

  void _setPending(TillPairingRequest? req) {
    _expiryTimer?.cancel();
    pending.value = req;
    if (req != null) {
      // Close the dialog by itself when the code runs out.
      _expiryTimer = Timer(req.expiresAt.difference(DateTime.now()), () {
        if (identical(pending.value, req)) pending.value = null;
      });
    }
  }

  void _answer(
    String to,
    String requestId, {
    bool ok = false,
    PairingKind? kind,
    PairingFailure? failure,
    int? triesLeft,
    DateTime? at,
  }) {
    send({
      'to': to,
      'from': tillAddress(_tillListening),
      'type': 'result',
      'requestId': requestId,
      'tillDevice': _hub.publisherId,
      'ok': ok,
      'kind': ?kind?.name,
      'reason': ?failure?.name,
      'triesLeft': ?triesLeft,
      'pairedAt': (at ?? DateTime.now()).millisecondsSinceEpoch,
    });
  }

  /// The cashier pressed Reject (pairing) or Cancel (unpairing).
  void reject() {
    final TillPairingRequest? req = pending.value;
    if (req == null) return;
    _setPending(null);
    send({
      'to': req.replyTo,
      'from': tillAddress(req.tillId),
      'type': 'result',
      'requestId': req.requestId,
      'tillDevice': _hub.publisherId,
      'ok': false,
      'reason': PairingFailure.rejected.name,
    });
  }

  /// The cashier allowed the unpair: the display may now enter the code.
  void approveUnpair() {
    final TillPairingRequest? req = pending.value;
    if (req == null || req.kind != PairingKind.unpair) return;
    req.approved = true;
  }

  /// A new random one-time code.
  static String newCode() {
    final Random rng = Random.secure();
    return List.generate(codeLength, (_) => rng.nextInt(10)).join();
  }

  // ---------------------------------------------------------------------------
  // This device's paired displays (kept by the till)
  // ---------------------------------------------------------------------------

  /// Bumped when the paired displays change.
  final ValueNotifier<int> displaysChanged = ValueNotifier(0);

  List<PairedDisplay> _demoDisplays = const [];

  bool get _inDemo => AppData.instance.namespace == AppData.demoNamespace;
  String get _displaysKey =>
      'customerDisplay.${AppData.instance.namespace}.displays.v1';

  // The list as last saved here, so a change counts at once (before the
  // write finishes): the till's next update must list a new display.
  List<PairedDisplay>? _cache;
  String _cacheKey = '';

  List<PairedDisplay> get pairedDisplays {
    if (_inDemo || !LocalStore.instance.isReady) return _demoDisplays;
    final List<PairedDisplay>? cached = _cache;
    if (cached != null && _cacheKey == _displaysKey) return cached;
    final dynamic raw = LocalStore.instance.readJson(_displaysKey);
    final List<PairedDisplay> list = raw is List
        ? [for (final dynamic d in raw) ?PairedDisplay.fromJson(d)]
        : const [];
    _cache = list;
    _cacheKey = _displaysKey;
    return list;
  }

  /// Ids of the displays paired with [tillId].
  List<String> displaysOf(String tillId) => [
    for (final PairedDisplay d in pairedDisplays)
      if (d.tillId == tillId) d.displayId,
  ];

  Future<void> _saveDisplays(List<PairedDisplay> list) async {
    if (_inDemo || !LocalStore.instance.isReady) {
      _demoDisplays = List.unmodifiable(list);
      displaysChanged.value++;
    } else {
      _cache = List.unmodifiable(list);
      _cacheKey = _displaysKey;
      displaysChanged.value++;
      await LocalStore.instance.writeJson(_displaysKey, [
        for (final PairedDisplay d in list) d.toJson(),
      ]);
    }
  }

  void _addDisplay(PairedDisplay d) {
    unawaited(
      _saveDisplays([
        for (final PairedDisplay x in pairedDisplays)
          if (!(x.tillId == d.tillId && x.displayId == d.displayId)) x,
        d,
      ]),
    );
  }

  void _removeDisplay(String tillId, String displayId) {
    unawaited(
      _saveDisplays([
        for (final PairedDisplay x in pairedDisplays)
          if (!(x.tillId == tillId && x.displayId == displayId)) x,
      ]),
    );
  }

  /// Removes a display from the till without its code (lost, broken or
  /// offline). It is told straight away if it can be reached; otherwise it
  /// unpairs itself on the till's next update, which no longer lists it.
  Future<void> forceUnpair(PairedDisplay d) async {
    _removeDisplay(d.tillId, d.displayId);
    send({
      'to': displayAddress(d.displayId),
      'from': tillAddress(d.tillId),
      'type': 'unpaired',
      'requestId': CustomerDisplay.token(8),
      'tillId': d.tillId,
    });
    _hub.republish();
  }

  /// Tests: forgets requests and the demo store's displays.
  void debugReset() {
    stopTill();
    _expiryTimer?.cancel();
    pending.value = null;
    lastOutcome.value = null;
    _demoDisplays = const [];
    _cache = null;
  }
}

/// What a display's pairing (or unpairing) attempt is doing.
enum DisplayPairingPhase {
  /// Sending the request; waiting for the till to show a code.
  requesting,

  /// The till shows a code: type it here.
  enterCode,

  /// The typed code was sent; waiting for the till's answer.
  verifying,

  /// Paired (or unpaired): finished.
  done,

  /// Stopped (rejected, expired, no answer…); a new code can be requested.
  failed,
}

/// One pairing or unpairing attempt made by this device as a display.
class DisplayPairingSession extends ChangeNotifier {
  DisplayPairingSession({
    required this.tillId,
    required this.kind,
    this.displayName = '',
  });

  final String tillId;
  final PairingKind kind;
  final String displayName;

  DisplayPairing get _pairing => DisplayPairing.instance;
  CustomerDisplay get _hub => CustomerDisplay.instance;

  DisplayPairingPhase phase = DisplayPairingPhase.requesting;

  /// What went wrong, for the screen.
  String? error;
  PairingFailure? failure;

  /// When the till's code runs out (this device's clock).
  DateTime? expiresAt;

  String _requestId = '';
  String? _tillDevice;
  PairingSubscription? _sub;
  Timer? _timeout;
  bool _disposed = false;

  String get _me => DisplayPairing.displayAddress(_hub.displayId);

  /// Sends the request (again, for a new code).
  void start() {
    _sub ??= _pairing.listen(_me, _onMessage);
    _requestId = CustomerDisplay.token(12);
    _tillDevice = null;
    phase = DisplayPairingPhase.requesting;
    error = null;
    failure = null;
    expiresAt = null;
    _notify();
    _pairing.send({
      'to': DisplayPairing.tillAddress(tillId),
      'from': _me,
      'type': kind == PairingKind.pair ? 'pairRequest' : 'unpairRequest',
      'requestId': _requestId,
      'displayId': _hub.displayId,
      'displayName': displayName,
    });
    _waitForAnswer();
  }

  /// Sends the code typed on this display.
  void submit(String code) {
    final String clean = code.trim();
    if (phase != DisplayPairingPhase.enterCode) return;
    if (!RegExp('^[0-9]{${DisplayPairing.codeLength}}\$').hasMatch(clean)) {
      error =
          'Enter the ${DisplayPairing.codeLength}-digit code shown on the '
          'till.';
      _notify();
      return;
    }
    phase = DisplayPairingPhase.verifying;
    error = null;
    _notify();
    _pairing.send({
      'to': DisplayPairing.tillAddress(tillId),
      'from': _me,
      'type': 'verify',
      'requestId': _requestId,
      'tillDevice': ?_tillDevice,
      'code': clean,
    });
    _waitForAnswer();
  }

  /// Stops this attempt and tells the till to close its dialog.
  void cancel() {
    if (phase != DisplayPairingPhase.done && _requestId.isNotEmpty) {
      _pairing.send({
        'to': DisplayPairing.tillAddress(tillId),
        'from': _me,
        'type': 'cancel',
        'requestId': _requestId,
        'tillDevice': ?_tillDevice,
      });
    }
    _timeout?.cancel();
  }

  void _waitForAnswer() {
    _timeout?.cancel();
    _timeout = Timer(DisplayPairing.answerTimeout, () {
      _fail(
        PairingFailure.noAnswer,
        "The till didn't answer. Open the Sell screen on that till (on "
        "another device, turn on cart sharing there), then request a new "
        'code.',
      );
    });
  }

  void _onMessage(Map<String, dynamic> m) {
    if (m['requestId'] != _requestId) {
      if (m['type'] == 'unpaired' && m['tillId'] == tillId) _onRemoved();
      return;
    }
    final String? device = m['tillDevice']?.toString();
    switch (m['type']) {
      case 'requestShown':
        if (_tillDevice != null && device != _tillDevice) return;
        _tillDevice = device;
        _timeout?.cancel();
        final dynamic ms = m['expiresInMs'];
        expiresAt = DateTime.now().add(
          ms is num
              ? Duration(milliseconds: ms.toInt())
              : DisplayPairing.codeLifetime,
        );
        if (phase == DisplayPairingPhase.requesting) {
          phase = DisplayPairingPhase.enterCode;
        }
        _notify();
      case 'result':
        if (_tillDevice != null && device != null && device != _tillDevice) {
          return;
        }
        _timeout?.cancel();
        if (m['ok'] == true) {
          unawaited(_finish(m));
          return;
        }
        final PairingFailure reason = PairingFailure.values.firstWhere(
          (f) => f.name == m['reason'],
          orElse: () => PairingFailure.expired,
        );
        switch (reason) {
          case PairingFailure.wrongCode:
            final dynamic left = m['triesLeft'];
            phase = DisplayPairingPhase.enterCode;
            failure = reason;
            error = left is num
                ? 'Wrong code. ${left.toInt()} '
                      '${left == 1 ? 'try' : 'tries'} left.'
                : 'Wrong code.';
            _notify();
          case PairingFailure.notApproved:
            phase = DisplayPairingPhase.enterCode;
            failure = reason;
            error =
                'Ask the cashier to press "Approve unpair" on the till '
                'first.';
            _notify();
          case PairingFailure.expired:
            _fail(reason, 'That code has expired. Request a new code.');
          case PairingFailure.tooManyTries:
            _fail(reason, 'Too many wrong codes. Request a new code.');
          case PairingFailure.rejected:
            _fail(
              reason,
              kind == PairingKind.pair
                  ? 'The till rejected this display.'
                  : 'The till cancelled the unpair.',
            );
          case PairingFailure.noAnswer:
            _fail(reason, "The till didn't answer.");
        }
    }
  }

  Future<void> _finish(Map<String, dynamic> m) async {
    final dynamic at = m['pairedAt'];
    if (kind == PairingKind.pair) {
      await _hub.savePairing(
        tillId,
        at is num
            ? DateTime.fromMillisecondsSinceEpoch(at.toInt())
            : DateTime.now(),
      );
    } else {
      await _hub.unpair();
    }
    phase = DisplayPairingPhase.done;
    error = null;
    _notify();
  }

  /// The till removed this display (force unpair) while it was asking.
  void _onRemoved() {
    if (_hub.settings.pairedTillId == tillId) unawaited(_hub.unpair());
    if (kind == PairingKind.unpair) {
      _timeout?.cancel();
      phase = DisplayPairingPhase.done;
      _notify();
    }
  }

  void _fail(PairingFailure reason, String message) {
    _timeout?.cancel();
    phase = DisplayPairingPhase.failed;
    failure = reason;
    error = message;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timeout?.cancel();
    _sub?.cancel();
    super.dispose();
  }
}

/// Listens to this device's display address for the till removing it (force
/// unpair) while the display is showing the cart.
PairingSubscription listenForRemoval(String tillId, VoidCallback onRemoved) {
  final CustomerDisplay hub = CustomerDisplay.instance;
  return DisplayPairing.instance.listen(
    DisplayPairing.displayAddress(hub.displayId),
    (m) {
      if (m['type'] == 'unpaired' && m['tillId'] == tillId) onRemoved();
    },
  );
}

/// A listener on one pairing address (every route); cancel it when done.
class PairingSubscription {
  PairingSubscription._(this._subs);
  final List<StreamSubscription<dynamic>> _subs;

  Future<void> cancel() async {
    for (final StreamSubscription<dynamic> s in _subs) {
      await s.cancel();
    }
  }
}
