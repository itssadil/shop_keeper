import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shopkeeper/customer_display/customer_display_service.dart';
import 'package:shopkeeper/members/barcode_numbers.dart';
import 'package:shopkeeper/members/members_screen.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/printer_settings.dart';
import 'package:shopkeeper/products/product_image_widgets.dart';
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
import 'package:shopkeeper/widgets/checkout_footer.dart';
import 'package:shopkeeper/widgets/empty_cart_placeholder.dart';
import 'package:shopkeeper/tills/till_service.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/cart/catalog_grid.dart';
import 'package:shopkeeper/cart/unknown_items.dart';
import 'package:shopkeeper/cart/quick_keys.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/payments/due_payments.dart';
import 'package:shopkeeper/payments/due_payments_ui.dart';
import 'package:shopkeeper/payments/split_payment.dart';
import 'package:shopkeeper/widgets/inline_barcode_scanner_box.dart';
import 'package:shopkeeper/widgets/parked_carts_bar.dart';
import 'package:shopkeeper/widgets/pos_scanner_listener.dart';
import 'package:shopkeeper/widgets/print_receipt_widget.dart';
import 'package:shopkeeper/widgets/responsive_nav.dart'
    show cartPanelShare, wideLayoutFrom;
import 'package:shopkeeper/widgets/show_products.dart';

part 'home/home_checkout.dart';
part 'home/home_member_cards.dart';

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

  /// The catalogue grid's category (wide till); null is "All".
  String? _category;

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
    // Paired customer displays show the same cart and totals.
    CustomerDisplay.instance.publishCart();
  }

  /// setState for the part files' extensions.
  void _update(VoidCallback fn) => setState(fn);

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

  /// The catalogue grid's −: one fewer of [product] in the cart; the line
  /// goes when it reaches 0.
  void _removeOne(Map product) {
    final String code = product['barcode']?.toString() ?? '';
    final int i = Cart.cart.indexWhere(
      (c) =>
          c is Map &&
          c['isSelected'] == true &&
          c['barcode']?.toString() == code &&
          !_isDiscountRow(c),
    );
    if (code.isEmpty || i < 0) return;
    final Map line = Cart.cart[i] as Map;
    final int qty = ProductPricingHelper.safeQuantity(line);
    setState(() {
      if (qty > 1) {
        line['quantity'] = qty - 1;
      } else {
        Cart.cart.removeAt(i);
      }
      _recomputeCartTotals();
    });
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
    // A name search: the cashier taps the product in the suggestions;
    // Enter never adds one on its own.
    if (!known && _nameSuggestions().isNotEmpty) return;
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

  /// The most suggestions shown under the search bar.
  static const int maxSuggestions = 8;

  /// Products whose name has the search text (names starting with it
  /// first), for the cashier to tap.
  List<Map> _nameSuggestions() {
    final String q = _searchQuery;
    if (q.isEmpty) return const [];
    final List<Map> starts = [];
    final List<Map> contains = [];
    for (final dynamic p in Products.products) {
      if (p is! Map) continue;
      final String name = (p['name']?.toString() ?? '').toLowerCase();
      if (name.startsWith(q)) {
        starts.add(p);
      } else if (name.contains(q)) {
        contains.add(p);
      }
    }
    int byName(Map a, Map b) => (a['name']?.toString() ?? '')
        .toLowerCase()
        .compareTo((b['name']?.toString() ?? '').toLowerCase());
    starts.sort(byName);
    contains.sort(byName);
    return [...starts, ...contains].take(maxSuggestions).toList();
  }

  /// A suggestion tapped: into the cart (same rules as a scan: stock).
  void _addSuggestion(Map product) {
    _searchController.clear();
    setState(() => _searchQuery = '');
    _scan(product['barcode']?.toString() ?? '');
  }

  Widget _suggestions(List<Map> found) {
    final AppPalette p = context.pal;
    final String currency = Currencies.selectedSymbol;
    return Card(
      key: const ValueKey('search-suggestions'),
      margin: const EdgeInsets.only(top: 6),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (int i = 0; i < found.length; i++) ...[
            if (i > 0) Divider(height: 1, color: p.border),
            ListTile(
              key: ValueKey('search-suggestion-${found[i]['barcode']}'),
              dense: true,
              minLeadingWidth: 36,
              leading: ProductThumbnail(
                key: ValueKey('suggestion-thumbnail-${found[i]['barcode']}'),
                product: found[i],
                size: 36,
              ),
              title: Text(
                found[i]['name']?.toString() ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                [
                  '$currency${ProductPricingHelper.toDouble(found[i]['price'], 0).toStringAsFixed(2)}',
                  if (found[i]['stock'] != null) 'stock ${found[i]['stock']}',
                ].join(' · '),
              ),
              trailing: Icon(Icons.add_shopping_cart, color: p.primary),
              onTap: () => _addSuggestion(found[i]),
            ),
          ],
        ],
      ),
    );
  }

  void _toggleCameraScanner() =>
      setState(() => _isScanningCart = !_isScanningCart);

  /// Search, member banner, card chips, camera scanner, quick keys and
  /// parked sales: the catalogue side of the till.
  List<Widget> _catalogue({required bool camera, bool wide = false}) {
    final List<Map> suggestions = _nameSuggestions();
    return [
      CartSearchBar(
        controller: _searchController,
        onChanged: (value) =>
            setState(() => _searchQuery = value.trim().toLowerCase()),
        onSubmitted: _onSearchSubmitted,
        onCleared: () => setState(() => _searchQuery = ''),
        // The camera button only when this device uses the camera.
        onScanPressed: camera ? _toggleCameraScanner : null,
      ),
      if (suggestions.isNotEmpty) _suggestions(suggestions),
      if (Cart.member != null) _memberBanner(),
      // Card chips with Park sale / Parked beside them, wrapping as needed.
      ParkedCartsBar(
        leading: _cardChips(),
        onCartChanged: () => setState(() {
          _resetItems(Products.products);
          _resetItems(Discounts.discounts);
          _recomputeCartTotals();
        }),
      ),
      if (_isScanningCart && camera) ...[
        const SizedBox(height: 10),
        InlineBarcodeScannerBox(
          height: 220,
          onClose: () => setState(() => _isScanningCart = false),
          onBarcodeDetected: _scan,
        ),
      ],
      // One-tap products (same rules as a scan: stock).
      QuickKeyGrid(
        onTap: (product) => _scan('${product['barcode'] ?? ''}'),
        emptyHint: wide,
      ),
      // Wide till: every product by category, with −/qty/+ steppers.
      if (wide) _catalogGrid(),
    ];
  }

  /// The category strip and the product grid below it (rebuilt when
  /// categories change).
  Widget _catalogGrid() => ValueListenableBuilder<int>(
    valueListenable: ProductCategories.changed,
    builder: (context, _, _) {
      final String? category = SellCatalog.effective(_category);
      return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Column(
          key: const Key('sell-catalog'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CategoryStrip(
              selected: category,
              onSelected: (c) => setState(() => _category = c),
            ),
            const SizedBox(height: 12),
            CatalogGrid(
              category: category,
              onAdd: (product) => _scan('${product['barcode'] ?? ''}'),
              onRemoveOne: _removeOne,
              query: _searchQuery,
            ),
          ],
        ),
      );
    },
  );

  /// "Active Cart (N)", Select Discount and the cart lines.
  Widget _cartLines() => ShowProducts(
    receipt: true,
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
  );

  /// Payment and completion (only with something in the cart). In [panel]
  /// mode the cart lines scroll above it and the totals and Charge stay
  /// pinned at the bottom.
  Widget _summary({bool panel = false, Widget? header}) => CartSummaryCard(
    subtotal: _subtotal,
    discounts: _discounts,
    tax: _tax,
    grandTotal: _grandTotal,
    panel: panel,
    header: header,
    onCartUpdated: () => setState(() {
      _recomputeCartTotals();
    }),
    onCompleteSale: _completeSale,
    onCompleteSplitSale: (parts) =>
        _completeSale(_grandTotal, SalePayments.label(parts), tenders: parts),
  );

  /// Phones and narrow windows: everything in one scrolling column.
  Widget _stacked({required bool camera}) => Padding(
    key: const Key('sell-stacked'),
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: ListView(
      key: const Key('sell-stacked-list'),
      physics: sellScrollPhysics(),
      children: [
        ..._catalogue(camera: camera),
        const SizedBox(height: 10),
        _cartLines(),
        const SizedBox(height: 10),
        if (_activeCart > 0) _summary() else const EmptyCartPlaceholder(),
        const SizedBox(height: 10),
      ],
    ),
  );

  /// Wide screens: the catalogue on the left, the cart and checkout in
  /// their own panel on the right with the total and Charge always in
  /// view.
  Widget _split({required bool camera}) {
    final p = context.pal;
    return Row(
      key: const Key('sell-split'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: ((1 - cartPanelShare) * 100).round(),
          child: ListView(
            key: const Key('sell-catalog-pane'),
            padding: const EdgeInsets.fromLTRB(20, 16, 8, 20),
            children: _catalogue(camera: camera, wide: true),
          ),
        ),
        Expanded(
          flex: (cartPanelShare * 100).round(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 16, 20, 16),
            child: Container(
              key: const Key('sell-cart-panel'),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: p.border),
                boxShadow: [
                  BoxShadow(
                    color: p.shadow,
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: _activeCart > 0
                  ? _summary(panel: true, header: _cartLines())
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: ListView(
                            key: const Key('cart-panel-scroll'),
                            padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
                            children: [
                              _cartLines(),
                              const EmptyCartPlaceholder(),
                            ],
                          ),
                        ),
                        const CheckoutFooter(
                          subtotal: 0,
                          total: 0,
                          onCharge: null,
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool camera = ScannerSettings.cameraEnabled;
    return PosScannerListener(
      onScan: _scan,
      child: LayoutBuilder(
        builder: (context, c) => c.maxWidth >= wideLayoutFrom
            ? _split(camera: camera)
            : _stacked(camera: camera),
      ),
    );
  }
}

/// How the phone Sell list scrolls. On the web it stops at the ends
/// instead of bouncing: iOS Safari's rubber band redrew every product
/// photo (each one an HTML image over the canvas) on every frame of a
/// pull-down, enough to make Safari kill the tab. Apps keep the
/// platform's own feel.
ScrollPhysics? sellScrollPhysics({bool web = kIsWeb}) =>
    web ? const ClampingScrollPhysics() : null;
