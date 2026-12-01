import 'package:flutter/material.dart';

/// The Sell screen's search bar. The camera button shows only when
/// [onScanPressed] is set (the camera scanner is on for this device);
/// [onSubmitted] receives Enter, which a physical scanner presses after
/// typing a code into the focused field.
class CartSearchBar extends StatelessWidget {
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onScanPressed;

  const CartSearchBar({
    super.key,
    this.controller,
    this.onChanged,
    this.onSubmitted,
    this.onScanPressed,
  });

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      key: const ValueKey('cart-search'),
      controller: controller,
      onChanged: onChanged,
      onFieldSubmitted: onSubmitted,
      decoration: InputDecoration(
        labelText: 'Search item',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: onScanPressed == null
            ? null
            : IconButton(
                key: const ValueKey('cart-camera-scan'),
                tooltip: 'Scan with camera',
                onPressed: onScanPressed,
                icon: const Icon(Icons.document_scanner_outlined),
              ),
      ),
    );
  }
}
