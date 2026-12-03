import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/payments/split_payment.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// Opens the split payment dialog for [total]. Returns the tenders (summing
/// to the total) or null when cancelled.
Future<List<TenderPart>?> showSplitPayment(
  BuildContext context, {
  required double total,
}) => showDialog<List<TenderPart>>(
  context: context,
  barrierDismissible: false,
  builder: (_) => SplitPaymentDialog(total: total),
);

class SplitPaymentDialog extends StatefulWidget {
  const SplitPaymentDialog({super.key, required this.total});
  final double total;

  @override
  State<SplitPaymentDialog> createState() => _SplitPaymentDialogState();
}

class _SplitPaymentDialogState extends State<SplitPaymentDialog> {
  final List<TenderPart> _parts = [];
  final TextEditingController _amount = TextEditingController();
  final List<String> _methods = PaymentMethods.methods.isEmpty
      ? const ['Cash']
      : List<String>.of(PaymentMethods.methods);
  late String _method = _methods.contains('Cash') ? 'Cash' : _methods.first;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _amount.text = _left.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  double get _paid => _parts.fold(0.0, (s, p) => s + p.amount);
  double get _left => ProductPricingHelper.roundMoney(widget.total - _paid);

  void _refill() => _amount.text = _left > 0 ? _left.toStringAsFixed(2) : '';

  void _addMethod() {
    final double? v = double.tryParse(_amount.text.trim());
    if (v == null || v <= 0) {
      setState(() => _problem = 'Enter an amount above zero.');
      return;
    }
    final double amount = ProductPricingHelper.roundMoney(v);
    if (amount > _left + 0.004) {
      setState(
        () => _problem =
            'Only ${Currencies.selectedSymbol}${_left.toStringAsFixed(2)} '
            'left to pay.',
      );
      return;
    }
    setState(() {
      _parts.add(TenderPart(_method, amount));
      _problem = null;
      _refill();
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String cur = Currencies.selectedSymbol;
    final String? check = SalePayments.validate(_parts, widget.total);
    return AlertDialog(
      key: const Key('split-dialog'),
      title: Text('Split payment · $cur${widget.total.toStringAsFixed(2)}'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (int i = 0; i < _parts.length; i++)
                ListTile(
                  key: Key('split-part-$i'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(PaymentMethods.iconFor(_parts[i].method)),
                  title: Text(_parts[i].method),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('$cur${_parts[i].amount.toStringAsFixed(2)}'),
                      IconButton(
                        key: Key('split-remove-$i'),
                        tooltip: 'Remove',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () => setState(() {
                          _parts.removeAt(i);
                          _refill();
                        }),
                      ),
                    ],
                  ),
                ),
              Text(
                _left > 0.004
                    ? 'Left to pay: $cur${_left.toStringAsFixed(2)}'
                    : 'Fully paid',
                key: const Key('split-left'),
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: _left > 0.004 ? p.warning : p.success,
                ),
              ),
              if (_left > 0.004) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: const Key('split-method'),
                        initialValue: _method,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Method',
                          isDense: true,
                        ),
                        items: [
                          for (final String m in _methods)
                            DropdownMenuItem(value: m, child: Text(m)),
                        ],
                        onChanged: (m) =>
                            setState(() => _method = m ?? _method),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 110,
                      child: TextField(
                        key: const Key('split-amount'),
                        controller: _amount,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                        ],
                        decoration: InputDecoration(
                          labelText: 'Amount',
                          prefixText: cur,
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    key: const Key('split-add'),
                    onPressed: _addMethod,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add payment'),
                  ),
                ),
              ],
              if (_problem != null)
                Text(
                  _problem!,
                  key: const Key('split-error'),
                  style: TextStyle(color: p.danger),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('split-confirm'),
          onPressed: check == null
              ? () => Navigator.pop(context, List<TenderPart>.of(_parts))
              : null,
          child: const Text('Complete sale'),
        ),
      ],
    );
  }
}
