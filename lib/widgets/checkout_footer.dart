import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';

/// The bottom of the wide Sell screen's cart panel: subtotal, total and the
/// Charge button, always in view. Charge is off while [onCharge] is null
/// (an empty cart, or cash tendered short of the total).
class CheckoutFooter extends StatelessWidget {
  const CheckoutFooter({
    super.key,
    required this.subtotal,
    required this.total,
    required this.onCharge,
  });

  final double subtotal;
  final double total;
  final VoidCallback? onCharge;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String cur = Currencies.selectedSymbol;
    TextStyle row(double size, FontWeight w, Color c) =>
        TextStyle(fontSize: size, fontWeight: w, color: c);
    return Container(
      key: const Key('checkout-footer'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Subtotal',
                  style: row(13, FontWeight.w500, p.textMuted),
                ),
              ),
              Text(
                '$cur${subtotal.toStringAsFixed(2)}',
                key: const Key('checkout-subtotal'),
                style: row(13, FontWeight.w600, p.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Total',
                  style: row(18, FontWeight.w800, p.textPrimary),
                ),
              ),
              Text(
                '$cur${total.toStringAsFixed(2)}',
                key: const Key('checkout-total'),
                style: row(22, FontWeight.w800, p.textPrimary),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 52,
            child: FilledButton.icon(
              key: const Key('checkout-charge'),
              onPressed: onCharge,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              icon: const Icon(Icons.payments_rounded),
              label: Text(
                onCharge == null && total <= 0
                    ? 'Charge'
                    : 'Charge $cur${total.toStringAsFixed(2)}',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
