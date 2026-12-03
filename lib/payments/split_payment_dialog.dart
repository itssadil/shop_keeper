import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/payments/split_payment.dart';
import 'package:shopkeeper/payments/vouchers.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// Opens the split payment dialog for [total]. Returns the tenders (summing
/// to the total) or null when cancelled. Vouchers / store credit go first;
/// [memberId] offers that member's store credit in one tap.
Future<List<TenderPart>?> showSplitPayment(
  BuildContext context, {
  required double total,
  String memberId = '',
}) => showDialog<List<TenderPart>>(
  context: context,
  barrierDismissible: false,
  builder: (_) => SplitPaymentDialog(total: total, memberId: memberId),
);

class SplitPaymentDialog extends StatefulWidget {
  const SplitPaymentDialog({
    super.key,
    required this.total,
    this.memberId = '',
  });
  final double total;
  final String memberId;

  @override
  State<SplitPaymentDialog> createState() => _SplitPaymentDialogState();
}

class _SplitPaymentDialogState extends State<SplitPaymentDialog> {
  final List<TenderPart> _parts = [];
  final TextEditingController _amount = TextEditingController();
  final TextEditingController _code = TextEditingController();
  // Vouchers go through the code box above, never as a plain method.
  final List<String> _methods = Vouchers.plainMethods(PaymentMethods.methods);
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
    _code.dispose();
    super.dispose();
  }

  double get _paid => _parts.fold(0.0, (s, p) => s + p.amount);
  double get _left => ProductPricingHelper.roundMoney(widget.total - _paid);

  /// Amount a voucher already pays in this split.
  double _usedOn(String code) => _parts
      .where((p) => p.voucherCode == code)
      .fold(0.0, (s, p) => s + p.amount);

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

  void _addVoucher(String code) {
    final String? problem = Vouchers.problemWith(code);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    final Voucher v = Vouchers.find(code)!;
    if (_usedOn(v.code) > 0) {
      setState(() => _problem = '${v.code} is already used on this sale.');
      return;
    }
    final double use = Vouchers.usableFor(v.code, _left);
    if (use <= 0) {
      setState(() => _problem = 'Nothing left to pay.');
      return;
    }
    setState(() {
      // Vouchers first, then the rest with other methods.
      _parts.insert(0, TenderPart(v.kindLabel, use, voucherCode: v.code));
      _problem = null;
      _code.clear();
      _refill();
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String cur = Currencies.selectedSymbol;
    final String? check = SalePayments.validate(_parts, widget.total);
    final List<Voucher> credit = [
      for (final Voucher v in Vouchers.creditFor(widget.memberId))
        if (_usedOn(v.code) == 0) v,
    ];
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
                  leading: Icon(
                    _parts[i].voucherCode.isEmpty
                        ? PaymentMethods.iconFor(_parts[i].method)
                        : Icons.card_giftcard_rounded,
                  ),
                  title: Text(
                    '${_parts[i].method}'
                    '${_parts[i].voucherCode.isEmpty ? '' : ' ${_parts[i].voucherCode}'}',
                  ),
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
                for (final Voucher v in credit)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: OutlinedButton.icon(
                      key: Key('use-credit-${v.code}'),
                      onPressed: () => _addVoucher(v.code),
                      icon: const Icon(Icons.savings_outlined, size: 18),
                      label: Text(
                        'Use store credit ${v.code} '
                        '($cur${v.balance.toStringAsFixed(2)})',
                      ),
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('voucher-code'),
                        controller: _code,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: 'Gift voucher / credit code',
                          isDense: true,
                        ),
                        onSubmitted: _addVoucher,
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      key: const Key('voucher-apply'),
                      onPressed: () => _addVoucher(_code.text),
                      child: const Text('Apply'),
                    ),
                  ],
                ),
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
