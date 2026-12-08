import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/custom_texts.dart';

class EmptyCartPlaceholder extends StatelessWidget {
  final String message;

  const EmptyCartPlaceholder({
    super.key,
    this.message = 'Scan a barcode, search above, or tap a quick key',
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36),
      child: Column(
        children: [
          IconBadge(
            Icons.shopping_basket_outlined,
            size: 64,
            color: context.pal.textMuted,
          ),
          const SizedBox(height: 14),
          CustomTexts.subTitleText(title: message),
        ],
      ),
    );
  }
}
