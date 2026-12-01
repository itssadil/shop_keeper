import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/tills/till_service.dart';

/// Result of the add/edit till form.
class TillForm {
  const TillForm(this.name, this.pin);
  final String name;

  /// null = no PIN required.
  final String? pin;
}

/// Asks for a till name and a PIN, with a "No PIN required" option.
/// [askName] false shows only the PIN part (change PIN).
Future<TillForm?> showTillFormDialog(
  BuildContext context, {
  String title = 'Add till',
  String initialName = '',
  bool askName = true,
  bool initialNoPin = false,
}) {
  return showDialog<TillForm>(
    context: context,
    builder: (_) => _TillFormDialog(
      title: title,
      initialName: initialName,
      askName: askName,
      initialNoPin: initialNoPin,
    ),
  );
}

class _TillFormDialog extends StatefulWidget {
  const _TillFormDialog({
    required this.title,
    required this.initialName,
    required this.askName,
    required this.initialNoPin,
  });

  final String title;
  final String initialName;
  final bool askName;
  final bool initialNoPin;

  @override
  State<_TillFormDialog> createState() => _TillFormDialogState();
}

class _TillFormDialogState extends State<_TillFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name = TextEditingController(
    text: widget.initialName,
  );
  final TextEditingController _pin = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  late bool _noPin = widget.initialNoPin;

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.pop(
      context,
      TillForm(_name.text.trim(), _noPin ? null : _pin.text.trim()),
    );
  }

  Widget _pinField(TextEditingController c, String label, {bool confirm = false}) {
    return TextFormField(
      controller: c,
      obscureText: true,
      keyboardType: TextInputType.number,
      maxLength: 8,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(labelText: label, counterText: ''),
      validator: (v) {
        if (_noPin) return null;
        final String value = (v ?? '').trim();
        if (confirm) {
          return value == _pin.text.trim() ? null : 'The PINs don\'t match.';
        }
        return Till.validatePin(value);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.askName)
                TextFormField(
                  controller: _name,
                  autofocus: true,
                  maxLength: 30,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Till name',
                    hintText: 'e.g. Till 2, Front counter',
                  ),
                  validator: (v) =>
                      (v ?? '').trim().isEmpty ? 'Enter a till name.' : null,
                ),
              CheckboxListTile(
                value: _noPin,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('No PIN required'),
                subtitle: const Text(
                  'Any device of the shop can start using this till.',
                  style: TextStyle(fontSize: 12),
                ),
                onChanged: (v) => setState(() => _noPin = v ?? false),
              ),
              if (!_noPin) ...[
                _pinField(_pin, 'PIN (4–8 digits)'),
                const SizedBox(height: 8),
                _pinField(_confirm, 'Confirm PIN', confirm: true),
                const SizedBox(height: 6),
                Text(
                  'Asked for when a device starts using this till.',
                  style: TextStyle(fontSize: 12, color: context.pal.textMuted),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _pin.dispose();
    _confirm.dispose();
    super.dispose();
  }
}

/// Asks for [till]'s PIN (when it has one) and makes it this device's till.
/// Returns true when the till was activated.
Future<bool> activateTill(BuildContext context, Till till) async {
  if (!till.requiresPin) {
    await TillService.instance.activate(till);
    return true;
  }
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (_) => _PinDialog(till: till),
  );
  return ok == true;
}

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.till});
  final Till till;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final TextEditingController _pin = TextEditingController();
  final FocusNode _focus = FocusNode();
  String? _error;

  Future<void> _submit() async {
    try {
      await TillService.instance.activate(widget.till, pin: _pin.text);
      if (mounted) Navigator.pop(context, true);
    } on TillException catch (e) {
      setState(() {
        _error = e.message;
        _pin.clear();
      });
      _focus.requestFocus(); // ready to type the PIN again
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('PIN for ${widget.till.name}'),
      content: TextField(
        controller: _pin,
        autofocus: true,
        focusNode: _focus,
        obscureText: true,
        keyboardType: TextInputType.number,
        maxLength: 8,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: 'PIN',
          errorText: _error,
          counterText: '',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(onPressed: _submit, child: const Text('Use this till')),
      ],
    );
  }

  @override
  void dispose() {
    _pin.dispose();
    _focus.dispose();
    super.dispose();
  }
}

/// Lets this device choose which till it works as.
Future<void> showTillPicker(BuildContext context, {bool required = false}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: !required,
    builder: (ctx) => AlertDialog(
      title: const Text('Which till is this device?'),
      content: SizedBox(
        width: 360,
        child: ValueListenableBuilder<StoreProfile>(
          valueListenable: StoreProfileState.notifier,
          builder: (ctx, profile, _) => ListView(
            shrinkWrap: true,
            children: [
              for (final Till t in profile.tills)
                ListTile(
                  leading: const Icon(Icons.point_of_sale_rounded),
                  title: Text(t.name),
                  trailing: t.requiresPin
                      ? const Icon(Icons.lock_outline_rounded, size: 18)
                      : null,
                  selected: TillService.instance.activeTill?.id == t.id,
                  onTap: () async {
                    final NavigatorState nav = Navigator.of(ctx);
                    if (await activateTill(ctx, t)) nav.pop();
                  },
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (!required)
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
      ],
    ),
  );
}
