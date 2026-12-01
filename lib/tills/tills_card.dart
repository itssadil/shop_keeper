import 'package:flutter/material.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/tills/till_dialogs.dart';
import 'package:shopkeeper/tills/till_service.dart';

/// Profile → Tills: the store's tills (shared by every device), which one
/// this device uses, and adding, renaming, PINs and removing.
class TillsCard extends StatefulWidget {
  const TillsCard({super.key});

  @override
  State<TillsCard> createState() => _TillsCardState();
}

class _TillsCardState extends State<TillsCard> {
  TillService get _service => TillService.instance;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    try {
      await action();
      _snack(done);
    } on TillException catch (e) {
      _snack(e.message);
    }
  }

  Future<void> _add() async {
    final TillForm? form = await showTillFormDialog(
      context,
      initialName: 'Till ${_service.tills.length + 1}',
    );
    if (form == null) return;
    await _run(
      () => _service.add(form.name, pin: form.pin),
      '"${form.name}" added. Choose it on the device that will use it.',
    );
  }

  Future<void> _use(Till till) async {
    if (await activateTill(context, till)) {
      _snack('This device is now "${till.name}".');
    }
  }

  Future<void> _rename(Till till) async {
    final TextEditingController ctrl = TextEditingController(text: till.name);
    final String? name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename till'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 30,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Till name'),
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
    if (name == null) return;
    await _run(() => _service.rename(till, name), 'Till renamed.');
  }

  Future<void> _changePin(Till till) async {
    final TillForm? form = await showTillFormDialog(
      context,
      title: 'PIN for ${till.name}',
      initialName: till.name,
      askName: false,
      initialNoPin: !till.requiresPin,
    );
    if (form == null) return;
    await _run(
      () => _service.changePin(till, form.pin),
      form.pin == null ? 'PIN removed.' : 'PIN changed.',
    );
  }

  Future<void> _remove(Till till) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove "${till.name}"?'),
        content: const Text(
          'Devices using this till will be asked to choose another one. '
          'Past sales keep the till name.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() => _service.remove(till), 'Till removed.');
  }

  Future<void> _menu(Till till, String action) => switch (action) {
    'use' => _use(till),
    'rename' => _rename(till),
    'pin' => _changePin(till),
    'remove' => _remove(till),
    _ => Future.value(),
  };

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return ValueListenableBuilder<StoreProfile>(
      valueListenable: StoreProfileState.notifier,
      builder: (context, profile, _) => ValueListenableBuilder<int>(
        valueListenable: _service.activeTillChanged,
        builder: (context, _, _) {
          final Till? active = _service.activeTill;
          final bool onlyOne = profile.tills.length <= 1;
          return SurfaceCard(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.point_of_sale_rounded, color: p.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Tills',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _add,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add till'),
                    ),
                  ],
                ),
                Text(
                  active == null
                      ? 'This device has no till yet: tap a till to use it.'
                      : 'This device is "${active.name}". Each device of the '
                            'shop picks its own till.',
                  style: TextStyle(
                    fontSize: 12,
                    color: active == null ? p.warning : p.textMuted,
                  ),
                ),
                const SizedBox(height: 4),
                for (final Till t in profile.tills)
                  ListTile(
                    contentPadding: const EdgeInsets.only(left: 0, right: 0),
                    dense: true,
                    leading: Icon(
                      active?.id == t.id
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_unchecked_rounded,
                      color: active?.id == t.id ? p.primary : p.textMuted,
                    ),
                    title: Text(t.name),
                    subtitle: Text(
                      [
                        if (active?.id == t.id) 'This device',
                        t.requiresPin ? 'PIN required' : 'No PIN',
                      ].join(' · '),
                    ),
                    onTap: active?.id == t.id ? null : () => _use(t),
                    trailing: PopupMenuButton<String>(
                      tooltip: 'Till options',
                      onSelected: (a) => _menu(t, a),
                      itemBuilder: (_) => [
                        if (active?.id != t.id)
                          const PopupMenuItem(
                            value: 'use',
                            child: Text('Use on this device'),
                          ),
                        const PopupMenuItem(
                          value: 'rename',
                          child: Text('Rename'),
                        ),
                        PopupMenuItem(
                          value: 'pin',
                          child: Text(
                            t.requiresPin ? 'Change or remove PIN' : 'Set a PIN',
                          ),
                        ),
                        PopupMenuItem(
                          value: 'remove',
                          enabled: !onlyOne,
                          child: Text(
                            onlyOne ? 'Remove (a store needs one till)' : 'Remove',
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
