part of '../members_screen.dart';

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
