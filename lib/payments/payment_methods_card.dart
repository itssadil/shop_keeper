import 'package:flutter/material.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';

/// Profile → Payment methods: which methods checkout offers. Kept in the
/// store database, so a change shows on every device of the shop.
class PaymentMethodsCard extends StatelessWidget {
  const PaymentMethodsCard({super.key});

  static IconData iconFor(String method) {
    final String m = method.toLowerCase();
    if (m == 'cash') return Icons.payments_outlined;
    if (m.contains('card')) return Icons.credit_card;
    if (m.contains('contactless')) return Icons.contactless_outlined;
    if (m.contains('wallet') || m == 'bkash') return Icons.phone_android;
    if (m.contains('cheque')) return Icons.receipt_long_outlined;
    if (m.contains('voucher') || m.contains('gift')) {
      return Icons.card_giftcard_outlined;
    }
    return Icons.account_balance_outlined;
  }

  static void _run(BuildContext context, VoidCallback action) {
    try {
      action();
    } on PaymentMethodException catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _add(BuildContext context) async {
    final String? name = await showDialog<String>(
      context: context,
      builder: (_) => const _AddMethodDialog(),
    );
    if (name == null || !context.mounted) return;
    _run(context, () => PaymentMethods.add(name));
  }

  Future<void> _rename(BuildContext context, PaymentMethod method) async {
    final TextEditingController ctrl = TextEditingController(text: method.name);
    final String? name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename payment method'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 30,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Name'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || !context.mounted) return;
    _run(context, () => PaymentMethods.rename(method.id, name));
  }

  Future<void> _delete(BuildContext context, PaymentMethod method) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "${method.name}"?'),
        content: const Text(
          'It is removed from checkout on every device. Past sales keep '
          'their payment method.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    _run(context, () => PaymentMethods.remove(method.id));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return ValueListenableBuilder<List<PaymentMethod>>(
      valueListenable: PaymentMethods.notifier,
      builder: (context, methods, _) {
        final int enabledCount = methods.where((m) => m.enabled).length;
        return SurfaceCard(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.point_of_sale_outlined, color: p.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Payment methods',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => _add(context),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add new method'),
                  ),
                ],
              ),
              Text(
                'Turned-on methods are offered at checkout and printed on '
                'receipts. Changes reach every device of the shop.',
                style: TextStyle(fontSize: 12, color: p.textMuted),
              ),
              const SizedBox(height: 4),
              for (final PaymentMethod m in methods)
                SwitchListTile(
                  key: ValueKey('method-${m.id}'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  secondary: Icon(
                    iconFor(m.name),
                    color: m.enabled ? p.primary : p.textMuted,
                  ),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          m.name,
                          style: TextStyle(
                            color: m.enabled ? p.textPrimary : p.textMuted,
                          ),
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: '${m.name} options',
                        icon: const Icon(Icons.more_vert_rounded, size: 20),
                        onSelected: (action) => action == 'rename'
                            ? _rename(context, m)
                            : _delete(context, m),
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'rename',
                            child: Text('Rename'),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            enabled: !(m.enabled && enabledCount == 1),
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  subtitle: Text(m.enabled ? 'On at checkout' : 'Off'),
                  value: m.enabled,
                  onChanged: (on) =>
                      _run(context, () => PaymentMethods.setEnabled(m.id, on)),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Pick a common method or type a new one.
class _AddMethodDialog extends StatefulWidget {
  const _AddMethodDialog();

  @override
  State<_AddMethodDialog> createState() => _AddMethodDialogState();
}

class _AddMethodDialogState extends State<_AddMethodDialog> {
  final TextEditingController _name = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final Set<String> taken = {
      for (final PaymentMethod m in PaymentMethods.all)
        if (m.enabled) m.name.toLowerCase(),
    };
    final List<String> presets = [
      for (final String p in PaymentMethods.presets)
        if (!taken.contains(p.toLowerCase())) p,
    ];
    return AlertDialog(
      title: const Text('Add new method'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (presets.isNotEmpty) ...[
              const Text('Common methods', style: TextStyle(fontSize: 12)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final String preset in presets)
                    ActionChip(
                      avatar: Icon(PaymentMethodsCard.iconFor(preset), size: 16),
                      label: Text(preset),
                      onPressed: () => Navigator.pop(context, preset),
                    ),
                ],
              ),
              const SizedBox(height: 14),
            ],
            TextField(
              controller: _name,
              maxLength: 30,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Or type a name',
                hintText: 'e.g. Store credit',
              ),
              onSubmitted: (v) => Navigator.pop(context, v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, _name.text),
          child: const Text('Add'),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }
}
