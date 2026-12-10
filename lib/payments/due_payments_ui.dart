import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shopkeeper/payments/due_payments.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/printing/printer_settings.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/printing/receipt_printer.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/print_receipt_widget.dart';

/// Who owes a Due Payment sale.
typedef DueCustomer = ({String name, String phone});

String _money(double v) =>
    '${Currencies.selectedSymbol}${v.toStringAsFixed(2)}';

/// Asks for the customer of a Due Payment sale: name (required) and phone
/// (optional). Null when cancelled.
Future<DueCustomer?> showDueCustomerDialog(
  BuildContext context, {
  required double amount,
}) => showDialog<DueCustomer>(
  context: context,
  builder: (_) => _DueCustomerDialog(amount: amount),
);

class _DueCustomerDialog extends StatefulWidget {
  const _DueCustomerDialog({required this.amount});
  final double amount;

  @override
  State<_DueCustomerDialog> createState() => _DueCustomerDialogState();
}

class _DueCustomerDialogState extends State<_DueCustomerDialog> {
  final GlobalKey<FormState> _form = GlobalKey<FormState>();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _phone = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _save() {
    if (!(_form.currentState?.validate() ?? false)) return;
    Navigator.of(context)
        .pop((name: _name.text.trim(), phone: _phone.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return AlertDialog(
      key: const Key('due-customer-dialog'),
      scrollable: true,
      title: const Text('Due Payment'),
      content: SizedBox(
        width: 360,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'The customer pays ${_money(widget.amount)} later. '
                'The sale is saved as due and stock is taken now.',
                style: TextStyle(fontSize: 13, color: p.textMuted),
              ),
              const SizedBox(height: 14),
              TextFormField(
                key: const Key('due-customer-name'),
                controller: _name,
                autofocus: true,
                maxLength: DuePayments.maxNameLength,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Customer name *',
                  counterText: '',
                ),
                validator: DuePayments.validateName,
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: const Key('due-customer-phone'),
                controller: _phone,
                maxLength: DuePayments.maxPhoneLength,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _save(),
                decoration: const InputDecoration(
                  labelText: 'Phone number (optional)',
                  counterText: '',
                ),
                validator: DuePayments.validatePhone,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('due-customer-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('due-customer-save'),
          onPressed: _save,
          child: const Text('Save as due'),
        ),
      ],
    );
  }
}

/// Asks how a due sale was paid. Returns the method, or null when
/// cancelled.
Future<String?> showSettleDueDialog(BuildContext context, Map sale) =>
    showDialog<String>(
      context: context,
      builder: (_) => _SettleDueDialog(sale: sale),
    );

class _SettleDueDialog extends StatefulWidget {
  const _SettleDueDialog({required this.sale});
  final Map sale;

  @override
  State<_SettleDueDialog> createState() => _SettleDueDialogState();
}

class _SettleDueDialogState extends State<_SettleDueDialog> {
  late final List<String> _methods = [
    for (final String m in PaymentMethods.methods)
      if (!DuePayments.isMethod(m)) m,
  ];
  String? _method;

  @override
  void initState() {
    super.initState();
    _method = _methods.contains('Cash')
        ? 'Cash'
        : (_methods.isEmpty ? null : _methods.first);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final Map sale = widget.sale;
    return AlertDialog(
      key: const Key('due-settle-dialog'),
      scrollable: true,
      title: const Text('Complete payment'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              DuePayments.customerName(sale),
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
            Text(
              'Receipt ${sale['receiptNumber'] ?? ''}',
              style: TextStyle(fontSize: 12, color: p.textMuted),
            ),
            const SizedBox(height: 10),
            Text(
              'Amount due: ${_money(DuePayments.amountOf(sale))}',
              key: const Key('due-settle-amount'),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Paid with',
              style: TextStyle(fontSize: 12, color: p.textMuted),
            ),
            const SizedBox(height: 8),
            if (_methods.isEmpty)
              Text(
                'Turn on a payment method in Profile first.',
                style: TextStyle(color: p.danger),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final String m in _methods)
                    ChoiceChip(
                      key: Key('due-settle-method-$m'),
                      selected: m == _method,
                      showCheckmark: false,
                      avatar: Icon(
                        PaymentMethods.iconFor(m),
                        size: 16,
                        color: m == _method ? p.onPrimary : p.primary,
                      ),
                      label: Text(m),
                      labelStyle: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: m == _method ? p.onPrimary : p.textPrimary,
                      ),
                      selectedColor: p.primary,
                      backgroundColor: p.surfaceAlt,
                      side: BorderSide(
                        color: m == _method ? p.primary : p.border,
                      ),
                      onSelected: (_) => setState(() => _method = m),
                    ),
                ],
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('due-settle-confirm'),
          onPressed: _method == null
              ? null
              : () => Navigator.of(context).pop(_method),
          child: const Text('Mark as paid'),
        ),
      ],
    );
  }
}

/// Settles [sale] after asking how it was paid: saves the paid revision
/// (it syncs like any sale change), prints when the till prints
/// automatically, and offers the receipt. Returns the paid sale, or null
/// when cancelled or the sale was paid meanwhile.
Future<Map<String, dynamic>?> completeDuePayment(
  BuildContext context,
  Map sale,
) async {
  final String? method = await showSettleDueDialog(context, sale);
  if (method == null || !context.mounted) return null;
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);

  // Act on the newest copy (another till may have settled it meanwhile).
  final List history = History.historyNotifier.value;
  final int index = DuePayments.indexIn(history, sale);
  final dynamic current = index == -1 ? sale : history[index];
  if (current is! Map || !DuePayments.isOutstanding(current)) {
    messenger.showSnackBar(
      const SnackBar(content: Text('This sale was already paid.')),
    );
    return null;
  }

  final Map<String, dynamic> paid = DuePayments.settled(
    current,
    paidWith: method,
    at: DateTime.now(),
    deviceId: LocalStore.instance.deviceId,
    tillId: TillStamp.currentId,
    tillName: TillStamp.currentName,
  );
  History.historyNotifier.value =
      DuePayments.replaceIn(history, paid) ?? [paid, ...history];
  AppData.instance.saveSoon();

  final double amount = DuePayments.amountOf(paid);
  if (PrinterSettingsStore.current.autoPrint) {
    ReceiptPrinter.instance
        .printSale(paid, amountTendered: amount, fallbackPaymentMethod: method)
        .then((result) {
          if (!result.success) {
            messenger.showSnackBar(SnackBar(content: Text(result.message)));
          }
        });
  }
  if (!context.mounted) return paid;
  await showDialog<void>(
    context: context,
    builder: (dialogCtx) => AlertDialog(
      key: const Key('due-paid-receipt'),
      contentPadding: const EdgeInsets.all(8),
      content: SizedBox(
        width: kIsWeb ? 380 : double.maxFinite,
        child: SingleChildScrollView(
          child: PrintReceiptWidget(
            sale: paid,
            buttonLabel: 'Print Receipt',
            amountTendered: amount,
            paymentMethod: method,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogCtx).pop(),
          child: const Text('Done'),
        ),
      ],
    ),
  );
  return paid;
}

/// The Products screen tile: what customers owe in total and how many
/// sales. Updates as sales change (on this till or synced from others).
class DuePaymentTile extends StatelessWidget {
  const DuePaymentTile({super.key, this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return ValueListenableBuilder<List>(
      valueListenable: History.historyNotifier,
      builder: (context, history, _) {
        final ({double total, int count}) s = DuePayments.summary(history);
        final Color accent = s.count > 0 ? p.warning : p.primary;
        return SurfaceCard(
          key: const Key('due-payment-card'),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
          radius: 14,
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Badge(
                key: const Key('due-payment-count'),
                isLabelVisible: s.count > 0,
                label: Text('${s.count}'),
                backgroundColor: p.danger,
                child: IconBadge(
                  Icons.pending_actions_rounded,
                  size: 36,
                  color: accent,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Due Payment',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  _money(s.total),
                  key: const Key('due-payment-total'),
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: s.count > 0 ? accent : p.textMuted,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Every sale still owed, with Complete payment on each.
class DuePaymentsScreen extends StatelessWidget {
  const DuePaymentsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Scaffold(
      appBar: AppBar(title: const Text('Due payments')),
      body: ValueListenableBuilder<List>(
        valueListenable: History.historyNotifier,
        builder: (context, history, _) {
          final List<Map<String, dynamic>> due = DuePayments.outstanding(
            history,
          );
          final ({double total, int count}) s = DuePayments.summary(history);
          if (due.isEmpty) {
            return Center(
              key: const Key('due-empty'),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'No due payments. Sales taken with "Due Payment" at '
                  'checkout appear here until they are paid.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.textMuted),
                ),
              ),
            );
          }
          return ListView(
            key: const Key('due-list'),
            padding: const EdgeInsets.all(12),
            children: [
              SurfaceCard(
                key: const Key('due-summary'),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${s.count} unpaid ${s.count == 1 ? 'sale' : 'sales'}',
                        style: TextStyle(color: p.textMuted),
                      ),
                    ),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          _money(s.total),
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: p.warning,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              for (final Map<String, dynamic> sale in due) ...[
                _DueSaleCard(
                  sale: sale,
                  onComplete: () => completeDuePayment(context, sale),
                ),
                const SizedBox(height: 10),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _DueSaleCard extends StatelessWidget {
  const _DueSaleCard({required this.sale, required this.onComplete});
  final Map<String, dynamic> sale;
  final VoidCallback onComplete;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String id = sale['id']?.toString() ?? '${sale['receiptNumber']}';
    final String phone = DuePayments.customerPhone(sale);
    final dynamic at = sale['completedAt'];
    final DateTime? soldAt = at is DateTime
        ? at
        : DateTime.tryParse(at?.toString() ?? '');
    final String items = DuePayments.itemsSummary(sale);
    final TextStyle muted = TextStyle(fontSize: 12, color: p.textMuted);
    return SurfaceCard(
      key: Key('due-sale-$id'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  DuePayments.customerName(sale),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _money(DuePayments.amountOf(sale)),
                key: Key('due-amount-$id'),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: p.warning,
                ),
              ),
            ],
          ),
          if (phone.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(phone, key: Key('due-phone-$id'), style: muted),
          ],
          const SizedBox(height: 4),
          Text(
            [
              'Receipt ${sale['receiptNumber'] ?? ''}',
              if (soldAt != null) ReceiptData.formatDate(soldAt),
            ].join(' · '),
            style: muted,
          ),
          if (items.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              items,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: p.textPrimary),
            ),
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              key: Key('due-complete-$id'),
              onPressed: onComplete,
              icon: const Icon(Icons.check_circle_outline, size: 18),
              label: const Text('Complete payment'),
            ),
          ),
        ],
      ),
    );
  }
}
