import 'package:flutter/material.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// Profile → Store settings → Payment methods: the store's methods as a
/// horizontal row of chips, with "Add new method" at the end. Tapping a
/// chip turns it on/off, renames or deletes it. The methods live in the
/// store database, so changes show on every device of the shop.
class PaymentMethodsBar extends StatelessWidget {
  const PaymentMethodsBar({super.key});

  static IconData iconFor(String method) {
    final String m = method.toLowerCase();
    if (m == 'cash') return Icons.payments_outlined;
    if (m.contains('contactless')) return Icons.contactless_outlined;
    if (m.contains('card')) return Icons.credit_card;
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
      builder: (_) => const AddPaymentMethodDialog(),
    );
    if (name == null || !context.mounted) return;
    _run(context, () => PaymentMethods.add(name));
  }

  /// Options for one method: on/off at checkout, rename, delete.
  Future<void> _options(BuildContext context, PaymentMethod m) async {
    final String? action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(iconFor(m.name)),
              title: Text(
                m.name,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(m.enabled ? 'On at checkout' : 'Off at checkout'),
            ),
            const Divider(height: 1),
            ListTile(
              leading: Icon(
                m.enabled
                    ? Icons.toggle_off_outlined
                    : Icons.toggle_on_outlined,
              ),
              title: Text(m.enabled ? 'Turn off at checkout' : 'Turn on'),
              onTap: () => Navigator.pop(ctx, 'toggle'),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Rename'),
              onTap: () => Navigator.pop(ctx, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              title: const Text('Delete'),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !context.mounted) return;
    switch (action) {
      case 'toggle':
        _run(context, () => PaymentMethods.setEnabled(m.id, !m.enabled));
      case 'rename':
        await _rename(context, m);
      case 'delete':
        await _delete(context, m);
    }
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
      builder: (context, methods, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Payment methods',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: p.textMuted,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final PaymentMethod m in methods)
                ActionChip(
                  key: ValueKey('method-${m.id}'),
                  tooltip: m.enabled
                      ? '${m.name}: on at checkout'
                      : '${m.name}: off at checkout',
                  avatar: Icon(
                    m.enabled ? iconFor(m.name) : Icons.block_rounded,
                    size: 16,
                    color: m.enabled ? p.primary : p.textMuted,
                  ),
                  label: Text(
                    m.name,
                    style: TextStyle(
                      fontSize: 12,
                      color: m.enabled ? p.textPrimary : p.textMuted,
                      decoration: m.enabled ? null : TextDecoration.lineThrough,
                    ),
                  ),
                  backgroundColor: m.enabled
                      ? p.primary.withValues(alpha: 0.06)
                      : p.surfaceAlt,
                  side: BorderSide.none,
                  shape: const StadiumBorder(),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _options(context, m),
                ),
              ActionChip(
                key: const ValueKey('add-payment-method'),
                avatar: Icon(Icons.add_rounded, size: 16, color: p.primary),
                label: Text(
                  'Add new method',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.primary,
                  ),
                ),
                backgroundColor: p.surface,
                side: BorderSide(color: p.primary.withValues(alpha: 0.4)),
                shape: const StadiumBorder(),
                visualDensity: VisualDensity.compact,
                onPressed: () => _add(context),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Tap a method to turn it off, rename or delete it. Changes reach '
            'every device of the shop.',
            style: TextStyle(fontSize: 11, color: p.textMuted),
          ),
        ],
      ),
    );
  }
}

/// "Add new method": the choices in a column, each with its icon and name,
/// and a field for any other name. Returns the chosen name.
class AddPaymentMethodDialog extends StatefulWidget {
  const AddPaymentMethodDialog({super.key});

  @override
  State<AddPaymentMethodDialog> createState() => _AddPaymentMethodDialogState();
}

class _AddPaymentMethodDialogState extends State<AddPaymentMethodDialog> {
  final TextEditingController _name = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final Map<String, PaymentMethod> existing = {
      for (final PaymentMethod m in PaymentMethods.all) m.name.toLowerCase(): m,
    };
    return AlertDialog(
      title: const Text('Add new method'),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final String preset in PaymentMethods.presets)
                Builder(
                  builder: (_) {
                    final PaymentMethod? have = existing[preset.toLowerCase()];
                    final bool added = have != null && have.enabled;
                    return ListTile(
                      key: ValueKey('preset-$preset'),
                      leading: Icon(
                        PaymentMethodsBar.iconFor(preset),
                        color: added ? p.textMuted : p.primary,
                      ),
                      title: Text(preset),
                      subtitle: added
                          ? const Text('Already added')
                          : (have != null ? const Text('Off: turn on') : null),
                      trailing: added
                          ? Icon(Icons.check_rounded, color: p.success)
                          : Icon(Icons.add_rounded, color: p.primary),
                      enabled: !added,
                      onTap: () => Navigator.pop(context, preset),
                    );
                  },
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: TextField(
                  controller: _name,
                  maxLength: 30,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Other method',
                    hintText: 'e.g. Store credit',
                    prefixIcon: Icon(Icons.edit_outlined),
                  ),
                  onSubmitted: (v) => Navigator.pop(context, v),
                ),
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
