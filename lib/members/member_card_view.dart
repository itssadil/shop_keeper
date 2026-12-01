import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/barcode_label.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/widgets/print_barcode_sheet.dart';

/// The card details for [member], with this store's name.
MemberCardInfo memberCardInfo(Map member, {String? storeName}) {
  final String store = (storeName ?? StoreProfileState.current.name).trim();
  return MemberCardInfo(
    storeName: store.isEmpty ? 'Shopkeeper' : store,
    memberName: member['name']?.toString() ?? '',
    cardNumber: member['barcode']?.toString() ?? '',
    // The masked phone; a member with only an email shows it masked.
    contact: Membership.phoneOf(member).isNotEmpty
        ? MemberCardInfo.maskPhone(Membership.phoneOf(member))
        : MemberCardInfo.maskEmail(Membership.emailOf(member)),
    tier: Membership.tierOf(member),
  );
}

/// Opens the member's card: the branded preview and printing.
Future<void> showMemberCardSheet(BuildContext context, Map member) {
  final MemberCardInfo card = memberCardInfo(member);
  return showPrintBarcodeSheet(
    context,
    name: card.memberName,
    barcode: card.cardNumber,
    card: card,
  );
}

/// A loyalty card on screen (credit-card proportions): the shop's name and
/// a membership badge on top, the member, then the barcode and its number.
/// A membership card on screen (credit-card proportions), coloured by tier:
///
///     [STORE NAME]                 GOLD CARD
///     -------------------------------------
///                 Shopkeeper
///     -------------------------------------
///     [member name]
///     +880**********67
///     -------------------------------------
///       |||| || |||| (barcode) || ||||
///             m-84920878320947
class MemberCardView extends StatelessWidget {
  const MemberCardView({super.key, required this.card});

  final MemberCardInfo card;

  @override
  Widget build(BuildContext context) {
    final CardColours k = card.colours;
    final Color text = Color(k.text);
    final Color muted = Color(k.muted);
    Widget rule() => Container(
      height: 1,
      margin: const EdgeInsets.symmetric(vertical: 5),
      color: muted.withValues(alpha: 0.7),
    );
    return AspectRatio(
      aspectRatio: 85.6 / 54,
      child: Container(
        key: Key('member-card-${card.tier.name}'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            colors: [Color(k.top), Color(k.bottom)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          key: const Key('member-card'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    card.storeName.toUpperCase(),
                    key: const Key('member-card-store'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: text,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                Text(
                  card.tierTitle,
                  key: const Key('member-card-tier'),
                  style: TextStyle(
                    color: text,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                  ),
                ),
              ],
            ),
            rule(),
            Center(
              child: Text(
                MemberCardInfo.brand,
                key: const Key('member-card-brand'),
                style: TextStyle(
                  color: text,
                  fontSize: 13,
                  fontStyle: FontStyle.italic,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            rule(),
            Text(
              card.memberName,
              key: const Key('member-card-name'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: text,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (card.contact.isNotEmpty)
              Text(
                card.contact,
                key: const Key('member-card-contact'),
                style: TextStyle(color: muted, fontSize: 11),
              ),
            rule(),
            const Spacer(),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 5, 10, 3),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                children: [
                  SizedBox(
                    height: 28,
                    child: BarcodeWidget(
                      barcode: Barcode.code128(),
                      data: card.cardNumber,
                      drawText: false,
                      errorBuilder: (context, error) => Text(
                        'Can\'t draw this barcode: $error',
                        style: const TextStyle(color: Colors.red, fontSize: 10),
                      ),
                    ),
                  ),
                  Text(
                    card.cardNumber,
                    key: const Key('member-card-number'),
                    style: const TextStyle(
                      color: Colors.black,
                      fontSize: 11,
                      letterSpacing: 1,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
