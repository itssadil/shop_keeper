import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/members/barcode_numbers.dart';
import 'package:shopkeeper/members/member_codes.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/members/member_card_view.dart';

/// "See members": search by name, m- card number, phone or email;
/// freeze/unfreeze, delete.
class MembersScreen extends StatefulWidget {
  const MembersScreen({super.key});

  @override
  State<MembersScreen> createState() => _MembersScreenState();
}

class _MembersScreenState extends State<MembersScreen> {
  final TextEditingController _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    AppData.instance.remoteChanges.addListener(_refresh);
    Membership.policy.addListener(_refresh);
    // Bronze / Gold cards past their expiry go back to Blue.
    if (Membership.expireDue() > 0) AppData.instance.saveSoon();
  }

  @override
  void dispose() {
    AppData.instance.remoteChanges.removeListener(_refresh);
    Membership.policy.removeListener(_refresh);
    _search.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _toggleFreeze(Map<String, dynamic> m, MemberStatus status) {
    setState(() => Membership.setFrozen(m, !status.isFrozen));
    AppData.instance.saveSoon();
  }

  Future<void> _delete(Map<String, dynamic> m) async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete member?'),
        content: Text(
          '${m['name']} (${m['barcode']}) is removed and the card stops '
          'working. Past sales keep the member\'s name.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('confirm-delete-member'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('Delete', style: TextStyle(color: context.pal.danger)),
          ),
        ],
      ),
    );
    if (yes != true) return;
    setState(() => Membership.delete(m));
    AppData.instance.saveSoon();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final List<Map<String, dynamic>> found = Membership.search(_search.text);
    final MembershipPolicy rule = Membership.policy.value;
    final String currency = Currencies.selectedSymbol;
    return Scaffold(
      appBar: AppBar(title: Text('Members (${Members.members.length})')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: TextField(
                key: const Key('member-search'),
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded),
                  hintText: 'Search by name, card number, phone or email',
                ),
              ),
            ),
            if (rule.autoFreezeOn)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  'Cards spending under $currency${rule.minSpend.toStringAsFixed(0)} '
                  'in ${rule.months} months are frozen automatically.',
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
              ),
            Expanded(
              child: found.isEmpty
                  ? Center(
                      child: Text(
                        Members.members.isEmpty
                            ? 'No members yet.'
                            : 'No member matches "${_search.text.trim()}".',
                        style: TextStyle(color: p.textMuted),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: found.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, i) => _tile(found[i], currency),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(Map<String, dynamic> m, String currency) {
    final p = context.pal;
    final MemberStatus status = Membership.statusOf(m);
    final double spend = Membership.recentSpend(m);
    final String contact = [
      Membership.phoneOf(m),
      Membership.emailOf(m),
    ].where((s) => s.isNotEmpty).join(' · ');
    return Material(
      key: Key('member-${m['barcode']}'),
      color: p.surface,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        child: Row(
          children: [
            Icon(
              status.isFrozen ? Icons.ac_unit_rounded : Icons.card_membership,
              color: status.isFrozen ? p.warning : p.success,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    m['name']?.toString() ?? '',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  Text(
                    '${m['barcode']}  ·  ${Membership.tierOf(m).label}  ·  ${status.label}',
                    key: Key('member-status-${m['barcode']}'),
                    style: TextStyle(
                      fontSize: 12,
                      color: status.isFrozen ? p.warning : p.textMuted,
                    ),
                  ),
                  if (Membership.expiryLabel(m) case final String ends)
                    Text(
                      ends,
                      key: Key('member-expiry-${m['barcode']}'),
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                  if (contact.isNotEmpty)
                    Text(
                      contact,
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                  Text(
                    'Spent $currency${spend.toStringAsFixed(2)} in the last '
                    '${Membership.policy.value.months} months',
                    style: TextStyle(fontSize: 12, color: p.textMuted),
                  ),
                ],
              ),
            ),
            IconButton(
              key: Key('card-${m['barcode']}'),
              tooltip: 'Membership card',
              icon: const Icon(Icons.badge_rounded),
              onPressed: () => showMemberCardSheet(context, m),
            ),
            IconButton(
              key: Key('freeze-${m['barcode']}'),
              tooltip: status.isFrozen ? 'Unfreeze' : 'Freeze',
              icon: Icon(
                status.isFrozen
                    ? Icons.lock_open_rounded
                    : Icons.ac_unit_rounded,
              ),
              onPressed: () => _toggleFreeze(m, status),
            ),
            IconButton(
              key: Key('delete-${m['barcode']}'),
              tooltip: 'Delete',
              icon: Icon(Icons.delete_outline_rounded, color: p.danger),
              onPressed: () => _delete(m),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Membership policy": minimum spend over 3 or 6 months.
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
            SegmentedButton<int>(
              key: const Key('policy-period'),
              segments: [
                for (final int m in MembershipPolicy.periods)
                  ButtonSegment(value: m, label: Text('$m months')),
              ],
              selected: {_months},
              onSelectionChanged: (s) => setState(() => _months = s.first),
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

/// "Add New Member": name with a phone number, an email address or
/// both, then a confirmation code (by text or email; the member chooses
/// when both are given). Returns the new member, or null when cancelled.
Future<Map<String, dynamic>?> registerMember(BuildContext context) async {
  final Map<String, dynamic>? draft = await showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => const _AddMemberDialog(),
  );
  if (draft == null || !context.mounted) return null;
  final CodeDelivery? via = await chooseCodeDelivery(
    context,
    draft,
    title: 'Where should the code go?',
  );
  if (via == null || !context.mounted) return null;
  final bool ok = await verifyMemberCode(
    context,
    draft,
    via,
    title: 'Confirm New Member',
    intro:
        'Send a 6-digit code to the new member, then enter it to '
        'activate their card.',
  );
  if (!ok || !context.mounted) return null;
  // The card number could have been taken (another till) meanwhile.
  if (Membership.find(draft['barcode'].toString()) != null) {
    draft['barcode'] = BarcodeNumbers.newMemberCode();
  }
  Membership.add(draft, via.channel);
  AppData.instance.saveSoon();
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(
      content: Text('${draft['name']} is a member: card ${draft['barcode']}.'),
    ),
  );
  return draft;
}

class _AddMemberDialog extends StatefulWidget {
  const _AddMemberDialog();

  @override
  State<_AddMemberDialog> createState() => _AddMemberDialogState();
}

/// "Add New Member": the name, then a phone number and/or an email (at
/// least one). Errors show under the field they belong to. Continue &
/// Verify hands the draft on to the verification step.
class _AddMemberDialogState extends State<_AddMemberDialog> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _email = TextEditingController();
  late final Map<String, dynamic> _draft = Membership.newMember(name: '');

  /// Problems by field: name, contact, phone, email.
  Map<String, String> _errors = const {};

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  /// Typing in a field clears its error (and the phone-or-email one).
  void _edited(String field) {
    if (!_errors.containsKey(field) && !_errors.containsKey('contact')) {
      return;
    }
    setState(() {
      _errors = Map.of(_errors)..remove(field);
      if (field != 'name') _errors.remove('contact');
    });
  }

  void _submit() {
    final Map<String, String> errors = Membership.validateFields(
      name: _name.text,
      phone: _phone.text,
      email: _email.text,
    );
    if (errors.isNotEmpty) {
      setState(() => _errors = errors);
      return;
    }
    Navigator.of(context).pop({
      ..._draft,
      'name': _name.text.trim(),
      'phone': _phone.text.trim(),
      'email': _email.text.trim(),
    });
  }

  InputDecoration _field({
    required String label,
    required String hint,
    required IconData icon,
    String? error,
  }) => InputDecoration(
    labelText: label,
    hintText: hint,
    prefixIcon: Icon(icon, size: 20),
    errorText: error,
    errorMaxLines: 2,
    border: const OutlineInputBorder(),
  );

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String? contactError = _errors['contact'];
    return AlertDialog(
      key: const Key('add-member-dialog'),
      titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
      actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
      title: const Text('Add New Member'),
      // Title, subtitle and fields share the 420 px column and scroll
      // together under a phone keyboard; the buttons stay in view.
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Starts on the free Blue tier. Enter a phone number or '
                  'email to send a verification code.',
                  key: const Key('add-member-subtitle'),
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    color: p.textMuted,
                  ),
                ),
                const SizedBox(height: 14),
                // The card number the member will get.
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: p.surfaceAlt,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: p.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.credit_card_rounded,
                          size: 16,
                          color: p.textMuted,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'Card ${_draft['barcode']}',
                            key: const Key('new-member-card'),
                            style: TextStyle(
                              fontSize: 13,
                              color: p.textPrimary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  key: const Key('member-name'),
                  controller: _name,
                  autofocus: true,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  onChanged: (_) => _edited('name'),
                  decoration: _field(
                    label: 'Full name',
                    hint: 'e.g. Ann Lee',
                    icon: Icons.person_outline_rounded,
                    error: _errors['name'],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Contact',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  contactError ?? 'Phone or email required',
                  key: const Key('member-contact-helper'),
                  style: TextStyle(
                    fontSize: 12,
                    color: contactError == null ? p.textMuted : p.danger,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('member-phone'),
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  textInputAction: TextInputAction.next,
                  onChanged: (_) => _edited('phone'),
                  decoration: _field(
                    label: 'Phone (Optional)',
                    hint: '+44 7700 900123',
                    icon: Icons.phone_outlined,
                    error: _errors['phone'],
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('member-email'),
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => _edited('email'),
                  onSubmitted: (_) => _submit(),
                  decoration: _field(
                    label: 'Email (Optional)',
                    hint: 'name@example.com',
                    icon: Icons.mail_outline_rounded,
                    error: _errors['email'],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('member-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('member-submit'),
          onPressed: _submit,
          child: const Text('Continue & Verify'),
        ),
      ],
    );
  }
}

/// At the till: a scanned or typed `m-…` card. Checks the card, sends a
/// code to the member's phone or email (the customer chooses when both are
/// on the card), and attaches the member to the sale once the code is
/// confirmed. Returns true when the member was attached.
Future<bool> applyMemberCard(BuildContext context, String code) async {
  void say(String text, {bool warning = true}) {
    final ScaffoldMessengerState? m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(
      SnackBar(
        key: Key(warning ? 'member-warning' : 'member-ok'),
        backgroundColor: warning ? Colors.orange.shade800 : null,
        content: Text(text),
      ),
    );
  }

  if (!Membership.isOn) {
    say('Membership is turned off for this store.');
    return false;
  }
  final Map<String, dynamic>? member = Membership.find(code);
  if (member == null) {
    say('No membership card ${code.trim()}.');
    return false;
  }
  if (Membership.expireIfDue(member)) AppData.instance.saveSoon();
  final MemberStatus status = Membership.statusOf(member);
  if (status.isFrozen) {
    say(
      status == MemberStatus.autoFrozen
          ? '${member['name']}\'s card is frozen: spend was below the '
                'membership minimum. The owner can unfreeze it in Profile.'
          : '${member['name']}\'s card is frozen.',
    );
    return false;
  }
  if (Membership.channelsOf(member).isEmpty) {
    say('${member['name']}\'s card has no phone or email to confirm it.');
    return false;
  }
  final CodeDelivery? via = await chooseCodeDelivery(
    context,
    member,
    title: 'Confirm ${member['name']}\'s card',
  );
  if (via == null || !context.mounted) return false;
  final bool ok = await verifyMemberCode(
    context,
    member,
    via,
    title: 'Verify Member',
    intro:
        'Send a 6-digit code to the member, then enter it to unlock '
        'member discounts.',
    confirmLabel: 'Confirm & Apply',
  );
  if (!ok || !context.mounted) return false;
  Membership.attachToCart(member);
  say('${member['name']} verified: member discounts unlocked.', warning: false);
  return true;
}

/// Selling a Bronze / Gold card with no member on the sale: link an
/// existing member (their card and a confirmation code) or register a new
/// one. True once a member is on the sale.
Future<bool> linkMemberForCard(BuildContext context, MemberTier tier) async {
  final String? choice = await showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      key: const Key('link-member-dialog'),
      title: Text('Who is the ${tier.label} card for?'),
      children: [
        SimpleDialogOption(
          key: const Key('link-existing-member'),
          onPressed: () => Navigator.of(context).pop('existing'),
          child: const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.badge_rounded),
            title: Text('Existing member'),
            subtitle: Text('Scan or type their m- card number'),
          ),
        ),
        SimpleDialogOption(
          key: const Key('link-new-member'),
          onPressed: () => Navigator.of(context).pop('new'),
          child: const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.person_add_alt_1_rounded),
            title: Text('New member'),
            subtitle: Text('Register them now'),
          ),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return false;
  if (choice == 'new') {
    final Map<String, dynamic>? m = await registerMember(context);
    if (m == null) return false;
    Membership.attachToCart(m);
    return true;
  }
  final String? code = await showDialog<String>(
    context: context,
    builder: (_) => const _CardNumberDialog(),
  );
  if (code == null || code.trim().isEmpty || !context.mounted) return false;
  return applyMemberCard(context, code);
}

class _CardNumberDialog extends StatefulWidget {
  const _CardNumberDialog();

  @override
  State<_CardNumberDialog> createState() => _CardNumberDialogState();
}

class _CardNumberDialogState extends State<_CardNumberDialog> {
  final TextEditingController _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Member\'s card'),
      content: TextField(
        key: const Key('link-card-number'),
        controller: _code,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Card number',
          hintText: 'm-…',
        ),
        onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: const Key('link-card-confirm'),
          onPressed: () => Navigator.of(context).pop(_code.text.trim()),
          child: const Text('Next'),
        ),
      ],
    );
  }
}
