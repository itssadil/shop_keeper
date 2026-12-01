import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_promo_helper.dart';

class FreeItemDiscountSection extends StatelessWidget {
  final TextEditingController freeQtyController;
  final TextEditingController freeCountController;
  final String? selectedFreeProductName;
  final ValueChanged<String?> onProductChanged;

  const FreeItemDiscountSection({
    super.key,
    required this.freeQtyController,
    required this.freeCountController,
    required this.selectedFreeProductName,
    required this.onProductChanged,
  });

  @override
  Widget build(BuildContext context) {
    final List<String> names = Products.products
        .map((p) => p['name'].toString())
        .toSet()
        .toList();
    if (selectedFreeProductName != null &&
        !names.contains(selectedFreeProductName)) {
      names.insert(0, selectedFreeProductName!);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CustomTexts.subTitleText(title: 'Select Free Product'),
        const SizedBox(height: 5),
        DropdownButtonFormField<String>(
          initialValue: selectedFreeProductName,
          items: names
              .map((n) => DropdownMenuItem<String>(value: n, child: Text(n)))
              .toList(),
          onChanged: onProductChanged,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: freeQtyController,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onEditingComplete: () {
            ProductPromoHelper.parseAndClamp(freeQtyController, minValue: 1);
            FocusScope.of(context).unfocus();
          },
          onTapOutside: (_) =>
              ProductPromoHelper.parseAndClamp(freeQtyController, minValue: 1),
          decoration: const InputDecoration(
            labelText: 'Free Product Quantity',
            helperText: 'Minimum 1',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: freeCountController,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onEditingComplete: () {
            ProductPromoHelper.parseAndClamp(freeCountController, minValue: 1);
            FocusScope.of(context).unfocus();
          },
          onTapOutside: (_) => ProductPromoHelper.parseAndClamp(
            freeCountController,
            minValue: 1,
          ),
          decoration: const InputDecoration(
            labelText: 'Minimum Buy',
            border: OutlineInputBorder(),
          ),
        ),
      ],
    );
  }
}
