import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/barcode_label.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/widgets/print_barcode_sheet.dart';

/// The card details for [member], with this store's name.
MemberCardInfo memberCardInfo(Map member, {String? storeName}) {
  final String store = (storeName ?? StoreProfileState.current.name).trim();
  final List<MemberChannel> ways = Membership.channelsOf(member);
  return MemberCardInfo(
    storeName: store.isEmpty ? 'Shopkeeper' : store,
    memberName: member['name']?.toString() ?? '',
    cardNumber: member['barcode']?.toString() ?? '',
    contact: ways.isEmpty
        ? ''
        : Membership.mask(Membership.addressOf(member, ways.first), ways.first),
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
class MemberCardView extends StatelessWidget {
  const MemberCardView({super.key, required this.card});

  final MemberCardInfo card;

  static const Color _blue = Color(0xFF18389A);
  static const Color _deep = Color(0xFF0E2266);
  static const Color _gold = Color(0xFFF2C14E);

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 85.6 / 54,
      child: Container(
        key: const Key('member-card'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: const LinearGradient(
            colors: [_blue, _deep],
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
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: _gold,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'MEMBER',
                    style: TextStyle(
                      color: _deep,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const Text(
              MemberCardInfo.badge,
              style: TextStyle(color: _gold, fontSize: 10, letterSpacing: 1.2),
            ),
            const Spacer(),
            Text(
              card.memberName,
              key: const Key('member-card-name'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (card.contact.isNotEmpty)
              Text(
                card.contact,
                style: const TextStyle(color: Color(0xFFC9D2F0), fontSize: 11),
              ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                children: [
                  SizedBox(
                    height: 34,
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
                  const SizedBox(height: 2),
                  Text(
                    card.formattedNumber,
                    key: const Key('member-card-number'),
                    style: const TextStyle(
                      color: Colors.black,
                      fontSize: 12,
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
