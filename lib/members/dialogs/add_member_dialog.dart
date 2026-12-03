part of '../members_screen.dart';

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
