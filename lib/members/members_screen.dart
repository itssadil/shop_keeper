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

part 'dialogs/add_member_dialog.dart';
part 'dialogs/member_card_at_till.dart';
part 'dialogs/membership_policy_dialog.dart';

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
                  'in ${MembershipPolicy.periodLabel(rule.months)} are frozen '
                  'automatically.',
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
                    '${MembershipPolicy.periodLabel(Membership.policy.value.months)}',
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
              key: Key('member-barcode-${m['barcode']}'),
              tooltip: 'Print barcode',
              icon: const Icon(Icons.qr_code_2_rounded),
              onPressed: () => showMemberBarcodeSheet(context, m),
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
