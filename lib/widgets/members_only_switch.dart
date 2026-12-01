import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// "Members-only discount": when on, the product's discount applies only
/// once a member's card is verified for the sale.
class MembersOnlySwitch extends StatelessWidget {
  const MembersOnlySwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      key: const Key('members-only-toggle'),
      contentPadding: EdgeInsets.zero,
      dense: true,
      value: value,
      onChanged: onChanged,
      secondary: const Icon(Icons.card_membership_rounded),
      title: const Text('Members-only discount'),
      subtitle: Text(
        value
            ? 'Only customers with a verified membership card get it.'
            : 'Every customer gets this discount.',
        style: TextStyle(fontSize: 12, color: context.pal.textMuted),
      ),
    );
  }
}
