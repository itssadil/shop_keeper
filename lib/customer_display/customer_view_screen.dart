import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shopkeeper/customer_display/customer_display_service.dart';
import 'package:shopkeeper/customer_display/customer_display_snapshot.dart';
import 'package:shopkeeper/customer_display/display_pairing.dart';
import 'package:shopkeeper/customer_display/pairing_widgets.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/payments/payment_qr.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/tills/till_service.dart';
import 'package:shopkeeper/widgets/store_logo.dart';

/// The customer-facing screen: a read-only, live copy of one till's sale.
///
/// Opened at `/customer-view?tillId=…` (a browser tab or window, e.g. on a
/// second monitor) or from Profile → Customer display. It only ever shows
/// what the customer is paying for: no editing, refunds, costs or stock.
///
/// A display shows a till only once that till accepted a one-time code
/// (see [DisplayPairing]); closing a paired display needs a code too. The
/// till's own device ("Show on this device") needs no code.
class CustomerViewScreen extends StatefulWidget {
  const CustomerViewScreen({super.key, this.tillId});

  /// The till to show; null or empty uses this device's saved pairing.
  final String? tillId;

  /// From this width (laptop, tablet) the shop's branding sits on the left
  /// (65%) and the sale on the right (35%); narrower screens show one
  /// column.
  static const double wideWidth = 900;

  /// The branding and sale columns' shares of a wide screen.
  static const int brandFlex = 13;
  static const int saleFlex = 7;

  /// Product names in the sale list.
  static const double lineTitleSize = 16;

  /// Shown under the shop name when the store has no address.
  static const String defaultDescription = 'Thank you for shopping with us.';

  @override
  State<CustomerViewScreen> createState() => _CustomerViewScreenState();
}

class _CustomerViewScreenState extends State<CustomerViewScreen> {
  CustomerDisplay get _hub => CustomerDisplay.instance;

  String _tillId = '';
  CustomerDisplayFeed? _feed;
  final ScrollController _scroll = ScrollController();
  final TextEditingController _code = TextEditingController();
  String? _codeError;
  String? _notice;

  /// Pairing with [_tillId] (waiting for the till's code).
  DisplayPairingSession? _session;

  /// This device is [_tillId]'s till: show its own sale, no code needed.
  bool _mirror = false;
  PairingSubscription? _removalSub;
  bool _closing = false;

  /// "Thank you" is on screen: set when a paid sale arrives and cleared by
  /// this screen's own timer, so devices with different clocks agree.
  bool _thanking = false;
  String _thankYouKey = '';
  Timer? _thankYouTimer;
  int _lastLineCount = 0;

  /// The line that changed last, marked on screen until the next change.
  List<CustomerDisplayLine> _lastLines = const [];
  _Highlight? _highlight;
  final GlobalKey _highlightKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    final CustomerDisplaySettings saved = _hub.settings;
    final String requested = widget.tillId?.trim() ?? '';
    _tillId = requested.isNotEmpty ? requested : saved.pairedTillId;
    // Paired by code first: this screen was made a customer display for
    // that till (even when it is also this device's own till).
    if (saved.isPaired && saved.pairedTillId == _tillId) {
      _startFeed();
    } else if (_tillId.isNotEmpty && _isOwnTill(_tillId)) {
      _mirror = true;
      _startFeed();
    } else if (_tillId.isEmpty) {
      // Choose a till below.
    } else if (_tillKnown) {
      // Opening a link (or a pairing saved before codes existed) asks that
      // till for a code.
      _beginPairing(_tillId);
    }
    // While this screen is a customer display, this app run doesn't answer
    // pairing requests as a till.
    if (!_mirror) _suspendTill(true);
  }

  bool _tillSuspended = false;

  void _suspendTill(bool on) {
    if (on == _tillSuspended) return;
    _tillSuspended = on;
    on
        ? DisplayPairing.instance.suspendTill()
        : DisplayPairing.instance.resumeTill();
  }

  /// This app, on this device, is ringing up sales on [tillId] right now.
  bool _isOwnTill(String tillId) =>
      _hub.actingAsTill && TillService.instance.activeTill?.id == tillId;

  bool get _tillKnown =>
      _tillId.isNotEmpty &&
      (TillService.instance.tills.isEmpty ||
          CustomerDisplay.tillById(_tillId) != null);

  String get _tillName => CustomerDisplay.tillById(_tillId)?.name ?? 'the till';

  void _startFeed() {
    _feed?.dispose();
    _feed = null;
    _removalSub?.cancel();
    _removalSub = null;
    _thanking = false;
    _thankYouTimer?.cancel();
    _thankYouKey = '';
    _lastLineCount = 0;
    _lastLines = const [];
    _highlight = null;
    if (!_tillKnown) return;
    final CustomerDisplayFeed feed = CustomerDisplayFeed(
      _tillId,
      // A paired display only follows the till, never its own run.
      includeThisDevice: _mirror || DisplayPairing.tillAndDisplayShareRun,
    )..start();
    feed.snapshot.addListener(_onSnapshot);
    _feed = feed;
    if (!_mirror) {
      _removalSub = listenForRemoval(_tillId, _onRemovedByTill);
      // A reload of this tab opens the Customer View again.
      _hub.markTabAs(CustomerDisplay.tabRoleDisplay);
    }
  }

  void _onSnapshot() {
    final CustomerDisplaySnapshot? s = _feed?.snapshot.value;
    if (s == null) return;
    if (!_mirror && _removedIn(s)) {
      _onRemovedByTill();
      return;
    }
    if (s.phase == CustomerDisplayPhase.completed) {
      final String key = '${s.publisherId}:${s.seq}';
      if (key != _thankYouKey) {
        _thankYouKey = key;
        _thanking = true;
        _thankYouTimer?.cancel();
        _thankYouTimer = Timer(CustomerDisplay.thankYouTime, () {
          if (mounted) setState(() => _thanking = false);
        });
      }
    }
    final bool active = s.phase == CustomerDisplayPhase.active;
    final _Highlight? changed = active
        ? changedLine(_lastLines, s.lines)
        : null;
    if (!active) {
      _highlight = null;
    } else if (changed != null) {
      _highlight = changed;
    } else if (s.lines.length != _lastLines.length) {
      _highlight = null; // a line was taken off
    }
    // Follow the line the cashier just scanned or changed.
    if (changed != null || s.lines.length > _lastLineCount) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final BuildContext? row = _highlightKey.currentContext;
        if (row != null) {
          Scrollable.ensureVisible(
            row,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          );
        } else if (_scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          );
        }
      });
    }
    _lastLineCount = s.lines.length;
    _lastLines = s.lines;
  }

  /// The till sent an update after this display was paired, and no longer
  /// lists it: it was removed there (force unpair) while this display was
  /// off or out of reach.
  bool _removedIn(CustomerDisplaySnapshot s) {
    final List<String>? displays = s.displays;
    final DateTime? pairedAt = _hub.settings.pairedAt;
    if (displays == null || pairedAt == null) return false;
    // Only the till decides; this app run's own carts never count.
    if (s.publisherId == _hub.publisherId &&
        !DisplayPairing.tillAndDisplayShareRun) {
      return false;
    }
    // A list older than this pairing (another copy of the same till, or
    // an older till) never removes it.
    final DateTime? changedAt = s.displaysAt;
    if (changedAt == null || !changedAt.isAfter(pairedAt)) return false;
    return !displays.contains(_hub.displayId);
  }

  Future<void> _onRemovedByTill() async {
    if (_mirror || _closing) return;
    _closing = true;
    await _hub.unpair();
    if (!mounted) return;
    setState(() {
      _feed?.dispose();
      _feed = null;
      _removalSub?.cancel();
      _removalSub = null;
      _notice = '$_tillName removed this display. Pair it again to continue.';
      _tillId = '';
      _closing = false;
    });
  }

  void _beginPairing(String tillId) {
    _session?.dispose();
    _session = DisplayPairingSession(
      tillId: tillId,
      kind: PairingKind.pair,
      displayName: displayDeviceName(),
    )..start();
  }

  void _pair(String id) {
    final String clean = id.trim();
    if (clean.isEmpty) return;
    if (CustomerDisplay.tillById(clean) == null &&
        TillService.instance.tills.isNotEmpty) {
      setState(() => _codeError = 'No till has the code "$clean".');
      return;
    }
    setState(() {
      _codeError = null;
      _notice = null;
      _tillId = clean;
      if (_isOwnTill(clean)) {
        _mirror = true;
        _suspendTill(false);
        _startFeed();
      } else {
        _beginPairing(clean);
      }
    });
  }

  void _paired() {
    setState(() {
      _session?.dispose();
      _session = null;
      _startFeed();
    });
  }

  void _cancelPairing() {
    _session?.cancel();
    setState(() {
      _session?.dispose();
      _session = null;
      _tillId = '';
    });
  }

  /// Leaving a paired display unpairs it, with the till's code.
  Future<void> _close() async {
    final CustomerDisplaySettings s = _hub.settings;
    if (!_mirror && s.isPaired && s.pairedTillId == _tillId && _feed != null) {
      if (CustomerDisplay.tillById(_tillId) == null &&
          TillService.instance.tills.isNotEmpty) {
        // The till was removed from the store: nothing to ask.
        await _hub.unpair();
      } else {
        final bool unpaired = await showUnpairDialog(context, _tillId);
        if (!unpaired || !mounted) return;
      }
    }
    _leave();
  }

  void _leave() {
    final NavigatorState nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      nav.pushNamedAndRemoveUntil(AppRoutes.home, (_) => false);
    }
  }

  @override
  void dispose() {
    _suspendTill(false);
    _feed?.dispose();
    _session?.cancel();
    _session?.dispose();
    _removalSub?.cancel();
    _thankYouTimer?.cancel();
    _scroll.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final CustomerDisplayFeed? feed = _feed;
    final DisplayPairingSession? session = _session;
    final Widget body;
    if (session != null) {
      body = Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: PairingCodePanel(
              key: ObjectKey(session),
              session: session,
              tillName: _tillName,
              onDone: _paired,
              onCancel: _cancelPairing,
            ),
          ),
        ),
      );
    } else if (feed == null) {
      body = _PairPrompt(
        requestedId: _tillId,
        code: _code,
        error: _codeError,
        notice: _notice,
        onPair: _pair,
        onClose: _leave,
      );
    } else {
      body = AnimatedBuilder(
        animation: Listenable.merge([
          feed.snapshot,
          feed.status,
          _hub.settingsChanged,
          StoreProfileState.notifier,
        ]),
        builder: (context, _) => _buildLive(context, feed),
      );
    }
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(child: body),
    );
  }

  Widget _buildLive(BuildContext context, CustomerDisplayFeed feed) {
    final CustomerDisplaySnapshot? s = feed.snapshot.value;
    final Till? till = CustomerDisplay.tillById(_tillId);
    final String tillName = s?.tillName.isNotEmpty == true
        ? s!.tillName
        : (till?.name ?? 'Till');
    final String storeName = s?.storeName.isNotEmpty == true
        ? s!.storeName
        : StoreProfileState.current.name;
    // The till's logo; before its first update, this store's own.
    final String logoUrl = s != null ? s.logoUrl : StoreLogo.current().url;

    final bool thanking =
        s != null && s.phase == CustomerDisplayPhase.completed && _thanking;
    final String message = s?.welcomeMessage.isNotEmpty == true
        ? s!.welcomeMessage
        : _hub.settings.welcomeMessage;
    final String description = s != null
        ? s.storeDescription
        : StoreProfileState.current.address.trim();
    final bool waiting = feed.status.value != DisplayLinkStatus.live;
    final bool welcome =
        s == null ||
        s.phase == CustomerDisplayPhase.idle ||
        (s.phase == CustomerDisplayPhase.completed && !thanking);

    Widget body(bool wide) {
      if (welcome) {
        // Wide: the branding panel already greets; this side just waits.
        if (wide) return _WaitingForItems(tillName: tillName, waiting: waiting);
        return _Welcome(
          storeName: storeName,
          logoUrl: logoUrl,
          message: message,
          tillName: tillName,
          waiting: waiting,
        );
      }
      if (thanking) return _ThankYou(snapshot: s);
      return _SaleView(
        snapshot: s,
        scroll: _scroll,
        highlight: _highlight,
        highlightKey: _highlightKey,
        showPayQr: !wide,
      );
    }

    Widget switcher(Widget child) => AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      child: KeyedSubtree(key: ValueKey(child.runtimeType), child: child),
    );

    return Column(
      children: [
        _TopBar(tillName: tillName, status: feed.status.value, onClose: _close),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              if (box.maxWidth < CustomerViewScreen.wideWidth) {
                return switcher(body(false));
              }
              // Laptop / tablet: the shop on the left, the sale on the right.
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: CustomerViewScreen.brandFlex,
                    child: _BrandPanel(
                      storeName: storeName,
                      logoUrl: logoUrl,
                      message: message,
                      description: description,
                      payment: s != null && s.showsPayQr && !thanking
                          ? s
                          : null,
                    ),
                  ),
                  Expanded(
                    flex: CustomerViewScreen.saleFlex,
                    child: switcher(body(true)),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// The line that changed from [before] to [after]: a new line ("Added") or
/// one whose quantity or price changed ("Updated"). Null when nothing was
/// added or changed (e.g. a line was taken off), and on a display's first
/// look at a sale already under way.
@visibleForTesting
({int index, bool added})? changedLine(
  List<CustomerDisplayLine> before,
  List<CustomerDisplayLine> after,
) {
  if (after.length < before.length) return null;
  if (before.isEmpty && after.length > 1) return null;
  final Set<String> known = {for (final CustomerDisplayLine l in before) l.key};
  for (int i = 0; i < after.length; i++) {
    final CustomerDisplayLine now = after[i];
    if (i >= before.length || before[i].key != now.key) {
      return (index: i, added: !known.contains(now.key));
    }
    final CustomerDisplayLine was = before[i];
    if (was.quantity != now.quantity ||
        (was.lineTotal - now.lineTotal).abs() > 0.004) {
      return (index: i, added: false);
    }
  }
  return null;
}

// -----------------------------------------------------------------------------
// Parts
// -----------------------------------------------------------------------------

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.tillName,
    required this.status,
    required this.onClose,
  });

  final String tillName;
  final DisplayLinkStatus status;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final (String label, Color color, IconData icon) = switch (status) {
      DisplayLinkStatus.live => ('Live · $tillName', p.success, Icons.circle),
      DisplayLinkStatus.waiting => (
        'Waiting for $tillName',
        p.warning,
        Icons.hourglass_empty,
      ),
      DisplayLinkStatus.offline => (
        'Offline · $tillName',
        p.danger,
        Icons.cloud_off,
      ),
    };
    // The shop's name and logo are in the branding panel; the bar only
    // says whether the display is live.
    return Container(
      key: const ValueKey('customer-view-bar'),
      padding: const EdgeInsets.fromLTRB(20, 6, 8, 6),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Semantics(
                label: 'Display status: $label',
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 12, color: color),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          label,
                          key: const ValueKey('customer-view-till'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: color,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // For the shopkeeper only: a long press, so a customer tapping
          // the screen doesn't close it.
          GestureDetector(
            onLongPress: onClose,
            child: Tooltip(
              // Hover only: a long press belongs to the close gesture.
              triggerMode: TooltipTriggerMode.manual,
              message: 'Press and hold to close the customer view',
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Icon(Icons.close, size: 18, color: p.textMuted),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The welcome message as an offer banner ("Eid Mubarak. 5% off …"): a
/// lightly tinted card with a thin border, part of the panel rather than a
/// glowing pill, at most [maxWidth] wide.
class _PromoCard extends StatelessWidget {
  const _PromoCard({required this.message, this.fontSize = 18});

  final String message;
  final double fontSize;

  static const double maxWidth = 520;
  static const double radius = 14;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final Color accent = p.primary;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: maxWidth),
        child: Container(
          key: const ValueKey('customer-view-promo'),
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: dark ? 0.10 : 0.06),
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: accent.withValues(alpha: dark ? 0.32 : 0.22),
            ),
          ),
          child: Row(
            children: [
              Container(
                key: const ValueKey('customer-view-promo-badge'),
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: dark ? 0.18 : 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.local_offer_rounded,
                  key: const ValueKey('customer-view-promo-icon'),
                  color: accent,
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  message,
                  key: const ValueKey('customer-view-promo-text'),
                  style: TextStyle(
                    fontSize: fontSize,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: p.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: dark ? 0.16 : 0.10),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'OFFER',
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The chosen payment method's QR code with the amount to pay.
class _PayQrCard extends StatelessWidget {
  const _PayQrCard({required this.snapshot, required this.qrSize});

  final CustomerDisplaySnapshot snapshot;
  final double qrSize;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final CustomerDisplaySnapshot s = snapshot;
    return Column(
      key: const ValueKey('customer-view-pay-qr'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              PaymentMethods.iconFor(s.payMethod),
              color: p.primary,
              size: 26,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Scan to pay with ${s.payMethod}',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: p.textPrimary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(qrSize * 0.06),
            border: Border.all(color: p.border, width: 2),
          ),
          child: PaymentQrView(
            data: s.payQr,
            imageUrl: s.payQrImage,
            size: qrSize,
          ),
        ),
        const SizedBox(height: 16),
        Text('Amount', style: TextStyle(fontSize: 16, color: p.textMuted)),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            s.money(s.grandTotal),
            key: const ValueKey('customer-view-pay-qr-amount'),
            style: TextStyle(
              fontSize: 34,
              fontWeight: FontWeight.w900,
              color: p.primary,
            ),
          ),
        ),
      ],
    );
  }
}

/// Wide screens: the shop's logo, name, offer and a short line about it,
/// always on the left; the payment QR code instead while the cashier has a
/// method with one chosen. Scrolls when the screen is short.
class _BrandPanel extends StatelessWidget {
  const _BrandPanel({
    required this.storeName,
    required this.logoUrl,
    required this.message,
    required this.description,
    this.payment,
  });

  final String storeName;
  final String logoUrl;
  final String message;
  final String description;

  /// A sale whose chosen payment method has a QR code.
  final CustomerDisplaySnapshot? payment;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final String about = description.isEmpty
        ? CustomerViewScreen.defaultDescription
        : description;
    final CustomerDisplaySnapshot? pay = payment;
    return DecoratedBox(
      key: const ValueKey('customer-view-brand'),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(right: BorderSide(color: p.border)),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          // The QR as large as fits, leaving room for its caption.
          final double qrSize = [
            box.maxWidth - 56,
            box.maxHeight - 190,
            360.0,
          ].reduce((a, b) => a < b ? a : b).clamp(120.0, 360.0);
          return SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (box.maxHeight - 48).clamp(0, double.infinity),
              ),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: pay != null
                    ? Center(
                        key: const ValueKey('brand-pay'),
                        child: _PayQrCard(snapshot: pay, qrSize: qrSize),
                      )
                    : Column(
                        key: const ValueKey('brand-shop'),
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          StoreLogo(
                            url: logoUrl,
                            storeName: storeName,
                            size: 112,
                          ),
                          const SizedBox(height: 20),
                          Text(
                            'Welcome to',
                            style: TextStyle(fontSize: 20, color: p.textMuted),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            storeName.isEmpty ? 'our shop' : storeName,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 36,
                              height: 1.15,
                              fontWeight: FontWeight.w900,
                              color: p.textPrimary,
                            ),
                          ),
                          if (message.isNotEmpty) ...[
                            const SizedBox(height: 22),
                            _PromoCard(message: message),
                          ],
                          const SizedBox(height: 18),
                          Text(
                            about,
                            textAlign: TextAlign.center,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 16, color: p.textMuted),
                          ),
                        ],
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Wide screens, no sale yet: the right side waits for the first item.
class _WaitingForItems extends StatelessWidget {
  const _WaitingForItems({required this.tillName, required this.waiting});

  final String tillName;
  final bool waiting;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.shopping_basket_outlined,
              size: 64,
              color: p.textMuted.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 16),
            Text(
              waiting
                  ? 'Connecting to $tillName…'
                  : 'Your items will appear here as they are scanned.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 20, color: p.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({
    required this.storeName,
    required this.logoUrl,
    required this.message,
    required this.tillName,
    required this.waiting,
  });

  final String storeName;
  final String logoUrl;
  final String message;
  final String tillName;
  final bool waiting;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            StoreLogo(url: logoUrl, storeName: storeName, size: 96),
            const SizedBox(height: 18),
            Text(
              'Welcome to',
              style: TextStyle(fontSize: 22, color: p.textMuted),
            ),
            const SizedBox(height: 4),
            Text(
              storeName.isEmpty ? 'our shop' : storeName,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 44,
                fontWeight: FontWeight.w900,
                color: p.textPrimary,
              ),
            ),
            if (message.isNotEmpty) ...[
              const SizedBox(height: 22),
              _PromoCard(message: message, fontSize: 19),
            ],
            const SizedBox(height: 26),
            Text(
              waiting
                  ? 'Connecting to $tillName…'
                  : 'Your items will appear here as they are scanned.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, color: p.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

/// The line that changed last: its place in the sale, and whether it was
/// new.
typedef _Highlight = ({int index, bool added});

class _SaleView extends StatelessWidget {
  const _SaleView({
    required this.snapshot,
    required this.scroll,
    required this.highlight,
    required this.highlightKey,
    required this.showPayQr,
  });

  final CustomerDisplaySnapshot snapshot;
  final ScrollController scroll;
  final _Highlight? highlight;
  final GlobalKey highlightKey;

  /// Narrow screens have no branding panel: the payment QR code sits above
  /// the totals instead.
  final bool showPayQr;

  @override
  Widget build(BuildContext context) {
    // The items scroll above the totals; on a short screen the totals
    // scroll too (up to 70% of the height), so nothing overflows and
    // "Total to pay" stays on screen.
    return LayoutBuilder(
      builder: (context, box) => Column(
        children: [
          Expanded(
            child: _ItemList(
              snapshot: snapshot,
              scroll: scroll,
              highlight: highlight,
              highlightKey: highlightKey,
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight * 0.7),
            child: _Totals(
              snapshot: snapshot,
              qr: showPayQr && snapshot.showsPayQr
                  ? _InlinePayQr(snapshot: snapshot)
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// Narrow screens: the payment QR code beside its caption.
class _InlinePayQr extends StatelessWidget {
  const _InlinePayQr({required this.snapshot});

  final CustomerDisplaySnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    return Padding(
      key: const ValueKey('customer-view-pay-qr'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          PaymentQrView(
            data: snapshot.payQr,
            imageUrl: snapshot.payQrImage,
            size: 132,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              'Scan to pay with ${snapshot.payMethod}',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: p.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ItemList extends StatefulWidget {
  const _ItemList({
    required this.snapshot,
    required this.scroll,
    required this.highlight,
    required this.highlightKey,
  });

  final CustomerDisplaySnapshot snapshot;
  final ScrollController scroll;
  final _Highlight? highlight;
  final GlobalKey highlightKey;

  @override
  State<_ItemList> createState() => _ItemListState();
}

class _ItemListState extends State<_ItemList> {
  /// Items are hidden above the top: the top edge fades out, so no row is
  /// left awkwardly half cut.
  bool _cut = false;

  bool _onScroll(ScrollMetrics m) {
    final bool cut = m.pixels > 2;
    if (cut != _cut) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && cut != _cut) setState(() => _cut = cut);
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final CustomerDisplaySnapshot s = widget.snapshot;
    final _Highlight? h = widget.highlight;
    // A plain list (a sale has tens of lines, not thousands), so the line
    // that changed can always be scrolled into view.
    final Widget list = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _onScroll(n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _onScroll(n.metrics),
        child: ListView(
          key: const ValueKey('customer-view-items'),
          controller: widget.scroll,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          children: [
            for (int i = 0; i < s.lines.length; i++)
              _LineRow(
                key: h?.index == i ? widget.highlightKey : null,
                snapshot: s,
                line: s.lines[i],
                mark: h?.index == i ? (h!.added ? 'Added' : 'Updated') : null,
              ),
          ],
        ),
      ),
    );
    // Always the same widgets, so the list keeps its place when the fade
    // comes and goes.
    return ShaderMask(
      key: const ValueKey('customer-view-items-fade'),
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          _cut ? const Color(0x00000000) : const Color(0xFF000000),
          const Color(0xFF000000),
        ],
        stops: [0, (36 / rect.height).clamp(0.0, 1.0)],
      ).createShader(rect),
      child: list,
    );
  }
}

class _LineRow extends StatelessWidget {
  const _LineRow({
    super.key,
    required this.snapshot,
    required this.line,
    this.mark,
  });

  final CustomerDisplaySnapshot snapshot;
  final CustomerDisplayLine line;

  /// "Added" / "Updated" on the line that changed last.
  final String? mark;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final CustomerDisplaySnapshot s = snapshot;
    final CustomerDisplayLine l = line;
    final bool discounted = l.lineDiscount > 0.004;
    final bool marked = mark != null;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      margin: const EdgeInsets.symmetric(vertical: 1),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: marked ? p.primarySoft : p.background.withValues(alpha: 0),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: marked ? p.primary : p.border.withValues(alpha: 0),
          width: 1.5,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        l.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        key: const ValueKey('customer-view-line-name'),
                        style: TextStyle(
                          fontSize: CustomerViewScreen.lineTitleSize,
                          height: 1.2,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    if (marked) ...[
                      const SizedBox(width: 8),
                      Container(
                        key: const ValueKey('customer-view-line-mark'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: p.primary,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          mark!,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: p.onPrimary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    Text(
                      '${l.quantity} × ${s.money(l.unitPrice)}',
                      style: TextStyle(fontSize: 13, color: p.textMuted),
                    ),
                    if (discounted)
                      Text(
                        'Discount −${s.money(l.lineDiscount)}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: p.success,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (discounted)
                Text(
                  s.money(l.grossTotal),
                  key: ValueKey('customer-view-line-was-${l.key}'),
                  style: TextStyle(
                    fontSize: 12,
                    color: p.textMuted,
                    decoration: TextDecoration.lineThrough,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              Text(
                s.money(l.lineTotal),
                key: ValueKey('customer-view-line-total-${l.key}'),
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: p.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Totals extends StatelessWidget {
  const _Totals({required this.snapshot, this.qr});

  final CustomerDisplaySnapshot snapshot;

  /// Narrow screens: the payment QR code, above the breakdown.
  final Widget? qr;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final CustomerDisplaySnapshot s = snapshot;
    Widget row(String label, String value, {Color? color, Key? key}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 18, color: color ?? p.textMuted),
            ),
          ),
          Text(
            value,
            key: key,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: color ?? p.textPrimary,
            ),
          ),
        ],
      ),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(22, 16, 22, 18),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The breakdown scrolls on a short screen; "Total to pay" stays.
          Flexible(
            child: SingleChildScrollView(
              key: const ValueKey('customer-view-totals'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ?qr,
                  row('Items', '${s.itemCount}'),
                  row('Subtotal', s.money(s.subtotal)),
                  // Every discount in one line: item and sale discounts.
                  if (s.discounts > 0.004)
                    row(
                      'Total discount',
                      '−${s.money(s.discounts)}',
                      color: p.success,
                      key: const ValueKey('customer-view-total-discount'),
                    ),
                  if (s.tax > 0.004 || s.taxLabel.isNotEmpty)
                    row(
                      s.taxLabel.isEmpty ? 'Tax' : s.taxLabel,
                      s.money(s.tax),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: p.primary,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Total to pay',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: p.onPrimary,
                    ),
                  ),
                ),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      s.money(s.grandTotal),
                      style: TextStyle(
                        fontSize: 36,
                        fontWeight: FontWeight.w900,
                        color: p.onPrimary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ThankYou extends StatelessWidget {
  const _ThankYou({required this.snapshot});

  final CustomerDisplaySnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final CustomerDisplaySnapshot s = snapshot;
    final TextStyle line = TextStyle(fontSize: 22, color: p.textPrimary);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_rounded, size: 88, color: p.success),
            const SizedBox(height: 14),
            Text(
              'Thank you!',
              style: TextStyle(
                fontSize: 46,
                fontWeight: FontWeight.w900,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Payment received',
              style: TextStyle(fontSize: 22, color: p.textMuted),
            ),
            const SizedBox(height: 24),
            Text('Total paid: ${s.money(s.grandTotal)}', style: line),
            if (s.paymentMethod.isNotEmpty)
              Text('Paid by ${s.paymentMethod}', style: line),
            if (s.change > 0.004)
              Text(
                'Your change: ${s.money(s.change)}',
                style: line.copyWith(fontWeight: FontWeight.w800),
              ),
            if (s.discounts > 0.004)
              Text(
                'You saved ${s.money(s.discounts)}',
                style: line.copyWith(color: p.success),
              ),
            if (s.receiptNumber.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Receipt ${s.receiptNumber}',
                style: TextStyle(fontSize: 16, color: p.textMuted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// No till chosen yet, or the chosen one no longer exists.
class _PairPrompt extends StatelessWidget {
  const _PairPrompt({
    required this.requestedId,
    required this.code,
    required this.error,
    this.notice,
    required this.onPair,
    required this.onClose,
  });

  final String requestedId;
  final TextEditingController code;
  final String? error;

  /// Why the display is back here (e.g. the till removed it).
  final String? notice;
  final ValueChanged<String> onPair;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final List<Till> tills = TillService.instance.tills;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(Icons.connected_tv_rounded, size: 56, color: p.primary),
              const SizedBox(height: 12),
              Text(
                requestedId.isEmpty
                    ? 'Pair this customer display'
                    : 'Till not found',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                requestedId.isEmpty
                    ? 'Choose the till whose sales this screen should show. That till then shows a one-time code to enter here.'
                    : 'No till of this store has the code "$requestedId". '
                          'It may have been removed. Choose a till below.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, color: p.textMuted),
              ),
              if (notice != null) ...[
                const SizedBox(height: 12),
                Text(
                  notice!,
                  key: const ValueKey('pair-notice'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: p.warning,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              for (final Till t in tills)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.point_of_sale),
                    label: Text('${t.name}  ·  ${t.id}'),
                    onPressed: () => onPair(t.id),
                  ),
                ),
              const SizedBox(height: 8),
              TextField(
                controller: code,
                decoration: InputDecoration(
                  labelText: 'Or enter a till code',
                  hintText: 'e.g. k3v9x2ab',
                  errorText: error,
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: onPair,
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () => onPair(code.text),
                child: const Text('Pair'),
              ),
              TextButton(onPressed: onClose, child: const Text('Back')),
            ],
          ),
        ),
      ),
    );
  }
}
