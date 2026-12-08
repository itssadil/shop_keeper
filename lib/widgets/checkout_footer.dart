import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';

/// The bottom of the wide Sell screen's cart panel, always in view: the
/// order summary (subtotal, discounts and other adjustments when there are
/// any, tax, and a prominent Total Payable) and the Charge button. Charge
/// is off while [onCharge] is null (an empty cart, or cash tendered short
/// of the total).
class CheckoutFooter extends StatelessWidget {
  const CheckoutFooter({
    super.key,
    required this.subtotal,
    this.discounts = 0,
    this.tax = 0,
    this.taxLabel = 'Tax',
    this.adjustments = const [],
    required this.total,
    required this.onCharge,
  });

  final double subtotal;

  /// Shown only when above 0.
  final double discounts;
  final double tax;
  final String taxLabel;

  /// Extra rows under Discounts (e.g. the member's tier discount).
  final List<Widget> adjustments;

  final double total;
  final VoidCallback? onCharge;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String cur = Currencies.selectedSymbol;
    String money(double v) => '$cur${v.toStringAsFixed(2)}';
    Widget line(String label, String value, Key key, {Color? valueColor}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: p.textMuted,
                  ),
                ),
              ),
              Text(
                value,
                key: key,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: valueColor ?? p.textPrimary,
                ),
              ),
            ],
          ),
        );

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
          line('Subtotal', money(subtotal), const Key('checkout-subtotal')),
          if (discounts > 0)
            line(
              'Discounts',
              '-${money(discounts)}',
              const Key('checkout-discounts'),
              valueColor: p.success,
            ),
          ...adjustments,
          if (tax > 0) line(taxLabel, money(tax), const Key('checkout-tax')),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Divider(height: 1, color: p.border),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  'Total Payable',
                  key: const Key('checkout-total-label'),
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: p.textPrimary,
                  ),
                ),
              ),
              Text(
                money(total),
                key: const Key('checkout-total'),
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                  color: p.primary,
                ),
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
                    : 'Charge ${money(total)}',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
