import 'package:flutter/material.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// "Members-only discount": when on, the product's discount (or free item)
/// applies only once a member's card is verified for the sale, and only
/// for cards of [minTier] or higher (picked right under the switch).
class MembersOnlySwitch extends StatelessWidget {
  const MembersOnlySwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.minTier = MemberTier.blue,
    this.onMinTierChanged,
    this.showTier = true,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  /// The lowest card tier that gets the discount (Blue = every member).
  final MemberTier minTier;

  /// Shows the tier dropdown while the switch is on.
  final ValueChanged<MemberTier>? onMinTierChanged;

  /// Only a Free Product offer has a minimum card; percentage and amount
  /// discounts are for every member.
  final bool showTier;

  @override
  Widget build(BuildContext context) {
    final ValueChanged<MemberTier>? pick = onMinTierChanged;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SwitchListTile(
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
        ),
        if (value && showTier && pick != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: DropdownButtonFormField<MemberTier>(
              key: const Key('member-min-tier'),
              initialValue: minTier,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Eligible membership tier',
                helperText: 'The lowest card that gets this discount.',
                isDense: true,
              ),
              items: [
                for (final MemberTier t in MemberTier.values)
                  DropdownMenuItem(
                    value: t,
                    child: Text(
                      t.eligibleLabel,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (t) {
                if (t != null) pick(t);
              },
            ),
          ),
      ],
    );
  }
}
