part of '../members_screen.dart';

/// "Membership policy": minimum spend over 1 to 12 months, for all cards.
Future<void> showMembershipPolicyDialog(BuildContext context) async {
  final bool? saved = await showDialog<bool>(
    context: context,
    builder: (_) => const _PolicyDialog(),
  );
  if (saved == true) AppData.instance.saveSoon();
}

class _PolicyDialog extends StatefulWidget {
  const _PolicyDialog();

  @override
  State<_PolicyDialog> createState() => _PolicyDialogState();
}

class _PolicyDialogState extends State<_PolicyDialog> {
  late final MembershipPolicy _current = Membership.policy.value;
  late final TextEditingController _min = _money(_current.minSpend);
  late final TextEditingController _bronzePrice = _money(_current.bronzePrice);
  late final TextEditingController _bronzeExtra = _money(_current.bronzeExtra);
  late final TextEditingController _goldPrice = _money(_current.goldPrice);
  late final TextEditingController _goldExtra = _money(_current.goldExtra);
  late final TextEditingController _bronzeDays = TextEditingController(
    text: '${_current.bronzeDays}',
  );
  late final TextEditingController _goldDays = TextEditingController(
    text: '${_current.goldDays}',
  );
  late int _months = _current.months;
  late bool _bronzeOn = _current.bronzeOn;
  late bool _goldOn = _current.goldActive;
  String? _error;

  static TextEditingController _money(double v) => TextEditingController(
    text: v == 0
        ? ''
        : (v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString()),
  );

  @override
  void dispose() {
    for (final TextEditingController c in [
      _min,
      _bronzePrice,
      _bronzeExtra,
      _goldPrice,
      _goldExtra,
      _bronzeDays,
      _goldDays,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  double? _read(TextEditingController c) {
    final String raw = c.text.trim();
    return double.tryParse(raw.isEmpty ? '0' : raw);
  }

  void _save() {
    final double? min = _read(_min);
    final double? bp = _read(_bronzePrice);
    final double? bx = _read(_bronzeExtra);
    final double? gp = _read(_goldPrice);
    final double? gx = _read(_goldExtra);
    if ([min, bp, bx, gp, gx].any((v) => v == null || v < 0)) {
      setState(() => _error = 'Enter numbers of 0 or more.');
      return;
    }
    final int? bd = int.tryParse(_bronzeDays.text.trim());
    final int? gd = int.tryParse(_goldDays.text.trim());
    if ((_bronzeOn && (bd == null || bd < 1)) ||
        (_bronzeOn && _goldOn && (gd == null || gd < 1))) {
      setState(
        () => _error = 'Expiry must be a whole number of days (1 or more).',
      );
      return;
    }
    final String? problem = Membership.setPolicy(
      minSpend: min,
      months: _months,
      bronzeOn: _bronzeOn,
      bronzePrice: bp,
      bronzeExtra: bx,
      goldOn: _bronzeOn && _goldOn,
      goldPrice: gp,
      goldExtra: gx,
      bronzeDays: bd != null && bd > 0 ? bd : null,
      goldDays: gd != null && gd > 0 ? gd : null,
    );
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    Navigator.of(context).pop(true);
  }

  /// Whole days a Bronze / Gold card lasts before it goes back to Blue.
  Widget _days(String key, TextEditingController c) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: TextField(
      key: Key(key),
      controller: c,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      onChanged: (_) {
        if (_error != null) setState(() => _error = null);
      },
      decoration: const InputDecoration(
        labelText: 'Expiry (days)',
        helperText: 'Then the card goes back to Blue.',
        isDense: true,
      ),
    ),
  );

  Widget _number(
    String key,
    TextEditingController c,
    String label, {
    bool enabled = true,
  }) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: TextField(
      key: Key(key),
      controller: c,
      enabled: enabled,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
      onChanged: (_) {
        if (_error != null) setState(() => _error = null);
      },
      decoration: InputDecoration(labelText: label, isDense: true),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String cur = Currencies.selectedSymbol;
    TextStyle muted = TextStyle(color: p.textMuted, fontSize: 12);
    return AlertDialog(
      key: const Key('membership-policy-dialog'),
      title: const Text('Membership policy'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Activity',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
            Text(
              'A card whose spend over the period is below the minimum is '
              'frozen automatically. 0 turns this off.',
              style: muted,
            ),
            _number('policy-min-spend', _min, 'Minimum spend ($cur)'),
            const SizedBox(height: 10),
            DropdownButtonFormField<int>(
              key: const Key('policy-period'),
              initialValue: _months,
              decoration: const InputDecoration(labelText: 'Period'),
              items: [
                for (final int m in MembershipPolicy.periods)
                  DropdownMenuItem(
                    key: Key('policy-period-$m'),
                    value: m,
                    child: Text(MembershipPolicy.periodLabel(m)),
                  ),
              ],
              onChanged: (m) {
                if (m != null) setState(() => _months = m);
              },
            ),
            const Divider(height: 28),
            Text(
              'Tiers',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
            Text(
              'Blue is free for every member and gets each product\'s '
              'members-only discount. Bronze and Gold are bought at the '
              'till and add extra percent on top.',
              style: muted,
            ),
            SwitchListTile(
              key: const Key('bronze-toggle'),
              contentPadding: EdgeInsets.zero,
              value: _bronzeOn,
              onChanged: (v) => setState(() {
                _bronzeOn = v;
                if (!v) _goldOn = false; // Gold needs Bronze
                _error = null;
              }),
              title: const Text('Bronze card'),
            ),
            if (_bronzeOn) ...[
              _number('bronze-price', _bronzePrice, 'Card price ($cur)'),
              _number('bronze-extra', _bronzeExtra, 'Extra % over Blue'),
              _days('bronze-days', _bronzeDays),
            ],
            SwitchListTile(
              key: const Key('gold-toggle'),
              contentPadding: EdgeInsets.zero,
              value: _bronzeOn && _goldOn,
              onChanged: _bronzeOn
                  ? (v) => setState(() {
                      _goldOn = v;
                      _error = null;
                    })
                  : null,
              title: const Text('Gold card'),
              subtitle: _bronzeOn
                  ? null
                  : Text(
                      'Turn Bronze on first: Gold builds on Bronze.',
                      key: const Key('gold-needs-bronze'),
                      style: muted,
                    ),
            ),
            if (_bronzeOn && _goldOn) ...[
              _number('gold-price', _goldPrice, 'Card price ($cur)'),
              _number('gold-extra', _goldExtra, 'Extra % over Bronze'),
              _days('gold-days', _goldDays),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                key: const Key('policy-error'),
                style: TextStyle(color: p.danger, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: const Key('policy-save'),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
