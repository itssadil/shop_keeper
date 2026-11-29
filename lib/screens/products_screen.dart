import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/custom_colors.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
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

  bool _isPresetDiscount(dynamic item) {
    if (item is! Map) return false;
    final String barcode =
    (item['barcode']?.toString() ?? '').trim().toLowerCase();
    final String name = (item['name']?.toString() ?? '').trim().toLowerCase();
    return barcode != Discounts.additionalDiscountBarcode &&
        barcode != 'discount' &&
        name != 'additional discount';
  }

  void _showAddDiscountDialog({VoidCallback? onDiscountAdded}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      builder: (_) => AddDiscountSheet(
        onAddDiscount: ({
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
  }

  @override
  Widget build(BuildContext context) {
    final int lowStockCount = Products.products
        .where((product) => ((product['stock'] as num?) ?? 0) <= 5)
        .length;

    final List sortedProducts = List.from(Products.products)
      ..sort(
            (a, b) => (a['name']?.toString() ?? '').toLowerCase().compareTo(
          (b['name']?.toString() ?? '').toLowerCase(),
        ),
      );

    return Padding(
      padding: const EdgeInsets.all(15),
      child: ListView(
        children: [
          rowItems(),
          const SizedBox(height: 10),
          CustomTexts.titleText(title: 'Inventory & Admin'),
          const SizedBox(height: 5),
          inventory(lowStockCount),
          const SizedBox(height: 10),
          ShowProducts(
            title: 'Products',
            isForCart: false,
            subTitle: 'Tap to Edit',
            filteredCondition: (product) => true,
            products: sortedProducts,
            onProductEdited: _refreshScreen,
          ),
          const SizedBox(height: 10),
        ],
      ),
    );
  }

  Widget rowItems() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          rowSingleItemCard(title: 'Add Product', icon: Icons.add, index: 0),
          rowSingleItemCard(
            title: 'Discounts',
            icon: Icons.local_offer_outlined,
            index: 1,
          ),
          rowSingleItemCard(
            title: 'Out of Stock',
            icon: Icons.remove_shopping_cart_outlined,
            index: 2,
          ),
          rowSingleItemCard(
            title: 'Search Product',
            icon: Icons.search,
            index: 3,
          ),
        ],
      ),
    );
  }

  Widget rowSingleItemCard({
    required IconData icon,
    required String title,
    required int index,
  }) {
    return Card(
      child: InkWell(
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
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            children: [
              Icon(icon, size: 20, color: CustomColors.primaryColor),
              const SizedBox(height: 5),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget inventory(int lowStockCount) {
    return Row(
      children: [
        Expanded(
          child: Card(
            color: CustomColors.primaryColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Padding(
              padding: EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Today's Sales",
                    style: TextStyle(color: Colors.white, fontSize: 10),
                  ),
                  TodaysSalesValueText(
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: Card(
            color: Colors.orange.shade50,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: Colors.orange.shade200),
              borderRadius: BorderRadius.circular(10),
            ),
            child: InkWell(
              onTap: () => lowStockModalBottomSheet(),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Low Stock Alert',
                      style: TextStyle(
                        color: Colors.orange.shade900,
                        fontSize: 10,
                      ),
                    ),
                    Text(
                      '$lowStockCount Items',
                      style: TextStyle(
                        color: Colors.red.shade700,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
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
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      builder: (_) => AddProductSheet(
        products: Products.products,
        onProductUpdated: _refreshScreen,
        onAddProduct: (newProduct) {
          setState(() {
            Products.products.add(newProduct);
          });
        },
      ),
    );
  }

  void discountsModalBottomSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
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
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      builder: (context) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(10),
          child: ShowProducts(
            title: 'Out of Stock',
            subTitle: ' ',
            filteredCondition: (product) => product['stock'] == 0,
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
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      builder: (_) => SearchProductSheet(
        products: Products.products,
        onProductUpdated: _refreshScreen,
      ),
    );
  }

  void lowStockModalBottomSheet() {
    showModalBottomSheet(
      context: context,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      builder: (context) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(10),
          child: ShowProducts(
            title: 'Low Stock Alert',
            subTitle: ' ',
            filteredCondition: (product) =>
            product['stock'] >= 0 && product['stock'] <= 5,
            products: Products.products,
            onProductEdited: _refreshScreen,
          ),
        );
      },
    );
  }

  @override
  void dispose() {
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