import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/payments/vouchers.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/currencies.dart';

/// Gift vouchers and store credit: what is still owed, every code with its
/// balance and history, selling a gift voucher, and checking a balance.
class VouchersScreen extends StatefulWidget {
  const VouchersScreen({super.key});

  @override
  State<VouchersScreen> createState() => _VouchersScreenState();
}

class _VouchersScreenState extends State<VouchersScreen> {
  String _money(double v) =>
      '${Currencies.selectedSymbol}${v.toStringAsFixed(2)}';

  Future<void> _sell() async {
    final Voucher? v = await showDialog<Voucher>(
      context: context,
      builder: (_) => const SellVoucherDialog(),
    );
    if (v == null || !mounted) return;
    AppData.instance.saveSoon();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('voucher-sold'),
        title: const Text('Gift voucher sold'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SelectableText(
              v.code,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(
              '${_money(v.balance)} · valid until '
              '${ReceiptData.formatDate(v.expiresAt!).substring(0, 10)}',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: v.code)),
            child: const Text('Copy code'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  void _details(Voucher v) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView(
        key: const Key('voucher-history'),
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Text(
            '${v.code} · ${v.kindLabel}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          if (v.memberName.isNotEmpty) Text('Member: ${v.memberName}'),
          Text('Balance ${_money(v.balance)} of ${_money(v.initial)}'),
          for (final VoucherMove m in v.moves.reversed)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${m.type[0].toUpperCase()}${m.type.substring(1)} '
                '${m.amount < 0 ? '-' : '+'}${_money(m.amount.abs())}',
              ),
              subtitle: Text(
                [
                  ReceiptData.formatDate(m.at),
                  if (m.receipt.isNotEmpty) m.receipt,
                  if (m.till.isNotEmpty) 'till ${m.till}',
                ].join(' · '),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Scaffold(
      appBar: AppBar(title: const Text('Gift vouchers & store credit')),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('sell-voucher'),
        onPressed: AppData.instance.namespace == AppData.demoNamespace
            ? null
            : _sell,
        icon: const Icon(Icons.card_giftcard_rounded),
        label: const Text('Sell gift voucher'),
      ),
      body: ValueListenableBuilder<List<Voucher>>(
        valueListenable: Vouchers.all,
        builder: (context, all, _) {
          final List<Voucher> sorted = [...all]
            ..sort((a, b) => b.issuedAt.compareTo(a.issuedAt));
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: [
              SurfaceCard(
                key: const Key('voucher-liability'),
                child: Text(
                  'Still owed on vouchers and credit: '
                  '${_money(Vouchers.outstanding())}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              if (sorted.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'No gift vouchers or store credit yet. Sell a voucher '
                    'here, or refund a sale as store credit from History.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.textMuted),
                  ),
                ),
              for (final Voucher v in sorted)
                ListTile(
                  key: Key('voucher-${v.code}'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    v.kind == VoucherKind.gift
                        ? Icons.card_giftcard_rounded
                        : Icons.savings_outlined,
                    color: v.isUsable() ? p.primary : p.textMuted,
                  ),
                  title: Text(v.code),
                  subtitle: Text(
                    [
                      v.kindLabel,
                      if (v.memberName.isNotEmpty) v.memberName,
                      if (v.isExpired()) 'expired',
                    ].join(' · '),
                  ),
                  trailing: Text(
                    _money(v.balance),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  onTap: () => _details(v),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Sells a gift voucher: amount and how it was paid. Cash goes into the
/// open shift's cash book (a voucher sale is not a product sale: the money
/// is owed until the voucher is spent).
class SellVoucherDialog extends StatefulWidget {
  const SellVoucherDialog({super.key});

  @override
  State<SellVoucherDialog> createState() => _SellVoucherDialogState();
}

class _SellVoucherDialogState extends State<SellVoucherDialog> {
  final TextEditingController _amount = TextEditingController();
  // A voucher can't be paid for with a voucher.
  final List<String> _methods = Vouchers.plainMethods(PaymentMethods.methods);
  late String _method = _methods.contains('Cash') ? 'Cash' : _methods.first;
  String? _problem;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _save() {
    final double? amount = double.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) {
      setState(() => _problem = 'Enter the voucher amount.');
      return;
    }
    final bool cash = _method.toLowerCase() == 'cash';
    if (cash && CashBook.instance.currentShift == null) {
      setState(
        () => _problem =
            'Open a shift in the Cash Book first, so the cash is counted.',
      );
      return;
    }
    try {
      final Voucher v = Vouchers.issue(
        kind: VoucherKind.gift,
        amount: amount,
        receipt: 'Sold for $_method',
      );
      if (cash) {
        CashBook.instance.record(
          CashEntryType.cashIn,
          v.balance,
          note: 'Gift voucher ${v.code} sold',
        );
      }
      Navigator.pop(context, v);
    } on ArgumentError catch (e) {
      setState(() => _problem = '${e.message}');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('sell-voucher-dialog'),
      title: const Text('Sell gift voucher'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('sell-voucher-amount'),
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
            decoration: InputDecoration(
              labelText: 'Amount',
              prefixText: Currencies.selectedSymbol,
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: const Key('sell-voucher-method'),
            initialValue: _method,
            decoration: const InputDecoration(labelText: 'Paid with'),
            items: [
              for (final String m in _methods)
                DropdownMenuItem(value: m, child: Text(m)),
            ],
            onChanged: (m) => setState(() => _method = m ?? _method),
          ),
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _problem!,
                key: const Key('sell-voucher-error'),
                style: TextStyle(color: context.pal.danger),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('sell-voucher-confirm'),
          onPressed: _save,
          child: const Text('Sell'),
        ),
      ],
    );
  }
}
