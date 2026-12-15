import 'package:flutter/material.dart';
import 'package:shopkeeper/cashbook/expenses_screen.dart';
import 'package:shopkeeper/products/catalog_widgets.dart';
import 'package:shopkeeper/products/category_widgets.dart';
import 'package:shopkeeper/products/products_grid.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/payments/due_payments_ui.dart';
import 'package:shopkeeper/reports/reports_screen.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/stock/stock_screen.dart';
import 'package:shopkeeper/stock/stock_value.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/stock_alerts.dart';
import 'package:shopkeeper/widgets/add_discount_sheet.dart';
import 'package:shopkeeper/widgets/add_product_sheet.dart';
import 'package:shopkeeper/widgets/search_product_sheet.dart';
import 'package:shopkeeper/widgets/show_products.dart';
import 'package:shopkeeper/widgets/todays_sales_value_text.dart';

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  final TextEditingController _addProductTEController = TextEditingController();
  final TextEditingController _productCategoryTEController =
      TextEditingController();
  final TextEditingController _productStockTEController =
      TextEditingController();
  final TextEditingController _barcodeTEController = TextEditingController();
  final TextEditingController _ogPriceTEController = TextEditingController();
  final TextEditingController _sellPriceTEController = TextEditingController();
  final TextEditingController _discountTEController = TextEditingController();

  final List products = Products.products;

  void _refreshScreen() {
    if (mounted) {
      setState(() {});
    }
  }

  // Categories or products changed here or on another device.
  late final Listenable _changes = Listenable.merge([
    ProductCategories.changed,
    AppData.instance.remoteChanges,
  ]);

  @override
  void initState() {
    super.initState();
    _changes.addListener(_refreshScreen);
  }

  bool _isPresetDiscount(dynamic item) {
    if (item is! Map) return false;
    final String barcode = (item['barcode']?.toString() ?? '')
        .trim()
        .toLowerCase();
    final String name = (item['name']?.toString() ?? '').trim().toLowerCase();
    return barcode != Discounts.additionalDiscountBarcode &&
        barcode != 'discount' &&
        name != 'additional discount';
  }

  void _showAddDiscountDialog({VoidCallback? onDiscountAdded}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => AddDiscountSheet(
        onAddDiscount:
            ({
              required String name,
              required String barcode,
              required double minSpend,
              required String discountType,
              required double discountValue,
            }) {
              _addDiscountItem(
                name: name,
                barcode: barcode,
                minSpend: minSpend,
                discountType: discountType,
                discountValue: discountValue,
              );
              onDiscountAdded?.call();
            },
      ),
    );
  }

  void _addDiscountItem({
    required String name,
    required String barcode,
    required double minSpend,
    required String discountType,
    required double discountValue,
  }) {
    final Map<String, dynamic> newDiscount = {
      'type': 'discount',
      'name': name,
      'barcode': barcode,
      'minSpend': minSpend,
      'discountType': discountType,
      'discountValue': discountValue,
      'quantity': 1,
      'isSelected': false,
      'isActive': true,
      'expiryType': 'manual',
      'expiryDate': null,
      'remainingUses': 10,
    };

    setState(() {
      Discounts.discounts.add(newDiscount);
    });
    AppData.instance.saveSoon();
  }

  @override
  Widget build(BuildContext context) {
    final int lowStockCount = Products.products.where((product) {
      final int? s = StockAlerts.stockOf(product);
      return s != null && s <= StockAlerts.lowStockLimit;
    }).length;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: ListView(
        children: [
          const SizedBox(height: 4),
          inventory(lowStockCount),
          const SizedBox(height: 12),
          rowItems(),
          const SizedBox(height: 8),
          ExpensesButton(onTap: () => _open(const ExpensesScreen())),
          const SizedBox(height: 16),
          _productsWithCategories(),
          const SizedBox(height: 10),
        ],
      ),
    );
  }

  /// The chosen category filter; null is "All".
  String? _category;

  /// The category strip (the same one as on the Sell screen) and the
  /// product grid below it (the Sell screen's cards, with stock and a menu
  /// of management actions). Tap a card to edit it.
  Widget _productsWithCategories() {
    // A category deleted or renamed meanwhile: back to "All".
    final String? category = CatalogProducts.effective(_category);
    _category = category;
    final int count = CatalogProducts.inCategory(category).length;
    return Column(
      key: const Key('products-catalog'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CategoryStrip(
          selected: category,
          onSelected: (c) => setState(() => _category = c),
          keyPrefix: 'category-filter',
          stripKey: 'category-filter',
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: CustomTexts.titleText(
                title: '${category ?? 'Products'} ($count)',
              ),
            ),
            CustomTexts.subTitleText(title: 'Tap to Edit'),
          ],
        ),
        const SizedBox(height: 8),
        ProductsGrid(category: category, onChanged: _refreshScreen),
      ],
    );
  }

  Widget rowItems() {
    final List<List<List<dynamic>>> rows = [
      [
        [Icons.add_rounded, 'Add Product', 0],
        [Icons.local_offer_outlined, 'Discounts', 1],
        [Icons.remove_shopping_cart_outlined, 'Out of Stock', 2],
        [Icons.search_rounded, 'Search', 3],
      ],
      [
        // Due Payment (what customers owe); stock control is under
        // Reorder → All products.
        [Icons.pending_actions_rounded, 'Due Payment', 4],
        [Icons.playlist_add_check_rounded, 'Reorder', 5],
        [Icons.insights_rounded, 'Reports', 6],
        [Icons.label_rounded, 'Categories', 7],
      ],
    ];
    return Column(
      children: [
        for (int r = 0; r < rows.length; r++) ...[
          if (r > 0) const SizedBox(height: 8),
          // Tiles of a row share one height (Due Payment has an extra
          // amount line).
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (int i = 0; i < rows[r].length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: rows[r][i][2] == 4
                        ? KeyedSubtree(
                            key: const Key('products-action-4'),
                            child: DuePaymentTile(
                              onTap: () => _open(const DuePaymentsScreen()),
                            ),
                          )
                        : rowSingleItemCard(
                            icon: rows[r][i][0] as IconData,
                            title: rows[r][i][1] as String,
                            index: rows[r][i][2] as int,
                          ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    _refreshScreen();
  }

  Widget rowSingleItemCard({
    required IconData icon,
    required String title,
    required int index,
  }) {
    final p = context.pal;
    return SurfaceCard(
      key: Key('products-action-$index'),
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      radius: 14,
      onTap: () {
        switch (index) {
          case 0:
            addProductModalBottomSheet();
            break;
          case 1:
            discountsModalBottomSheet();
            break;
          case 2:
            stockOutModalBottomSheet();
            break;
          case 3:
            searchProductModalBottomSheet();
            break;
          case 5:
            _open(const StockScreen());
          case 6:
            _open(const ReportsScreen());
          case 7:
            _open(const CategoriesScreen());
        }
      },
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconBadge(icon, size: 36),
          const SizedBox(height: 8),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  /// Below this width the summary cards go compact (less padding, smaller
  /// labels, no icons beside the stock value) so all three still share one
  /// row on a phone.
  static const double summaryCompactBelow = 600;

  /// The summary cards, in order: Today's Sales, Stock value (every
  /// product's stock, whatever category is chosen below), Low Stock. One
  /// row of equal-width, equal-height cards on every width, phones too.
  Widget inventory(int lowStockCount) {
    final p = context.pal;
    final bool hasLow = lowStockCount > 0;
    final Color alert = hasLow ? p.warning : p.success;
    return LayoutBuilder(
      builder: (context, box) {
        final bool compact = box.maxWidth < summaryCompactBelow;
        final EdgeInsets pad = EdgeInsets.all(compact ? 10 : 16);
        final double labelSize = compact ? 11 : 12;
        final double amountSize = compact ? 16 : 18;
        final int labelLines = compact ? 2 : 1;
        final double gap = compact ? 6 : 10;
        final Widget sales = Container(
          key: const Key('summary-sales'),
          padding: pad,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [p.heroTop, p.heroBottom],
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "Today's Sales",
                maxLines: labelLines,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.white70, fontSize: labelSize),
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: TodaysSalesValueText(
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: amountSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        );
        final Widget stockValue = StockValueCard(
          value: StockValue.of(Products.products),
          compact: compact,
        );
        final Widget lowStock = SurfaceCard(
          key: const Key('summary-low-stock'),
          padding: pad,
          borderColor: alert.withValues(alpha: 0.5),
          onTap: () => lowStockModalBottomSheet(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      hasLow
                          ? Icons.warning_amber_rounded
                          : Icons.check_circle_outline_rounded,
                      size: compact ? 12 : 14,
                      color: alert,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'Low Stock Alert',
                      maxLines: labelLines,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.textMuted, fontSize: labelSize),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  '$lowStockCount Items',
                  key: const Key('summary-low-stock-count'),
                  maxLines: 1,
                  style: TextStyle(
                    color: alert,
                    fontSize: amountSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        );
        return IntrinsicHeight(
          key: const Key('summary-row'),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: sales),
              SizedBox(width: gap),
              Expanded(child: stockValue),
              SizedBox(width: gap),
              Expanded(child: lowStock),
            ],
          ),
        );
      },
    );
  }

  void addProductModalBottomSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => AddProductSheet(
        products: Products.products,
        onProductUpdated: _refreshScreen,
        onAddProduct: (newProduct) {
          setState(() {
            Products.products.add(newProduct);
          });
          AppData.instance.saveSoon();
        },
      ),
    );
  }

  void discountsModalBottomSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Padding(
              padding: const EdgeInsets.all(14),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        CustomTexts.titleText(
                          title: 'Manage Discounts',
                          fontSize: 17,
                          isLightColor: false,
                        ),
                        TextButton.icon(
                          onPressed: () {
                            _showAddDiscountDialog(
                              onDiscountAdded: () {
                                setSheetState(() {});
                                _refreshScreen();
                              },
                            );
                          },
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Add Discount'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ShowProducts(
                      title: 'Discounts',
                      subTitle: 'Tap to Edit',
                      filteredCondition: _isPresetDiscount,
                      products: Discounts.discounts,
                      onProductEdited: () {
                        setSheetState(() {});
                        _refreshScreen();
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void stockOutModalBottomSheet() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (context) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(10),
          child: ShowProducts(
            title: 'Out of Stock',
            subTitle: ' ',
            filteredCondition: (product) =>
                (StockAlerts.stockOf(product) ?? 1) <= 0,
            products: Products.products,
            onProductEdited: _refreshScreen,
          ),
        );
      },
    );
  }

  void searchProductModalBottomSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SearchProductSheet(
        products: Products.products,
        onProductUpdated: _refreshScreen,
      ),
    );
  }

  void lowStockModalBottomSheet() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (context) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(10),
          child: ShowProducts(
            title: 'Low Stock Alert',
            subTitle: ' ',
            filteredCondition: (product) {
              final int? s = StockAlerts.stockOf(product);
              return s != null && s >= 0 && s <= StockAlerts.lowStockLimit;
            },
            products: Products.products,
            onProductEdited: _refreshScreen,
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _changes.removeListener(_refreshScreen);
    _addProductTEController.dispose();
    _barcodeTEController.dispose();
    _discountTEController.dispose();
    _ogPriceTEController.dispose();
    _sellPriceTEController.dispose();
    _productCategoryTEController.dispose();
    _productStockTEController.dispose();
    super.dispose();
  }
}
