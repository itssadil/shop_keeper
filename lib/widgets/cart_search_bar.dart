import 'package:flutter/material.dart';

class CartSearchBar extends StatelessWidget {
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onScanPressed;

  const CartSearchBar({
    super.key,
    this.controller,
    this.onChanged,
    this.onScanPressed,
  });

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: 'Search item',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: IconButton(
          onPressed: onScanPressed ?? () {},
          icon: const Icon(Icons.document_scanner_outlined),
        ),
      ),
    );
  }
}