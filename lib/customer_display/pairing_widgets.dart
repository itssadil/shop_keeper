import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/customer_display/customer_display_service.dart';
import 'package:shopkeeper/customer_display/display_pairing.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// "m:ss" left until [until] (0:00 once it has passed).
String _left(DateTime until) {
  final Duration d = until.difference(DateTime.now());
  if (d.isNegative) return '0:00';
  final int s = d.inSeconds;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// What this device calls itself when it asks a till to pair.
String displayDeviceName() {
  final String os = switch (defaultTargetPlatform) {
    TargetPlatform.android => 'Android',
    TargetPlatform.iOS => 'iPhone / iPad',
    TargetPlatform.windows => 'Windows',
    TargetPlatform.macOS => 'Mac',
    TargetPlatform.linux => 'Linux',
    TargetPlatform.fuchsia => 'Fuchsia',
  };
  return kIsWeb ? 'Browser on $os' : '$os device';
}

// -----------------------------------------------------------------------------
// The till
// -----------------------------------------------------------------------------

/// Shows the till's pairing dialog while a display waits for its code.
/// Returns when the request is finished, rejected or has expired.
Future<void> showTillPairingDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => const TillPairingDialog(),
  );
}

/// The code a display must enter, with Reject (pairing) or Cancel and
/// Approve unpair (unpairing). Closes itself when the request ends.
class TillPairingDialog extends StatefulWidget {
  const TillPairingDialog({super.key});

  @override
  State<TillPairingDialog> createState() => _TillPairingDialogState();
}

class _TillPairingDialogState extends State<TillPairingDialog> {
  DisplayPairing get _pairing => DisplayPairing.instance;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _pairing.pending.addListener(_onPending);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  void _onPending() {
    if (!mounted) return;
    if (_pairing.pending.value == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _pairing.pending.removeListener(_onPending);
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final TillPairingRequest? req = _pairing.pending.value;
    if (req == null) return const SizedBox.shrink();
    final bool unpair = req.kind == PairingKind.unpair;
    final bool showCode = !unpair || req.approved;
    final String tillName =
        CustomerDisplay.tillById(req.tillId)?.name ?? 'this till';
    final String who = req.displayName.isEmpty
        ? 'A customer display'
        : 'A customer display (${req.displayName})';
    return AlertDialog(
      key: const ValueKey('till-pairing-dialog'),
      icon: Icon(
        unpair ? Icons.link_off_rounded : Icons.cast_connected_rounded,
        color: p.primary,
      ),
      title: Text(
        unpair
            ? 'Customer display wants to unpair'
            : 'Secondary screen requesting to pair',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            unpair
                ? '$who is asking to disconnect from $tillName. '
                      'Approve, then enter this code on that screen:'
                : '$who is asking to show $tillName\'s sales. '
                      'Enter this code on that screen to pair it:',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(
              color: p.primarySoft,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              showCode ? req.code : '••••••',
              key: const ValueKey('till-pairing-code'),
              style: TextStyle(
                fontSize: 36,
                fontWeight: FontWeight.w800,
                letterSpacing: 8,
                color: p.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            req.expired
                ? 'This code has expired.'
                : 'Expires in ${_left(req.expiresAt)}',
            style: TextStyle(color: p.textMuted, fontSize: 13),
          ),
          if (unpair && !req.approved) ...[
            const SizedBox(height: 6),
            Text(
              'Press "Approve unpair" to show the code.',
              style: TextStyle(color: p.textMuted, fontSize: 13),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _pairing.reject,
          child: Text(unpair ? 'Cancel' : 'Reject'),
        ),
        if (unpair)
          FilledButton(
            onPressed: req.approved
                ? null
                : () => setState(_pairing.approveUnpair),
            child: const Text('Approve unpair'),
          ),
      ],
    );
  }
}

/// Sits at the app root (above every screen: Sell, History, Cash,
/// Products, Profile and anything opened on top): answers pairing requests
/// for this device's till and shows the code dialog as soon as one arrives.
class TillPairingHost extends StatefulWidget {
  const TillPairingHost({super.key, required this.child, this.navigatorKey});

  final Widget child;

  /// The app's navigator, when this host sits above it (MaterialApp.builder).
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  State<TillPairingHost> createState() => _TillPairingHostState();
}

class _TillPairingHostState extends State<TillPairingHost> {
  DisplayPairing get _pairing => DisplayPairing.instance;
  bool _dialogOpen = false;

  @override
  void initState() {
    super.initState();
    _pairing.listenAsTill();
    _pairing.pending.addListener(_onPending);
    _pairing.lastOutcome.addListener(_onOutcome);
  }

  @override
  void dispose() {
    _pairing.pending.removeListener(_onPending);
    _pairing.lastOutcome.removeListener(_onOutcome);
    _pairing.stopTill();
    super.dispose();
  }

  Future<void> _onPending() async {
    if (_dialogOpen || _pairing.pending.value == null || !mounted) return;
    _dialogOpen = true;
    final BuildContext? where = widget.navigatorKey == null
        ? context
        : widget.navigatorKey!.currentContext;
    if (where == null) {
      _dialogOpen = false;
      return;
    }
    await showTillPairingDialog(where);
    _dialogOpen = false;
    // A newer request arrived as the dialog closed.
    if (mounted && _pairing.pending.value != null) unawaited(_onPending());
  }

  void _onOutcome() {
    final String? text = _pairing.lastOutcome.value;
    if (text == null || !mounted) return;
    _pairing.lastOutcome.value = null;
    final BuildContext where = widget.navigatorKey?.currentContext ?? context;
    ScaffoldMessenger.maybeOf(where)
        ?.showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

// -----------------------------------------------------------------------------
// The display
// -----------------------------------------------------------------------------

/// The display's side of pairing or unpairing: asks the till, then takes the
/// code shown there. [onDone] runs once the till accepted it.
class PairingCodePanel extends StatefulWidget {
  const PairingCodePanel({
    super.key,
    required this.session,
    required this.tillName,
    required this.onDone,
    required this.onCancel,
  });

  final DisplayPairingSession session;
  final String tillName;
  final VoidCallback onDone;
  final VoidCallback onCancel;

  @override
  State<PairingCodePanel> createState() => _PairingCodePanelState();
}

class _PairingCodePanelState extends State<PairingCodePanel> {
  final TextEditingController _code = TextEditingController();
  Timer? _tick;
  bool _doneSent = false;

  DisplayPairingSession get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _s.addListener(_changed);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _s.expiresAt != null) setState(() {});
    });
  }

  @override
  void didUpdateWidget(PairingCodePanel old) {
    super.didUpdateWidget(old);
    if (!identical(old.session, widget.session)) {
      old.session.removeListener(_changed);
      widget.session.addListener(_changed);
    }
  }

  void _changed() {
    if (!mounted) return;
    if (_s.phase == DisplayPairingPhase.done && !_doneSent) {
      _doneSent = true;
      // After this notification: onDone may dispose the session.
      scheduleMicrotask(() {
        if (mounted) widget.onDone();
      });
      return;
    }
    if (_s.failure == PairingFailure.wrongCode) _code.clear();
    setState(() {});
  }

  @override
  void dispose() {
    _s.removeListener(_changed);
    _tick?.cancel();
    _code.dispose();
    super.dispose();
  }

  void _newCode() {
    _code.clear();
    _s.start();
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final bool unpair = _s.kind == PairingKind.unpair;
    final bool tillGone = unpair && _s.failure == PairingFailure.noAnswer;
    final DisplayPairingPhase phase = _s.phase;
    final DateTime? expires = _s.expiresAt;
    final bool codeExpired =
        expires != null && !DateTime.now().isBefore(expires);

    final List<Widget> children = [
      Icon(
        unpair ? Icons.link_off_rounded : Icons.cast_connected_rounded,
        size: 40,
        color: p.primary,
      ),
      const SizedBox(height: 12),
      Text(
        unpair
            ? 'Unpair from ${widget.tillName}'
            : 'Pair with ${widget.tillName}',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w800,
          color: p.textPrimary,
        ),
      ),
      const SizedBox(height: 8),
    ];

    switch (phase) {
      case DisplayPairingPhase.requesting:
        children.addAll([
          Text(
            'Asking ${widget.tillName} for a code…',
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textMuted),
          ),
          const SizedBox(height: 16),
          const Center(child: CircularProgressIndicator()),
        ]);
      case DisplayPairingPhase.enterCode:
      case DisplayPairingPhase.verifying:
        children.addAll([
          Text(
            unpair
                ? 'The cashier approves on the till, which then shows a '
                      '${DisplayPairing.codeLength}-digit code. Enter it here.'
                : 'Enter the ${DisplayPairing.codeLength}-digit code shown on '
                      '${widget.tillName}.',
            textAlign: TextAlign.center,
            style: TextStyle(color: p.textMuted),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('pairing-code-field'),
            controller: _code,
            autofocus: true,
            enabled: phase == DisplayPairingPhase.enterCode,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            maxLength: DisplayPairing.codeLength,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w700,
              letterSpacing: 8,
            ),
            decoration: const InputDecoration(
              hintText: '000000',
              counterText: '',
              border: OutlineInputBorder(),
            ),
            onSubmitted: _s.submit,
          ),
          if (expires != null) ...[
            const SizedBox(height: 6),
            Text(
              codeExpired
                  ? 'This code has expired.'
                  : 'Code expires in ${_left(expires)}',
              textAlign: TextAlign.center,
              style: TextStyle(color: p.textMuted, fontSize: 13),
            ),
          ],
        ]);
      case DisplayPairingPhase.failed:
      case DisplayPairingPhase.done:
        break;
    }

    final String? error = _s.error;
    if (error != null) {
      children.addAll([
        const SizedBox(height: 10),
        Text(
          error,
          key: const ValueKey('pairing-error'),
          textAlign: TextAlign.center,
          style: TextStyle(color: p.danger, fontWeight: FontWeight.w600),
        ),
      ]);
    }

    children.addAll([
      const SizedBox(height: 18),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: 10,
        runSpacing: 8,
        children: [
          OutlinedButton(
            onPressed: widget.onCancel,
            child: const Text('Cancel'),
          ),
          if (phase == DisplayPairingPhase.failed || codeExpired)
            FilledButton.icon(
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Request a new code'),
              onPressed: _newCode,
            )
          else ...[
            if (phase != DisplayPairingPhase.requesting)
              TextButton(
                onPressed: _newCode,
                child: const Text('Request a new code'),
              ),
            if (phase == DisplayPairingPhase.enterCode ||
                phase == DisplayPairingPhase.verifying)
              FilledButton(
                onPressed: phase == DisplayPairingPhase.enterCode
                    ? () => _s.submit(_code.text)
                    : null,
                child: Text(unpair ? 'Unpair' : 'Pair'),
              ),
          ],
        ],
      ),
    ]);

    if (tillGone) {
      // The shopkeeper's way out when the till is gone for good; a long
      // press, so a customer tapping around doesn't find it.
      children.addAll([
        const SizedBox(height: 14),
        GestureDetector(
          key: const ValueKey('forget-till-hold'),
          onLongPress: () => unawaited(_s.forgetWithoutTill()),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              border: Border.all(color: p.border),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              'Till gone for good? Press and hold here to unpair this '
              'screen without it.',
              textAlign: TextAlign.center,
              style: TextStyle(color: p.textMuted, fontSize: 13),
            ),
          ),
        ),
      ]);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

/// Pairs this screen with [tillId] (or unpairs it, [kind]): asks the till,
/// whose screen then shows a one-time code, and takes that code here.
/// True once the till accepted it.
Future<bool> showDisplayPairingDialog(
  BuildContext context,
  String tillId, {
  PairingKind kind = PairingKind.pair,
}) async {
  final DisplayPairingSession session = DisplayPairingSession(
    tillId: tillId,
    kind: kind,
    displayName: displayDeviceName(),
  )..start();
  final String tillName = CustomerDisplay.tillById(tillId)?.name ?? 'the till';
  final bool? done = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      key: ValueKey(
        kind == PairingKind.pair
            ? 'display-pair-dialog'
            : 'display-unpair-dialog',
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          child: PairingCodePanel(
            session: session,
            tillName: tillName,
            onDone: () => Navigator.of(ctx).pop(true),
            onCancel: () {
              session.cancel();
              Navigator.of(ctx).pop(false);
            },
          ),
        ),
      ),
    ),
  );
  session.dispose();
  return done == true;
}

/// Asks [tillId]'s till to unpair this display, with the code it shows.
/// True once unpaired.
Future<bool> showUnpairDialog(BuildContext context, String tillId) =>
    showDisplayPairingDialog(context, tillId, kind: PairingKind.unpair);
