import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/custom_colors.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/add_discount_sheet.dart';
import 'package:shopkeeper/widgets/add_product_sheet.dart';
import 'package:shopkeeper/widgets/search_product_sheet.dart';
import 'package:shopkeeper/widgets/show_products.dart';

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

  void _showAddDiscountDialog() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      builder: (_) => AddDiscountSheet(
        onAddDiscount: ({
          required String name,
          required String barcode,
          required double ogPrice,
          required String discountType,
          required double discountValue,
        }) {
          _addDiscountItem(
            name: name,
            barcode: barcode,
            ogPrice: ogPrice,
            discountType: discountType,
            discountValue: discountValue,
          );
        },
      ),
    );
  }

  void _addDiscountItem({
    required String name,
    required String barcode,
    required double ogPrice,
    required String discountType,
    required double discountValue,
  }) {
    final Map<String, dynamic> newDiscount = {
      'type': 'discount',
      'name': name,
      'barcode': barcode,
      'ogPrice': ogPrice,
      'price': 0.0,
      'discountType': discountType,
      'discountValue': discountValue,
      'freeCount': 0,
      'freeProductName': '',
      'freeProductPrice': 0.0,
      'freeProductQty': 0,
      'stock': 1,
      'isSelected': false,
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
            title: 'Discounts',
            isForCart: false,
            subTitle: 'Tap to Edit',
            filteredCondition: (product) => true,
            products: Discounts.discounts,
            onProductEdited: _refreshScreen,
            child: TextButton(
              onPressed: _showAddDiscountDialog,
              child: CustomTexts.subTitleText(title: 'Add Discounts'),
            ),
          ),
          const SizedBox(height: 5),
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
            title: 'Scan Item',
            icon: Icons.document_scanner,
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
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  Text(
                    "Today's Sales",
                    style: TextStyle(color: Colors.white, fontSize: 10),
                  ),
                  Text(
                    '\$2,845.48',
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
        onAddProduct: (newProduct) {
          setState(() {
            Products.products.add(newProduct);
          });
        },
      ),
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


