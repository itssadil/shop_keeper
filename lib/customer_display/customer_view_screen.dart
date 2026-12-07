import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shopkeeper/customer_display/customer_display_service.dart';
import 'package:shopkeeper/customer_display/customer_display_snapshot.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/tills/till_service.dart';

/// The customer-facing screen: a read-only, live copy of one till's sale.
///
/// Opened at `/customer-view?tillId=…` (a browser tab or window, e.g. on a
/// second monitor) or from Profile → Customer display. It only ever shows
/// what the customer is paying for: no editing, refunds, costs or stock.
class CustomerViewScreen extends StatefulWidget {
  const CustomerViewScreen({super.key, this.tillId});

  /// The till to show; null or empty uses this device's saved pairing.
  final String? tillId;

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

  /// "Thank you" is on screen: set when a paid sale arrives and cleared by
  /// this screen's own timer, so devices with different clocks agree.
  bool _thanking = false;
  String _thankYouKey = '';
  Timer? _thankYouTimer;
  int _lastLineCount = 0;

  @override
  void initState() {
    super.initState();
    final String requested = widget.tillId?.trim() ?? '';
    if (requested.isNotEmpty) {
      _tillId = requested;
      // Opening a link pairs this device with that till (a known one).
      if (_tillKnown && _hub.settings.pairedTillId != requested) {
        _hub.pairWith(requested);
      }
    } else {
      _tillId = _hub.settings.pairedTillId;
    }
    _startFeed();
  }

  bool get _tillKnown =>
      _tillId.isNotEmpty &&
      (TillService.instance.tills.isEmpty ||
          CustomerDisplay.tillById(_tillId) != null);

  void _startFeed() {
    _feed?.dispose();
    _feed = null;
    _thanking = false;
    _thankYouTimer?.cancel();
    _thankYouKey = '';
    _lastLineCount = 0;
    if (!_tillKnown) return;
    final CustomerDisplayFeed feed = CustomerDisplayFeed(_tillId)..start();
    feed.snapshot.addListener(_onSnapshot);
    _feed = feed;
  }

  void _onSnapshot() {
    final CustomerDisplaySnapshot? s = _feed?.snapshot.value;
    if (s == null) return;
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

  Future<void> _pair(String id) async {
    final String clean = id.trim();
    if (CustomerDisplay.tillById(clean) == null &&
        TillService.instance.tills.isNotEmpty) {
      setState(() => _codeError = 'No till has the code "$clean".');
      return;
    }
    await _hub.pairWith(clean);
    if (!mounted) return;
    setState(() {
      _codeError = null;
      _tillId = clean;
      _startFeed();
    });
  }

  void _close() {
    final NavigatorState nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      nav.pushNamedAndRemoveUntil(AppRoutes.home, (_) => false);
    }
  }

  @override
  void dispose() {
    _feed?.dispose();
    _thankYouTimer?.cancel();
    _scroll.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final CustomerDisplayFeed? feed = _feed;
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: feed == null
            ? _PairPrompt(
                requestedId: _tillId,
                code: _code,
                error: _codeError,
                onPair: _pair,
                onClose: _close,
              )
            : AnimatedBuilder(
                animation: Listenable.merge([
                  feed.snapshot,
                  feed.status,
                  _hub.settingsChanged,
                ]),
                builder: (context, _) => _buildLive(context, feed),
              ),
      ),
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

    final bool thanking =
        s != null && s.phase == CustomerDisplayPhase.completed && _thanking;

    final Widget body;
    if (s == null ||
        s.phase == CustomerDisplayPhase.idle ||
        (s.phase == CustomerDisplayPhase.completed && !thanking)) {
      body = _Welcome(
        storeName: storeName,
        message: s?.welcomeMessage.isNotEmpty == true
            ? s!.welcomeMessage
            : _hub.settings.welcomeMessage,
        tillName: tillName,
        waiting: feed.status.value != DisplayLinkStatus.live,
      );
    } else if (thanking) {
      body = _ThankYou(snapshot: s);
    } else {
      body = _SaleView(snapshot: s, scroll: _scroll);
    }

    return Column(
      children: [
        _TopBar(
          storeName: storeName,
          tillName: tillName,
          status: feed.status.value,
          onClose: _close,
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: KeyedSubtree(key: ValueKey(body.runtimeType), child: body),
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
    required this.tillName,
    required this.status,
    required this.onClose,
  });

  final String storeName;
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

class _Welcome extends StatelessWidget {
  const _Welcome({
    required this.storeName,
    required this.message,
    required this.tillName,
    required this.waiting,
  });

  final String storeName;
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
            Icon(Icons.storefront_rounded, size: 72, color: p.primary),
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
    return LayoutBuilder(
      builder: (context, box) {
        final Widget items = _ItemList(snapshot: snapshot, scroll: scroll);
        final Widget totals = _Totals(snapshot: snapshot);
        if (box.maxWidth >= 760) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 3, child: items),
              SizedBox(width: 380, child: totals),
            ],
          );
        }
        return Column(
          children: [
            Expanded(child: items),
            totals,
          ],
        );
      },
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
        border: Border(
          left: BorderSide(color: p.border),
          top: BorderSide(color: p.border),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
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
            row('Total discount', '−${s.money(s.discounts)}', color: p.success),
          if (s.tax > 0.004 || s.taxLabel.isNotEmpty)
            row(s.taxLabel.isEmpty ? 'Tax' : s.taxLabel, s.money(s.tax)),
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
    required this.onPair,
    required this.onClose,
  });

  final String requestedId;
  final TextEditingController code;
  final String? error;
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
                    ? 'Choose the till whose sales this screen should show.'
                    : 'No till of this store has the code "$requestedId". '
                          'It may have been removed. Choose a till below.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, color: p.textMuted),
              ),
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
