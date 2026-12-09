import 'dart:math' as math;

import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:shopkeeper/branding/brand.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/printing/barcode_label.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/widgets/print_barcode_sheet.dart';

/// The card details for [member], with this store's name and the platform
/// brand ([Brand.name]).
MemberCardInfo memberCardInfo(Map member, {String? storeName}) {
  final String store = (storeName ?? StoreProfileState.current.name).trim();
  return MemberCardInfo(
    storeName: store.isEmpty ? Brand.name : store,
    memberName: member['name']?.toString() ?? '',
    cardNumber: member['barcode']?.toString() ?? '',
    // The masked phone; a member with only an email shows it masked.
    contact: Membership.phoneOf(member).isNotEmpty
        ? MemberCardInfo.maskPhone(Membership.phoneOf(member))
        : MemberCardInfo.maskEmail(Membership.emailOf(member)),
    tier: Membership.tierOf(member),
    brand: Brand.name,
    validThru: validThruOf(member),
  );
}

/// "12/27" for a Bronze / Gold card that runs out in December 2027; ''
/// for Blue (which never runs out).
String validThruOf(Map member, {DateTime? now}) {
  if (Membership.tierOf(member, now: now) == MemberTier.blue) return '';
  final DateTime? ends = Membership.expiresAt(member);
  if (ends == null) return '';
  return '${ends.month.toString().padLeft(2, '0')}/'
      '${(ends.year % 100).toString().padLeft(2, '0')}';
}

/// Opens the member's card: the branded preview and printing.
Future<void> showMemberCardSheet(BuildContext context, Map member) {
  // An expired Bronze / Gold card shows (and is saved) as Blue.
  if (Membership.expireIfDue(member)) AppData.instance.saveSoon();
  final MemberCardInfo card = memberCardInfo(member);
  return showPrintBarcodeSheet(
    context,
    name: card.memberName,
    barcode: card.cardNumber,
    card: card,
  );
}

/// Opens Print barcode for [member]: a plain label with the member's name
/// and `m-` card barcode (with its number, no price), printed like a
/// product's label on this device's printer. [printer] replaces the
/// printer in tests.
Future<void> showMemberBarcodeSheet(
  BuildContext context,
  Map member, {
  LabelPrinter? printer,
}) => showPrintBarcodeSheet(
  context,
  name: member['name']?.toString() ?? '',
  barcode: member['barcode']?.toString() ?? '',
  printer: printer,
);

/// A membership card on screen, always in credit-card proportions
/// (ISO/IEC 7810 ID-1, 85.6 × 54 mm) on phones and laptops alike, at most
/// [maxWidth] wide and centred:
///
///     [STORE NAME]                     GOLD CARD
///
///                      Shopkeeper          ← brand, centred on the card
///
///     [member name]              +880********67
///      ||||| |||| ||||| (barcode) ||| ||||| ||||
///                  m-84920878320947
///
/// The card is laid out once at [designWidth] and scaled to fit, so text
/// and barcode keep their places at any size. No divider lines: a metallic
/// tier gradient, soft rings and a sheen give it its look.
class MemberCardView extends StatelessWidget {
  const MemberCardView({super.key, required this.card, this.maxWidth = 380});

  final MemberCardInfo card;
  final double maxWidth;

  static const double designWidth = 380;
  static const double designHeight = designWidth / MemberCardInfo.aspectRatio;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: AspectRatio(
          key: const Key('member-card-frame'),
          aspectRatio: MemberCardInfo.aspectRatio,
          child: FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(
              width: designWidth,
              height: designHeight,
              child: _CardFace(card: card),
            ),
          ),
        ),
      ),
    );
  }
}

class _CardFace extends StatelessWidget {
  const _CardFace({required this.card});

  final MemberCardInfo card;

  @override
  Widget build(BuildContext context) {
    final CardColours k = card.colours;
    final Color text = Color(k.text);
    final Color muted = Color(k.muted);
    return Container(
      key: Key('member-card-${card.tier.name}'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          colors: [for (final int s in k.stops) Color(s)],
          stops: const [0, 0.55, 1],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Stack(
        children: [
          // Rings and waves.
          Positioned.fill(
            child: CustomPaint(
              key: const Key('member-card-accents'),
              painter: _CardAccentsPainter(text),
            ),
          ),
          // Sheen: a soft light band from the top-left.
          Positioned.fill(
            child: DecoratedBox(
              key: const Key('member-card-sheen'),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.white.withValues(alpha: 0.28),
                    Colors.white.withValues(alpha: 0.0),
                    Colors.white.withValues(alpha: 0.0),
                    Colors.white.withValues(alpha: 0.10),
                  ],
                  stops: const [0, 0.38, 0.75, 1],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
            ),
          ),
          // The brand, in the exact centre of the card.
          Positioned.fill(
            child: Center(
              child: Text(
                card.brand,
                key: const Key('member-card-brand'),
                style: TextStyle(
                  fontFamily: Brand.fontFamily,
                  fontSize: 28,
                  height: 1.0,
                  color: text,
                  shadows: [
                    Shadow(
                      color: Colors.black.withValues(alpha: 0.18),
                      blurRadius: 4,
                      offset: const Offset(0, 1.5),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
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
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(color: text, width: 1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            card.tierTitle,
                            key: const Key('member-card-tier'),
                            style: TextStyle(
                              color: text,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.4,
                            ),
                          ),
                        ),
                        if (card.validThru.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            'VALID THRU ${card.validThru}',
                            key: const Key('member-card-valid-thru'),
                            style: TextStyle(
                              color: muted,
                              fontSize: 8.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
                const Spacer(),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Text(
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
                    ),
                    if (card.contact.isNotEmpty)
                      Text(
                        card.contact,
                        key: const Key('member-card-contact'),
                        style: TextStyle(color: muted, fontSize: 11),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.fromLTRB(10, 5, 10, 3),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    children: [
                      SizedBox(
                        height: 24,
                        child: BarcodeWidget(
                          barcode: Barcode.code128(),
                          data: card.cardNumber,
                          drawText: false,
                          errorBuilder: (context, error) => Text(
                            'Can\'t draw this barcode: $error',
                            style: const TextStyle(
                              color: Colors.red,
                              fontSize: 10,
                            ),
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
        ],
      ),
    );
  }
}

/// Soft concentric rings at the top right and a wave across the lower
/// half, in the card's text colour at low opacity.
class _CardAccentsPainter extends CustomPainter {
  const _CardAccentsPainter(this.colour);

  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = colour.withValues(alpha: 0.10);
    final Offset c = Offset(size.width * 0.92, size.height * 0.05);
    for (int i = 0; i < 4; i++) {
      ring.strokeWidth = 10.0 - i * 2;
      canvas.drawCircle(c, size.height * (0.45 + i * 0.18), ring);
    }
    final Paint wave = Paint()
      ..style = PaintingStyle.fill
      ..color = colour.withValues(alpha: 0.06);
    final Path path = Path()..moveTo(0, size.height * 0.62);
    for (double x = 0; x <= size.width; x += 4) {
      path.lineTo(
        x,
        size.height * 0.62 +
            math.sin(x / size.width * math.pi * 2) * size.height * 0.05,
      );
    }
    path
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(path, wave);
  }

  @override
  bool shouldRepaint(_CardAccentsPainter old) => old.colour != colour;
}
