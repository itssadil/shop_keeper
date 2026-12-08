import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// The Sell screen's search bar: scan a barcode (a physical scanner types
/// it and presses Enter, which reaches [onSubmitted]) or search by name.
///
/// A clear (×) button shows while there's text. On the right, the camera
/// scan button when [onScanPressed] is set (the camera scanner is on for
/// this device); otherwise a scanner icon saying a hardware scanner can
/// be used straight away.
class CartSearchBar extends StatefulWidget {
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onScanPressed;

  /// The × button cleared the text.
  final VoidCallback? onCleared;

  static const String hint = 'Scan barcode or search item...';

  const CartSearchBar({
    super.key,
    this.controller,
    this.onChanged,
    this.onSubmitted,
    this.onScanPressed,
    this.onCleared,
  });

  @override
  State<CartSearchBar> createState() => _CartSearchBarState();
}

class _CartSearchBarState extends State<CartSearchBar> {
  TextEditingController? _own;

  TextEditingController get _controller =>
      widget.controller ?? (_own ??= TextEditingController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  void _clear() {
    _controller.clear();
    widget.onChanged?.call('');
    widget.onCleared?.call();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final OutlineInputBorder border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: p.border),
    );
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: p.shadow,
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _controller,
        builder: (context, value, _) => TextFormField(
          key: const ValueKey('cart-search'),
          controller: _controller,
          onChanged: widget.onChanged,
          onFieldSubmitted: widget.onSubmitted,
          textInputAction: TextInputAction.search,
          style: TextStyle(fontSize: 15, color: p.textPrimary),
          decoration: InputDecoration(
            hintText: CartSearchBar.hint,
            hintStyle: TextStyle(color: p.textMuted),
            filled: true,
            fillColor: p.surface,
            contentPadding: const EdgeInsets.symmetric(vertical: 16),
            border: border,
            enabledBorder: border,
            focusedBorder: border.copyWith(
              borderSide: BorderSide(color: p.primary, width: 1.6),
            ),
            prefixIcon: Icon(Icons.search_rounded, color: p.textMuted),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (value.text.isNotEmpty)
                  IconButton(
                    key: const ValueKey('cart-search-clear'),
                    tooltip: 'Clear',
                    onPressed: _clear,
                    icon: Icon(Icons.close_rounded, color: p.textMuted),
                  ),
                if (widget.onScanPressed != null)
                  IconButton(
                    key: const ValueKey('cart-camera-scan'),
                    tooltip: 'Scan with camera',
                    onPressed: widget.onScanPressed,
                    icon: Icon(
                      Icons.document_scanner_outlined,
                      color: p.primary,
                    ),
                  )
                else
                  Tooltip(
                    key: const ValueKey('cart-scanner-ready'),
                    message: 'Scanner ready: scan a barcode',
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Icon(
                        Icons.qr_code_scanner_rounded,
                        color: p.textMuted,
                      ),
                    ),
                  ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
