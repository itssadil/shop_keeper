part of '../home_screen.dart';

/// Membership on the till: Bronze / Gold cards for sale and the linked member.
extension _HomeMemberCards on _HomeScreenState {
  /// Bronze / Gold cards for sale (when the owner turned them on).
  Widget _cardChips() {
    final String currency = Currencies.selectedSymbol;
    final MembershipPolicy rule = Membership.policy.value;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final MemberTier t in rule.purchasableTiers)
            ActionChip(
              key: Key('buy-${t.name}-card'),
              // Tinted in the tier's colour instead of a plain grey pill.
              backgroundColor: tierTintOf(t).withValues(alpha: 0.14),
              side: BorderSide(color: tierTintOf(t).withValues(alpha: 0.55)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              avatar: Icon(
                Icons.card_membership_rounded,
                size: 18,
                color: tierTintOf(t),
              ),
              label: Text(
                '${t.label} card $currency${rule.priceOf(t).toStringAsFixed(2)}',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: context.pal.textPrimary,
                ),
              ),
              onPressed: () => _addCard(t),
            ),
        ],
      ),
    );
  }

  /// Tells the cashier why a card choice was refused.
  void _cardRefused(String message) {
    final ScaffoldMessengerState m = ScaffoldMessenger.of(context);
    m.hideCurrentSnackBar();
    m.showSnackBar(
      SnackBar(
        key: const Key('card-tier-error'),
        backgroundColor: Colors.orange.shade800,
        content: Text(message),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  /// One card per sale. A higher card replaces the one chosen before; a
  /// lower (or the same) one never does. With a member on the sale, only a
  /// card above their current tier can be bought.
  void _addCard(MemberTier tier) {
    final String? problem = Membership.cardPurchaseProblem(Cart.member, tier);
    if (problem != null) {
      _cardRefused(problem);
      return;
    }
    final MemberTier? chosen = Membership.cardTierIn(Cart.cart);
    if (chosen != null && tier.index <= chosen.index) {
      _cardRefused(
        tier == chosen
            ? 'The ${chosen.label} card is already in the cart.'
            : 'A ${chosen.label} card is already in the cart: it stays. A '
                  "lower card can't replace it.",
      );
      return;
    }
    Cart.cart.removeWhere(Membership.isCardLine);
    Cart.cart.add(Membership.cardLine(tier));
    _update(_recomputeCartTotals);
    AppData.instance.saveCartSoon();
  }

  Widget _memberBanner() {
    final p = context.pal;
    final Map<String, dynamic> m = Cart.member!;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        key: const Key('member-banner'),
        color: p.success.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        child: ListTile(
          dense: true,
          leading: Icon(Icons.card_membership_rounded, color: p.success),
          title: Text('Member: ${m['name']} · ${Membership.tierOf(m).label}'),
          subtitle: Text('${m['barcode']} · member discounts unlocked'),
          trailing: IconButton(
            tooltip: 'Remove member',
            icon: const Icon(Icons.close_rounded),
            onPressed: _removeMember,
          ),
        ),
      ),
    );
  }

  /// A membership card (`m-…`): check it, confirm the customer's code, then
  /// unlock members-only discounts for this sale.
  Future<void> _applyMember(String code) async {
    final bool ok = await applyMemberCard(context, code);
    if (ok && mounted) _update(_recomputeCartTotals);
  }

  void _removeMember() {
    Membership.detachFromCart();
    _update(_recomputeCartTotals);
  }
}

/// Each card tier's colour on the till: warm bronze, soft gold, cool blue.
Color tierTintOf(MemberTier tier) => switch (tier) {
  MemberTier.bronze => const Color(0xFF8C5A2B),
  MemberTier.gold => const Color(0xFFB8860B),
  MemberTier.blue => const Color(0xFF2563EB),
};
