import 'package:flutter/material.dart';
import 'package:shopkeeper/products/category_widgets.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/reports/reports_screen.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/stock/stock_screen.dart';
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

    final List sortedProducts = List.from(Products.products)
      ..sort(
        (a, b) => (a['name']?.toString() ?? '').toLowerCase().compareTo(
          (b['name']?.toString() ?? '').toLowerCase(),
        ),
      );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: ListView(
        children: [
          const SizedBox(height: 4),
          inventory(lowStockCount),
          const SizedBox(height: 12),
          rowItems(),
          const SizedBox(height: 16),
          _productsWithCategories(sortedProducts),
          const SizedBox(height: 10),
        ],
      ),
    );
  }

  /// The chosen category filter; null is "All".
  String? _category;

  /// From this width the category list sits in a column on the left.
  static const double _categoryColumnWidth = 600;

  /// The product list with the category filter: "All", then the store's
  /// categories, in a column on the left (wide) or a row of chips above
  /// the list (narrow).
  Widget _productsWithCategories(List sortedProducts) {
    final String? chosen = _category;
    // A category deleted or renamed meanwhile: back to "All".
    if (chosen != null &&
        !ProductCategories.all.any(
          (c) => c.toLowerCase() == chosen.toLowerCase(),
        )) {
      _category = null;
    }
    final Widget list = ShowProducts(
      key: ValueKey('products-list-${_category ?? ''}'),
      title: _category ?? 'Products',
      isForCart: false,
      subTitle: 'Tap to Edit',
      filteredCondition: (product) =>
          ProductCategories.matches(product, _category),
      products: sortedProducts,
      onProductEdited: _refreshScreen,
    );
    void choose(String? c) => setState(() => _category = c);
    final bool wide = MediaQuery.sizeOf(context).width >= _categoryColumnWidth;
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CategoryFilter(
            selected: _category,
            onSelected: choose,
            vertical: false,
          ),
          const SizedBox(height: 8),
          list,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 180,
          child: CategoryFilter(selected: _category, onSelected: choose),
        ),
        const SizedBox(width: 12),
        Expanded(child: list),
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
        [Icons.inventory_rounded, 'Stock Control', 4],
        [Icons.playlist_add_check_rounded, 'Reorder', 5],
        [Icons.insights_rounded, 'Reports', 6],
        [Icons.label_outline_rounded, 'Categories', 7],
      ],
    ];
    return Column(
      children: [
        for (int r = 0; r < rows.length; r++) ...[
          if (r > 0) const SizedBox(height: 8),
          Row(
            children: [
              for (int i = 0; i < rows[r].length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: rowSingleItemCard(
                    icon: rows[r][i][0] as IconData,
                    title: rows[r][i][1] as String,
                    index: rows[r][i][2] as int,
                  ),
                ),
              ],
            ],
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
          case 4:
            _open(const StockScreen(reorderFirst: false));
          case 5:
            _open(const StockScreen());
          case 6:
            _open(const ReportsScreen());
          case 7:
            _open(const CategoriesScreen());
        }
      },
      child: Column(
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

  Widget inventory(int lowStockCount) {
    final p = context.pal;
    final bool hasLow = lowStockCount > 0;
    final Color alert = hasLow ? p.warning : p.success;
    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [p.heroTop, p.heroBottom],
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Today's Sales",
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
                SizedBox(height: 4),
                TodaysSalesValueText(
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: SurfaceCard(
            padding: const EdgeInsets.all(16),
            borderColor: alert.withValues(alpha: 0.5),
            onTap: () => lowStockModalBottomSheet(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      hasLow
                          ? Icons.warning_amber_rounded
                          : Icons.check_circle_outline_rounded,
                      size: 14,
                      color: alert,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'Low Stock Alert',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.textMuted, fontSize: 12),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '$lowStockCount Items',
                  style: TextStyle(
                    color: alert,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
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
