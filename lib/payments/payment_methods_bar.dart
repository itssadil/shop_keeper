import 'package:flutter/material.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/payments/payment_qr.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// Profile → Store settings → Payment methods: the store's methods as a
/// horizontal row of chips, with "Add new method" at the end. Tapping a
/// chip turns it on/off, renames or deletes it. The methods live in the
/// store database, so changes show on every device of the shop.
class PaymentMethodsBar extends StatelessWidget {
  const PaymentMethodsBar({super.key});

  static void _run(BuildContext context, VoidCallback action) {
    try {
      action();
    } on PaymentMethodException catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _add(BuildContext context) async {
    // Applied only when the picker is saved.
    final List<String>? selected = await showDialog<List<String>>(
      context: context,
      builder: (_) => const AddPaymentMethodDialog(),
    );
    if (selected == null || !context.mounted) return;
    _run(context, () => PaymentMethods.applySelection(selected));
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
              leading: Icon(PaymentMethods.iconFor(m.name)),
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
            if (PaymentMethods.canHaveQr(m.name))
              ListTile(
                key: const ValueKey('method-qr'),
                leading: const Icon(Icons.qr_code_2_rounded),
                title: Text(
                  m.hasQr ? 'Change payment QR code' : 'Add payment QR code',
                ),
                subtitle: const Text('Shown on the customer display'),
                onTap: () => Navigator.pop(ctx, 'qr'),
              ),
            // Only methods the store added itself can be deleted; built-in
            // ones (Cash, Card, …) are turned off instead.
            if (PaymentMethods.isCustom(m))
              ListTile(
                key: const ValueKey('method-delete'),
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: context.pal.danger,
                ),
                title: Text(
                  'Delete',
                  style: TextStyle(color: context.pal.danger),
                ),
                onTap: () => Navigator.pop(ctx, 'delete'),
              )
            else
              ListTile(
                key: const ValueKey('method-built-in'),
                enabled: false,
                leading: const Icon(Icons.lock_outline_rounded),
                title: const Text('Built in: turn it off instead of deleting'),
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
      case 'qr':
        await editPaymentQr(context, m);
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
                    m.enabled
                        ? PaymentMethods.iconFor(m.name)
                        : Icons.block_rounded,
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

/// "Add new method": every choice in a two-column grid (icon above name).
/// Tap to select or unselect several; the store's methods that are on start
/// selected. Nothing changes until **Save**, which returns the selected
/// names (null when cancelled).
class AddPaymentMethodDialog extends StatefulWidget {
  const AddPaymentMethodDialog({super.key});

  @override
  State<AddPaymentMethodDialog> createState() => _AddPaymentMethodDialogState();
}

class _AddPaymentMethodDialogState extends State<AddPaymentMethodDialog> {
  final TextEditingController _other = TextEditingController();

  /// Every choice shown: the presets, then the store's other methods, then
  /// names typed here.
  late final List<String> _choices = [
    ...PaymentMethods.presets,
    for (final PaymentMethod m in PaymentMethods.all)
      if (!_has(PaymentMethods.presets, m.name)) m.name,
  ];

  /// Selected now: starts with the methods that are on.
  late final List<String> _selected = [
    for (final PaymentMethod m in PaymentMethods.all)
      if (m.enabled) m.name,
  ];

  bool _showOther = false;
  String? _otherError;

  static bool _has(List<String> list, String name) =>
      list.any((n) => n.toLowerCase() == name.toLowerCase());

  PaymentMethod? _existing(String name) {
    for (final PaymentMethod m in PaymentMethods.all) {
      if (m.name.toLowerCase() == name.toLowerCase()) return m;
    }
    return null;
  }

  void _toggle(String name) {
    setState(() {
      if (_has(_selected, name)) {
        _selected.removeWhere((n) => n.toLowerCase() == name.toLowerCase());
      } else {
        _selected.add(name);
      }
    });
  }

  void _addOther() {
    final String name = _other.text.trim();
    setState(() {
      if (name.isEmpty) {
        _otherError = 'Enter a name.';
        return;
      }
      if (name.length > 30) {
        _otherError = 'Use at most 30 characters.';
        return;
      }
      _otherError = null;
      if (!_has(_choices, name)) _choices.add(name);
      if (!_has(_selected, name)) _selected.add(name);
      _other.clear();
    });
  }

  void _forget(String name) {
    bool same(String n) => n.toLowerCase() == name.toLowerCase();
    _choices.removeWhere(same);
    _selected.removeWhere(same);
  }

  /// Deletes a custom method. One only typed here goes at once; one the
  /// store already has is deleted (after a confirmation) straight away, on
  /// every device, whatever happens to the rest of this picker.
  Future<void> _deleteCustom(String name) async {
    final PaymentMethod? existing = _existing(name);
    if (existing == null) {
      setState(() => _forget(name));
      return;
    }
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "$name"?'),
        content: const Text(
          'It is removed from checkout on every device now. Past sales keep '
          'their payment method.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            key: const ValueKey('confirm-delete-method'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      PaymentMethods.remove(existing.id);
      setState(() => _forget(name));
    } on PaymentMethodException catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Widget _cell(String name) {
    final p = context.pal;
    final bool selected = _has(_selected, name);
    final PaymentMethod? existing = _existing(name);
    // Turned off in the store and picked again: it will be turned back on.
    final bool turnsBackOn = selected && existing != null && !existing.enabled;
    final bool isNew = selected && existing == null;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        key: ValueKey('choice-$name'),
        color: selected ? p.primary.withValues(alpha: 0.10) : p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? p.primary : p.border,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _toggle(name),
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  // Full cell width, so icon and label are centred whether
                  // or not the cell is selected.
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      PaymentMethods.iconFor(name),
                      size: 26,
                      color: selected ? p.primary : p.textMuted,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      name,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: p.textPrimary,
                      ),
                    ),
                    if (turnsBackOn || isNew)
                      Text(
                        turnsBackOn ? 'Turns back on' : 'New',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 10, color: p.primary),
                      ),
                  ],
                ),
              ),
              // A method the store added itself ("Other method"): delete.
              if (!PaymentMethods.isBuiltIn(name))
                Positioned(
                  top: 0,
                  left: 0,
                  child: IconButton(
                    key: ValueKey('choice-delete-$name'),
                    tooltip: 'Delete $name',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: p.danger,
                    ),
                    onPressed: () => _deleteCustom(name),
                  ),
                ),
              if (selected)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Icon(
                    Icons.check_circle_rounded,
                    size: 18,
                    color: p.primary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return AlertDialog(
      title: const Text('Add new method'),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Summary of everything selected.
              Text(
                'Selected (${_selected.length})',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: p.textMuted,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _selected.isEmpty
                    ? 'None: select at least one'
                    : _selected.join(', '),
                key: const ValueKey('selected-summary'),
                style: TextStyle(
                  fontSize: 13,
                  color: _selected.isEmpty ? p.danger : p.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              // Two columns: [icon/label] [icon/label] per row.
              for (int i = 0; i < _choices.length; i += 2)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _cell(_choices[i])),
                      const SizedBox(width: 10),
                      Expanded(
                        child: i + 1 < _choices.length
                            ? _cell(_choices[i + 1])
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
              if (!_showOther)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(() => _showOther = true),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Other method'),
                  ),
                )
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _other,
                        autofocus: true,
                        maxLength: 30,
                        textCapitalization: TextCapitalization.words,
                        decoration: InputDecoration(
                          labelText: 'Other method',
                          hintText: 'e.g. PayPal',
                          errorText: _otherError,
                        ),
                        onSubmitted: (_) => _addOther(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: OutlinedButton(
                        onPressed: _addOther,
                        child: const Text('Add'),
                      ),
                    ),
                  ],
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
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.pop(context, List<String>.of(_selected)),
          child: const Text('Save'),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _other.dispose();
    super.dispose();
  }
}
