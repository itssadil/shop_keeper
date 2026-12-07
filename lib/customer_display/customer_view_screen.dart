import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shopkeeper/customer_display/customer_display_service.dart';
import 'package:shopkeeper/customer_display/customer_display_snapshot.dart';
import 'package:shopkeeper/customer_display/display_pairing.dart';
import 'package:shopkeeper/customer_display/pairing_widgets.dart';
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
  /// and the sale on the right.
  static const double wideWidth = 760;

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
    // Follow the newest item as the cashier scans.
    if (s.lines.length > _lastLineCount) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          );
        }
      });
    }
    _lastLineCount = s.lines.length;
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
      return _SaleView(snapshot: s, scroll: _scroll);
    }

    Widget switcher(Widget child) => AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      child: KeyedSubtree(key: ValueKey(child.runtimeType), child: child),
    );

    return Column(
      children: [
        _TopBar(
          storeName: storeName,
          logoUrl: logoUrl,
          tillName: tillName,
          status: feed.status.value,
          onClose: _close,
        ),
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
                    flex: 2,
                    child: _BrandPanel(
                      storeName: storeName,
                      logoUrl: logoUrl,
                      message: message,
                      description: description,
                    ),
                  ),
                  Expanded(flex: 3, child: switcher(body(true))),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// Parts
// -----------------------------------------------------------------------------

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.storeName,
    required this.logoUrl,
    required this.tillName,
    required this.status,
    required this.onClose,
  });

  final String storeName;
  final String logoUrl;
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
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 8, 10),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: Row(
        children: [
          StoreLogo(url: logoUrl, storeName: storeName, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              storeName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: p.textPrimary,
              ),
            ),
          ),
          Semantics(
            label: 'Display status: $label',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 12, color: color),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: color,
                      fontSize: 13,
                    ),
                  ),
                ],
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

/// Wide screens: the shop's logo, name, welcome message and a short line
/// about it, always on the left. Scrolls when the screen is short.
class _BrandPanel extends StatelessWidget {
  const _BrandPanel({
    required this.storeName,
    required this.logoUrl,
    required this.message,
    required this.description,
  });

  final String storeName;
  final String logoUrl;
  final String message;
  final String description;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final String about = description.isEmpty
        ? CustomerViewScreen.defaultDescription
        : description;
    return DecoratedBox(
      key: const ValueKey('customer-view-brand'),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(right: BorderSide(color: p.border)),
      ),
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (box.maxHeight - 48).clamp(0, double.infinity),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                StoreLogo(url: logoUrl, storeName: storeName, size: 112),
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
                  const SizedBox(height: 18),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: p.primarySoft,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      message,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: p.primary,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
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
              const SizedBox(height: 18),
              Container(
                constraints: const BoxConstraints(maxWidth: 640),
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: p.primarySoft,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: p.primary,
                  ),
                ),
              ),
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

class _SaleView extends StatelessWidget {
  const _SaleView({required this.snapshot, required this.scroll});

  final CustomerDisplaySnapshot snapshot;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    // The items scroll above the totals; on a short screen the totals
    // scroll too (up to 70% of the height), so nothing overflows and
    // "Total to pay" stays on screen.
    return LayoutBuilder(
      builder: (context, box) => Column(
        children: [
          Expanded(
            child: _ItemList(snapshot: snapshot, scroll: scroll),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight * 0.7),
            child: _Totals(snapshot: snapshot),
          ),
        ],
      ),
    );
  }
}

class _ItemList extends StatelessWidget {
  const _ItemList({required this.snapshot, required this.scroll});

  final CustomerDisplaySnapshot snapshot;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final CustomerDisplaySnapshot s = snapshot;
    return ListView.separated(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      itemCount: s.lines.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: p.border),
      itemBuilder: (context, i) {
        final CustomerDisplayLine l = s.lines[i];
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l.name,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${l.quantity} × ${s.money(l.unitPrice)}',
                      style: TextStyle(fontSize: 17, color: p.textMuted),
                    ),
                    if (l.lineDiscount > 0.004)
                      Text(
                        'Discount −${s.money(l.lineDiscount)}',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: p.success,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                s.money(l.lineTotal),
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: p.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Totals extends StatelessWidget {
  const _Totals({required this.snapshot});

  final CustomerDisplaySnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final CustomerDisplaySnapshot s = snapshot;
    Widget row(String label, String value, {Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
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
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: color ?? p.textPrimary,
            ),
          ),
        ],
      ),
    );

    final String cartOff = s.cartDiscountNames.isEmpty
        ? ''
        : ' (${s.cartDiscountNames.join(', ')})';
    return Container(
      padding: const EdgeInsets.all(22),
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
                  row('Items', '${s.itemCount}'),
                  row('Subtotal', s.money(s.subtotal)),
                  if (s.lineDiscounts > 0.004)
                    row(
                      'Item discounts',
                      '−${s.money(s.lineDiscounts)}',
                      color: p.success,
                    ),
                  if (s.cartDiscount > 0.004)
                    row(
                      'Discount$cartOff',
                      '−${s.money(s.cartDiscount)}',
                      color: p.success,
                    ),
                  // A total only when both kinds of discount are on the sale.
                  if (s.lineDiscounts > 0.004 && s.cartDiscount > 0.004)
                    row(
                      'Total discount',
                      '−${s.money(s.discounts)}',
                      color: p.success,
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
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(16),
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
                Text(
                  s.money(s.grandTotal),
                  style: TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.w900,
                    color: p.onPrimary,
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
