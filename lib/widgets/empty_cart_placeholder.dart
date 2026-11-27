import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/custom_texts.dart';

class EmptyCartPlaceholder extends StatelessWidget {
  final String message;

  const EmptyCartPlaceholder({
    super.key,
    this.message = 'Add items to active cart.',
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const SizedBox(height: 50),
        const Icon(
          Icons.remove_shopping_cart_outlined,
          size: 60,
          color: Colors.tealAccent,
        ),
        const SizedBox(height: 10),
        CustomTexts.subTitleText(title: message),
      ],
    );
  }
}