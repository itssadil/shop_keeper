import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shopkeeper/members/barcode_numbers.dart';
import 'package:shopkeeper/members/members_screen.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/printer_settings.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/printing/receipt_printer.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/barcode_actions.dart';
import 'package:shopkeeper/utils/scanner_settings.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';
import 'package:shopkeeper/utils/stock_helper.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/widgets/cart_search_bar.dart';
import 'package:shopkeeper/widgets/cart_summary_card.dart';
import 'package:shopkeeper/widgets/empty_cart_placeholder.dart';
import 'package:shopkeeper/tills/till_service.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/cart/quick_keys.dart';
import 'package:shopkeeper/payments/split_payment.dart';
import 'package:shopkeeper/payments/vouchers.dart';
import 'package:shopkeeper/widgets/inline_barcode_scanner_box.dart';
import 'package:shopkeeper/widgets/parked_carts_bar.dart';
import 'package:shopkeeper/widgets/pos_scanner_listener.dart';
import 'package:shopkeeper/widgets/print_receipt_widget.dart';
import 'package:shopkeeper/widgets/show_products.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();

  double _subtotal = 0.0;
  double _discounts = 0.0;
  double _tax = 0.0;
  double _grandTotal = 0.0;
  int _activeCart = 0;
  String _searchQuery = '';
  bool _isScanningCart = false;

  @override
  void initState() {
    super.initState();
    _recomputeCartTotals();
  }

  bool _isDiscountRow(dynamic item) {
    if (item is! Map) return false;
    final String type = (item['type'] ?? '').toString().toLowerCase().trim();
    final String barcode = (item['barcode']?.toString() ?? '')
        .trim()
        .toLowerCase();
    return type == 'discount' ||
        barcode == Discounts.additionalDiscountBarcode ||
        barcode == 'discount' ||
        item['name'] == 'Additional Discount';
  }

  int _countActiveCartItems() {
    return Cart.cart
        .where(
          (item) =>
              item is Map &&
              item['isSelected'] == true &&
              !_isDiscountRow(item),
        )
        .length;
  }

  /// Adds the store's "Default discount %" to a new cart, once. It appears as
  /// the cart's Additional Discount, so the cashier can change or clear it;
  /// a cleared default stays cleared until the cart is emptied.
  void _applyDefaultDiscountIfNeeded() {
    final bool hasProducts = Cart.cart.any(
      (i) => i is Map && i['isSelected'] == true && !_isDiscountRow(i),
    );
    if (!hasProducts) {
      Cart.defaultDiscountApplied = false;
      return;
    }
    if (Cart.defaultDiscountApplied) return;
    Cart.defaultDiscountApplied = true;

    final double percent = StoreProfileState.current.defaultDiscountPercent;
    if (percent <= 0) return;
    final bool hasAdditional = Cart.cart.any(
      (i) =>
          i is Map &&
          (i['barcode']?.toString() ?? '') ==
              Discounts.additionalDiscountBarcode,
    );
    if (hasAdditional) return;

    final dynamic template = Discounts.discounts.cast<dynamic>().firstWhere(
      (d) => d is Map && d['barcode'] == Discounts.additionalDiscountBarcode,
      orElse: () => null,
    );
    Cart.cart.add({
      if (template is Map) ...Map<String, dynamic>.from(template),
      'type': 'discount',
      'name': 'Additional Discount',
      'barcode': Discounts.additionalDiscountBarcode,
      'discountType': 'percentages',
      'discountValue': percent.clamp(0.0, 100.0),
      'minSpend': 0.0,
      'quantity': 1,
      'isSelected': true,
      'isDefaultDiscount': true,
    });
  }

  void _recomputeCartTotals() {
    _applyDefaultDiscountIfNeeded();
    // Keep an unfinished sale if the app is closed or restarts.
    AppData.instance.saveCartSoon();
    final totals = ProductPricingHelper.computeCartTotals(Cart.cart);
    _subtotal = totals['subtotal'] ?? 0.0;
    _discounts = totals['discounts'] ?? 0.0;
    _tax = totals['tax'] ?? 0.0;
    _grandTotal = totals['grandTotal'] ?? 0.0;
    _activeCart = _countActiveCartItems();
  }

  void _resetItems(List items) {
    for (final item in items) {
      if (item is! Map) continue;
      // Only reset cart-selection state. Never touch discountValue here:
      // Discounts.discounts holds the saved discount definitions, and zeroing
      // their value would make every preset discount worthless after one sale.
      item['isSelected'] = false;
      item['quantity'] = 1;
    }
  }

  /// Returns a message for every product the cart asks more of than is in
  /// stock. Lines for the same product are added together first.
  List<String> _stockProblems() {
    final List selected = Cart.cart
        .where((item) => item is Map && item['isSelected'] == true)
        .toList();
    return StockHelper.shortages(StockHelper.deductMoves(selected));
  }

  /// Uses up one "limited uses" discount per completed sale, but only when the
  /// discount was actually applicable to that sale.
  void _consumeDiscountUses(List appliedDiscounts, double saleSubtotal) {
    for (final applied in appliedDiscounts) {
      if (applied is! Map) continue;
      if (ProductPricingHelper.expiryTypeFor(applied) != 'limited') continue;
      if (ProductPricingHelper.isDiscountExpired(applied)) continue;
      if (!ProductPricingHelper.meetsMinSpend(applied, saleSubtotal)) continue;

      final String barcode = (applied['barcode']?.toString() ?? '')
          .trim()
          .toLowerCase();
      if (barcode.isEmpty) continue;

      final int index = Discounts.discounts.indexWhere(
        (d) =>
            d is Map &&
            (d['barcode']?.toString() ?? '').trim().toLowerCase() == barcode,
      );
      if (index == -1 || Discounts.discounts[index] is! Map) continue;

      final Map target = Discounts.discounts[index] as Map;
      final int uses = ProductPricingHelper.remainingUsesFor(target);
      target['remainingUses'] = uses > 0 ? uses - 1 : 0;
    }
  }

  void _deductStockFromProducts(List soldItems) {
    StockHelper.apply(StockHelper.deductMoves(soldItems));
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// This till's sale number for today (other tills count separately; their
  /// receipt numbers carry a different device code, so they never clash).
  int _getTodaySaleSequence(DateTime now) {
    final String device = LocalStore.instance.deviceId;
    int highest = 0;
    for (final dynamic sale in History.historyNotifier.value) {
      if (sale is! Map || sale['deviceId'] != device) continue;
      final dynamic at = sale['completedAt'];
      if (at is! DateTime || !_isSameDay(at, now)) continue;
      final String number = sale['receiptNumber']?.toString() ?? '';
      final int seq =
          int.tryParse(number.substring(number.lastIndexOf('-') + 1)) ?? 0;
      if (seq > highest) highest = seq;
    }
    return highest + 1;
  }

  ({String receiptNumber, String receiptBarcode, String saleId})
  _generateReceiptIdentifiers(DateTime dateTime) {
    return SyncLogic.receiptIdentifiers(
      at: dateTime,
      prefix: CustomTexts.storeNamePrefix,
      deviceId: LocalStore.instance.deviceId,
      sequence: _getTodaySaleSequence(dateTime),
    );
  }

  Map<String, dynamic> _buildSaleRecord(
    DateTime now, {
    required double amountTendered,
    required String paymentMethod,
  }) {
    final identifiers = _generateReceiptIdentifiers(now);

    // Each product line records what the customer actually paid for it
    // (its share of cart discounts and tax), so refunds and replacements
    // later return exactly that amount.
    final List soldItems = ProductPricingHelper.withPaidAmounts(
      Cart.cart
          .where((item) => item is Map && item['isSelected'] == true)
          .toList(),
      grandTotal: _grandTotal,
      tax: _tax,
    );

    final List appliedDiscounts = Cart.cart
        .where(
          (item) =>
              item is Map && item['isSelected'] == true && _isDiscountRow(item),
        )
        .map((d) => Map<String, dynamic>.from(d as Map))
        .toList();

    final Map<String, dynamic> sale = {
      'id': identifiers.saleId,
      'receiptNumber': identifiers.receiptNumber,
      'receiptBarcode': identifiers.receiptBarcode,
      'revision': 0,
      'completedAt': now,
      'updatedAt': now.toIso8601String(),
      'items': soldItems,
      'discountsList': appliedDiscounts,
      'subtotal': _subtotal,
      'discounts': _discounts,
      'tax': _tax,
      'taxRate': Amounts.defaultTax,
      // Receipts of this sale always show the tax the way it was charged.
      'taxIncluded': Amounts.taxIncluded,
      // The till that took the money (for its cash drawer and receipt ids).
      'deviceId': LocalStore.instance.deviceId,
      'deviceName': TillService.instance.activeTillName,
      'tillId': TillStamp.currentId,
      'tillName': TillStamp.currentName,
      'grandTotal': _grandTotal,
      'amountTendered': amountTendered,
      'paymentMethod': paymentMethod,
    };
    Membership.stampSale(sale);
    return sale;
  }

  Future<void> _completeSale(
    double amountTendered,
    String paymentMethod, {
    List<TenderPart>? tenders,
  }) async {
    // "Gift Voucher" and similar methods only through a checked voucher
    // code (the split payment dialog), never on the method's name alone.
    if (tenders == null && Vouchers.isVoucherLikeMethod(paymentMethod)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enter the voucher code to take a voucher payment.',
          ),
        ),
      );
      return;
    }
    // A Bronze / Gold card being bought needs the member it is for.
    final MemberTier? cardTier = Membership.cardTierIn(Cart.cart);
    if (cardTier != null && Cart.member == null) {
      final bool linked = await linkMemberForCard(context, cardTier);
      if (!mounted) return;
      if (!linked) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Link a member to sell a ${cardTier.label} card '
              '(or remove the card from the cart).',
            ),
          ),
        );
        return;
      }
      setState(_recomputeCartTotals);
    }
    // The card must be an upgrade for the member on the sale.
    if (cardTier != null) {
      final String? problem = Membership.cardPurchaseProblem(
        Cart.member,
        cardTier,
      );
      if (problem != null) {
        _cardRefused(
          '$problem Remove the ${cardTier.label} card to finish '
          'the sale.',
        );
        return;
      }
    }

    final List<String> stockProblems = _stockProblems();
    if (stockProblems.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Not enough stock: ${stockProblems.join('; ')}'),
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    }

    // Split tenders must add up to the total, and every voucher must still
    // hold what it pays (checked again here: the cart may have changed).
    if (tenders != null) {
      final String? problem =
          SalePayments.validate(tenders, _grandTotal) ??
          _voucherProblem(tenders);
      if (problem != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(problem)));
        return;
      }
    }

    final DateTime now = DateTime.now();
    final Map<String, dynamic> saleRecord = _buildSaleRecord(
      now,
      amountTendered: amountTendered,
      paymentMethod: paymentMethod,
    );
    if (tenders != null) {
      SalePayments.write(saleRecord, tenders);
      for (final TenderPart t in tenders) {
        if (t.voucherCode.isNotEmpty) {
          Vouchers.redeem(
            t.voucherCode,
            t.amount,
            receipt: saleRecord['receiptNumber']?.toString() ?? '',
            now: now,
          );
        }
      }
    }
    final List soldItems = (saleRecord['items'] as List?) ?? const [];
    final List appliedDiscounts =
        (saleRecord['discountsList'] as List?) ?? const [];
    final double saleSubtotal =
        (saleRecord['subtotal'] as num?)?.toDouble() ?? 0.0;

    // The member now holds the card that was bought.
    final Map<String, dynamic>? buyer = Cart.member;
    String? upgraded;
    if (cardTier != null && buyer != null) {
      final Map<String, dynamic> member =
          Membership.findById(buyer[Membership.idKey]?.toString() ?? '') ??
          buyer;
      Membership.expireIfDue(member);
      final MemberTier before = Membership.tierOf(member);
      if (Membership.upgrade(member, cardTier)) {
        final String until = Membership.formatDay(
          Membership.expiresAt(member)!,
        );
        upgraded = before == cardTier
            ? "${member['name']}'s ${cardTier.label} card is renewed "
                  'until $until.'
            : '${member['name']} is now a ${cardTier.label} member '
                  'until $until.';
      }
    }

    setState(() {
      History.historyNotifier.value = [
        saleRecord,
        ...History.historyNotifier.value,
      ];
      _consumeDiscountUses(appliedDiscounts, saleSubtotal);
      _deductStockFromProducts(soldItems);
      _resetItems(Products.products);
      _resetItems(Discounts.discounts);
      Cart.cart.clear();
      Cart.member = null;
      Cart.defaultDiscountApplied = false;
      _subtotal = 0.0;
      _discounts = 0.0;
      _tax = 0.0;
      _grandTotal = 0.0;
      _activeCart = 0;
    });
    if (upgraded != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(upgraded)));
    }
    AppData.instance.saveSoon();
    AppData.instance.saveCartSoon();

    // Print straight away when the till is set up to do so.
    if (PrinterSettingsStore.current.autoPrint) {
      final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
      ReceiptPrinter.instance
          .printSale(
            saleRecord,
            amountTendered: amountTendered,
            fallbackPaymentMethod: paymentMethod,
          )
          .then((result) {
            if (!result.success) {
              messenger.showSnackBar(SnackBar(content: Text(result.message)));
            }
          });
    }

    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        contentPadding: const EdgeInsets.all(8),
        content: SizedBox(
          width: kIsWeb ? 380 : double.maxFinite,
          child: SingleChildScrollView(
            child: PrintReceiptWidget(
              sale: saleRecord,
              buttonLabel: 'Print Receipt',
              amountTendered: amountTendered,
              paymentMethod: paymentMethod,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  /// Why a voucher in [tenders] can't pay its part (null when all can).
  String? _voucherProblem(List<TenderPart> tenders) {
    for (final TenderPart t in tenders) {
      if (t.voucherCode.isEmpty) continue;
      final String? problem = Vouchers.problemWith(t.voucherCode);
      if (problem != null) return problem;
      if (Vouchers.usableFor(t.voucherCode, t.amount) + 0.004 < t.amount) {
        return '${t.voucherCode} no longer holds '
            '${Currencies.selectedSymbol}${t.amount.toStringAsFixed(2)}.';
      }
    }
    return null;
  }

  bool _matchesCartItem(dynamic item) {
    if (item is! Map || item['isSelected'] != true) return false;
    if (_searchQuery.isEmpty) return true;

    final String name = item['name']?.toString().toLowerCase() ?? '';
    final String barcode = item['barcode']?.toString().toLowerCase() ?? '';
    return name.contains(_searchQuery) || barcode.contains(_searchQuery);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// A scanned code (physical scanner or camera) goes into the cart: added,
  /// +1 up to the stock, or a warning (unknown, out of stock, stock limit).
  void _scan(String code) {
    if (BarcodeNumbers.isMemberCode(code) && Membership.isOn) {
      _applyMember(code);
      return;
    }
    BarcodeActions.addScannedCodeToCart(
      context: context,
      code: code,
      onCartUpdated: () => setState(_recomputeCartTotals),
    );
  }

  /// Bronze / Gold cards for sale (when the owner turned them on).
  Widget _cardChips() {
    final String currency = Currencies.selectedSymbol;
    final MembershipPolicy rule = Membership.policy.value;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final MemberTier t in rule.purchasableTiers)
            ActionChip(
              key: Key('buy-${t.name}-card'),
              avatar: Icon(
                Icons.card_membership_rounded,
                size: 18,
                color: t == MemberTier.gold
                    ? const Color(0xFFB8860B)
                    : const Color(0xFF8C5A2B),
              ),
              label: Text(
                '${t.label} card $currency${rule.priceOf(t).toStringAsFixed(2)}',
              ),
              onPressed: () => _addCard(t),
            ),
        ],
      ),
    );
  }

  /// Tells the cashier why a card choice was refused.
  void _cardRefused(String message) {
    final ScaffoldMessengerState m = ScaffoldMessenger.of(context);
    m.hideCurrentSnackBar();
    m.showSnackBar(
      SnackBar(
        key: const Key('card-tier-error'),
        backgroundColor: Colors.orange.shade800,
        content: Text(message),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  /// One card per sale. A higher card replaces the one chosen before; a
  /// lower (or the same) one never does. With a member on the sale, only a
  /// card above their current tier can be bought.
  void _addCard(MemberTier tier) {
    final String? problem = Membership.cardPurchaseProblem(Cart.member, tier);
    if (problem != null) {
      _cardRefused(problem);
      return;
    }
    final MemberTier? chosen = Membership.cardTierIn(Cart.cart);
    if (chosen != null && tier.index <= chosen.index) {
      _cardRefused(
        tier == chosen
            ? 'The ${chosen.label} card is already in the cart.'
            : 'A ${chosen.label} card is already in the cart: it stays. A '
                  "lower card can't replace it.",
      );
      return;
    }
    Cart.cart.removeWhere(Membership.isCardLine);
    Cart.cart.add(Membership.cardLine(tier));
    setState(_recomputeCartTotals);
    AppData.instance.saveCartSoon();
  }

  Widget _memberBanner() {
    final p = context.pal;
    final Map<String, dynamic> m = Cart.member!;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        key: const Key('member-banner'),
        color: p.success.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        child: ListTile(
          dense: true,
          leading: Icon(Icons.card_membership_rounded, color: p.success),
          title: Text('Member: ${m['name']} · ${Membership.tierOf(m).label}'),
          subtitle: Text('${m['barcode']} · member discounts unlocked'),
          trailing: IconButton(
            tooltip: 'Remove member',
            icon: const Icon(Icons.close_rounded),
            onPressed: _removeMember,
          ),
        ),
      ),
    );
  }

  /// A membership card (`m-…`): check it, confirm the customer's code, then
  /// unlock members-only discounts for this sale.
  Future<void> _applyMember(String code) async {
    final bool ok = await applyMemberCard(context, code);
    if (ok && mounted) setState(_recomputeCartTotals);
  }

  void _removeMember() {
    Membership.detachFromCart();
    setState(_recomputeCartTotals);
  }

  /// Enter in the search bar: a physical scanner typing into the focused
  /// field. An exact barcode (or something that looks like one) is
  /// scanned; a name search just stays a search.
  void _onSearchSubmitted(String value) {
    final String code = value.trim();
    if (code.isEmpty) return;
    final String lower = code.toLowerCase();
    bool matches(dynamic item) =>
        item is Map &&
        (item['barcode']?.toString() ?? '').trim().toLowerCase() == lower;
    final bool known =
        Products.products.any(matches) ||
        Discounts.discounts.any(matches) ||
        Members.members.any(matches);
    final bool looksLikeBarcode =
        RegExp(r'^[0-9A-Za-z-]{6,}$').hasMatch(code) &&
        RegExp(r'[0-9]').hasMatch(code);
    if (!known && !looksLikeBarcode) {
      // Enter on text that isn't a code: say so instead of doing nothing
      // (the text stays, still filtering the cart).
      BarcodeActions.showScanMessage(
        context,
        ScanOutcome(
          BarcodeActions.isValidCode(code)
              ? ScanResult.notFound
              : ScanResult.invalid,
          code,
        ),
      );
      return;
    }
    _searchController.clear();
    setState(() => _searchQuery = '');
    _scan(code);
  }

  @override
  Widget build(BuildContext context) {
    final bool camera = ScannerSettings.cameraEnabled;
    return PosScannerListener(
      onScan: _scan,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: ListView(
          children: [
            CartSearchBar(
              controller: _searchController,
              onChanged: (value) =>
                  setState(() => _searchQuery = value.trim().toLowerCase()),
              onSubmitted: _onSearchSubmitted,
              // The camera button only when this device uses the camera.
              onScanPressed: camera
                  ? () => setState(() => _isScanningCart = !_isScanningCart)
                  : null,
            ),
            if (Cart.member != null) _memberBanner(),
            if (Membership.policy.value.purchasableTiers.isNotEmpty)
              _cardChips(),
            if (_isScanningCart && camera) ...[
              const SizedBox(height: 10),
              InlineBarcodeScannerBox(
                height: 220,
                onClose: () => setState(() => _isScanningCart = false),
                onBarcodeDetected: _scan,
              ),
            ],
            // One-tap products (same rules as a scan: stock, weight).
            QuickKeyGrid(
              onTap: (product) => _scan('${product['barcode'] ?? ''}'),
            ),
            ParkedCartsBar(
              onCartChanged: () => setState(() {
                _resetItems(Products.products);
                _resetItems(Discounts.discounts);
                _recomputeCartTotals();
              }),
            ),
            const SizedBox(height: 10),
            ShowProducts(
              products: Cart.cart,
              title: 'Active Cart',
              isForCart: true,
              filteredCondition: _matchesCartItem,
              onProductEdited: () => setState(() {
                _recomputeCartTotals();
              }),
              onTotalsChanged: (totals) {
                if (!mounted) return;
                setState(() {
                  _subtotal = totals['subtotal'] ?? 0.0;
                  _discounts = totals['discounts'] ?? 0.0;
                  _tax = totals['tax'] ?? 0.0;
                  _grandTotal = totals['grandTotal'] ?? 0.0;
                  _activeCart = _countActiveCartItems();
                });
              },
            ),
            const SizedBox(height: 10),
            if (_activeCart > 0)
              CartSummaryCard(
                subtotal: _subtotal,
                discounts: _discounts,
                tax: _tax,
                grandTotal: _grandTotal,
                onCartUpdated: () => setState(() {
                  _recomputeCartTotals();
                }),
                onCompleteSale: _completeSale,
                onCompleteSplitSale: (parts) => _completeSale(
                  _grandTotal,
                  SalePayments.label(parts),
                  tenders: parts,
                ),
              )
            else
              const EmptyCartPlaceholder(),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }
}
