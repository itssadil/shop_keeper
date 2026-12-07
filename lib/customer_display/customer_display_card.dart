import 'package:flutter/material.dart';
import 'package:shopkeeper/customer_display/customer_display_service.dart';
import 'package:shopkeeper/customer_display/pairing_widgets.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/tills/till_service.dart';

/// Profile → Customer display: the welcome message, and one switch that
/// turns this screen into a customer display for one of the store's tills.
///
/// Turning it on asks which till; that till then shows a one-time code to
/// type here. Turning it off needs the till's unpair code the same way.
class CustomerDisplayCard extends StatefulWidget {
  const CustomerDisplayCard({super.key});

  @override
  State<CustomerDisplayCard> createState() => _CustomerDisplayCardState();
}

class _CustomerDisplayCardState extends State<CustomerDisplayCard> {
  CustomerDisplay get _hub => CustomerDisplay.instance;
  bool _busy = false;

  void _snack(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _editWelcome() async {
    final TextEditingController ctrl = TextEditingController(
      text: _hub.settings.welcomeMessage,
    );
    final String? text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Welcome message'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 120,
          decoration: const InputDecoration(
            hintText: 'e.g. 10% off all drinks this week!',
            helperText: 'Shown on customer displays between sales.',
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (text == null) return;
    await _hub.saveSettings(
      _hub.settings.copyWith(welcomeMessage: text.trim()),
    );
    if (mounted) _snack('Welcome message saved.');
  }

  Future<void> _toggle(bool on) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      on ? await _turnOn() : await _turnOff();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Choose a till, enter the code it shows, then become its display.
  Future<void> _turnOn() async {
    final Till? till = await showCustomerDisplayTillPicker(context);
    if (till == null || !mounted) return;
    final bool paired = await showDisplayPairingDialog(context, till.id);
    if (!paired || !mounted) return;
    _hub.markTabAs(CustomerDisplay.tabRoleDisplay);
    Navigator.of(context, rootNavigator: true).pushNamedAndRemoveUntil(
      '${AppRoutes.customerView}?tillId=${Uri.encodeQueryComponent(till.id)}',
      (_) => false,
    );
  }

  /// Back to a normal till: the paired till confirms with its unpair code.
  Future<void> _turnOff() async {
    final String tillId = _hub.settings.pairedTillId;
    final bool tillGone =
        CustomerDisplay.tillById(tillId) == null &&
        TillService.instance.tills.isNotEmpty;
    final bool done = tillGone
        ? await _hub.unpair().then((_) => true)
        : await showUnpairDialog(context, tillId);
    if (!done || !mounted) return;
    _hub.markTabAs(CustomerDisplay.tabRoleTill);
    _snack('This screen is no longer a customer display.');
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    return SurfaceCard(
      child: AnimatedBuilder(
        animation: Listenable.merge([
          _hub.settingsChanged,
          TillService.instance.activeTillChanged,
        ]),
        builder: (context, _) {
          final CustomerDisplaySettings settings = _hub.settings;
          final Till? paired = settings.isPaired
              ? CustomerDisplay.tillById(settings.pairedTillId)
              : null;
          final TextStyle small = TextStyle(fontSize: 12, color: p.textMuted);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.connected_tv_rounded, color: p.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Customer display',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(Icons.campaign_outlined, color: p.primary),
                title: const Text('Welcome message'),
                subtitle: Text(
                  settings.welcomeMessage.isEmpty
                      ? 'None (optional): shown while no one is being served.'
                      : settings.welcomeMessage,
                  style: small,
                ),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: _editWelcome,
              ),
              SwitchListTile(
                key: const ValueKey('customer-display-toggle'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: settings.isPaired,
                onChanged: _busy ? null : _toggle,
                title: const Text('Make this screen Customer display'),
                subtitle: Text(
                  settings.isPaired
                      ? 'Showing "${paired?.name ?? 'a removed till'}" to '
                            'customers. Turning this off needs the till\'s '
                            'unpair code.'
                      : 'Shows a till\'s sale to customers on this screen. '
                            'The till confirms with a one-time code.',
                  style: small,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Asks which of the store's tills this screen should show.
Future<Till?> showCustomerDisplayTillPicker(BuildContext context) {
  final List<Till> tills = TillService.instance.tills;
  return showDialog<Till>(
    context: context,
    builder: (ctx) => SimpleDialog(
      key: const ValueKey('customer-display-till-picker'),
      title: const Text('Customer display for which till?'),
      children: [
        if (tills.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 8, 24, 16),
            child: Text('This store has no tills yet.'),
          ),
        for (final Till t in tills)
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop(t),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.point_of_sale),
              title: Text(t.name),
              subtitle: Text(
                t.id == TillService.instance.activeTill?.id
                    ? 'This device\'s till · ${t.id}'
                    : t.id,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(right: 16),
          child: Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
          ),
        ),
      ],
    ),
  );
}
