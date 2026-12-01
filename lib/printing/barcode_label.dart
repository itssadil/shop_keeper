import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';

/// Colours of a tier's card (fixed, so a card looks the same in light and
/// dark mode): a gradient and the text colour on it.
@immutable
class CardColours {
  const CardColours(this.top, this.bottom, this.text, this.muted);
  final int top;
  final int bottom;
  final int text;
  final int muted;

  static CardColours of(MemberTier tier) => switch (tier) {
    MemberTier.blue => const CardColours(
      0xFF2457D6,
      0xFF0E2266,
      0xFFFFFFFF,
      0xFFC9D6FF,
    ),
    MemberTier.bronze => const CardColours(
      0xFFC07A3E,
      0xFF6B3A16,
      0xFFFFFFFF,
      0xFFF6D9BF,
    ),
    MemberTier.gold => const CardColours(
      0xFFF6D365,
      0xFFB8860B,
      0xFF2E2200,
      0xFF5A4200,
    ),
  };
}

/// What goes on a membership card:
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
@immutable
class MemberCardInfo {
  const MemberCardInfo({
    required this.storeName,
    required this.memberName,
    required this.cardNumber,
    this.contact = '',
    this.tier = MemberTier.blue,
  });

  final String storeName;
  final String memberName;
  final String cardNumber;

  /// The member's masked phone number ("+880********67"), or the masked
  /// email for a member without a phone ("a***@mail.com"), or empty.
  final String contact;
  final MemberTier tier;

  /// The app's name in the middle of every card.
  static const String brand = 'Shopkeeper';

  /// "BLUE CARD", "BRONZE CARD", "GOLD CARD".
  String get tierTitle => '${tier.label.toUpperCase()} CARD';

  CardColours get colours => CardColours.of(tier);

  /// A phone number with only its first 4 and last 2 characters shown
  /// ("+880 1712-345667" → "+880********67"); '' for no number.
  static String maskPhone(String phone) {
    phone = phone.trim().replaceAll(RegExp(r'[^0-9+]'), '');
    if (phone.length <= 6) return phone;
    return '${phone.substring(0, 4)}'
        '${'*' * (phone.length - 6)}'
        '${phone.substring(phone.length - 2)}';
  }

  /// An email with only its first letter and domain shown
  /// ("ann@mail.com" → "a***@mail.com"); '' for none.
  static String maskEmail(String email) {
    final String e = email.trim();
    final int at = e.indexOf('@');
    return at <= 0 ? e : '${e[0]}***${e.substring(at)}';
  }
}

/// A barcode label: a product, discount or membership card's barcode with
/// its name (and price, for products) above it. With [card] set it prints
/// as a membership card instead.
@immutable
class BarcodeLabel {
  const BarcodeLabel({
    required this.name,
    required this.barcode,
    this.caption = '',
    this.card,
  });

  final String name;
  final String barcode;

  /// Extra line under the name (e.g. the price).
  final String caption;

  /// Membership card details, when this label is a member's card.
  final MemberCardInfo? card;

  static const int maxCopies = 100;

  /// [count] clamped to 1…[maxCopies] (1 when empty or invalid).
  static int copiesFrom(String? count) {
    final int n = int.tryParse((count ?? '').trim()) ?? 1;
    return n.clamp(1, maxCopies);
  }
}

String _pdfSafe(String s) => s
    .replaceAll('€', 'EUR ')
    .replaceAll('৳', 'Tk ')
    .replaceAll('—', '-')
    .replaceAll('•', '*');

/// Credit-card size (85.6 × 54 mm).
const PdfPageFormat memberCardFormat = PdfPageFormat(
  85.6 * PdfPageFormat.mm,
  54 * PdfPageFormat.mm,
  marginAll: 0,
);

pw.Widget _pdfMemberCard(MemberCardInfo c) {
  final CardColours k = c.colours;
  final PdfColor text = PdfColor.fromInt(k.text);
  final PdfColor muted = PdfColor.fromInt(k.muted);
  pw.Widget rule() => pw.Container(
    height: 0.6,
    margin: const pw.EdgeInsets.symmetric(vertical: 3),
    color: muted,
  );
  return pw.Container(
    decoration: pw.BoxDecoration(
      borderRadius: pw.BorderRadius.circular(10),
      gradient: pw.LinearGradient(
        colors: [PdfColor.fromInt(k.top), PdfColor.fromInt(k.bottom)],
        begin: pw.Alignment.topLeft,
        end: pw.Alignment.bottomRight,
      ),
    ),
    padding: const pw.EdgeInsets.fromLTRB(11, 8, 11, 7),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Row(
          children: [
            pw.Expanded(
              child: pw.Text(
                _pdfSafe(c.storeName.toUpperCase()),
                maxLines: 1,
                style: pw.TextStyle(
                  color: text,
                  fontSize: 10.5,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            pw.Text(
              c.tierTitle,
              style: pw.TextStyle(
                color: text,
                fontSize: 7.5,
                fontWeight: pw.FontWeight.bold,
                letterSpacing: 0.8,
              ),
            ),
          ],
        ),
        rule(),
        pw.Center(
          child: pw.Text(
            MemberCardInfo.brand,
            style: pw.TextStyle(
              color: text,
              fontSize: 8,
              fontStyle: pw.FontStyle.italic,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
        ),
        rule(),
        pw.Text(
          _pdfSafe(c.memberName),
          maxLines: 1,
          style: pw.TextStyle(
            color: text,
            fontSize: 9,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        if (c.contact.isNotEmpty)
          pw.Text(
            _pdfSafe(c.contact),
            style: pw.TextStyle(color: muted, fontSize: 6.5),
          ),
        rule(),
        pw.Spacer(),
        pw.Container(
          padding: const pw.EdgeInsets.fromLTRB(6, 3, 6, 1.5),
          decoration: pw.BoxDecoration(
            color: PdfColors.white,
            borderRadius: pw.BorderRadius.circular(4),
          ),
          child: pw.Column(
            children: [
              pw.BarcodeWidget(
                barcode: pw.Barcode.code128(),
                data: c.cardNumber,
                height: 17,
                drawText: false,
              ),
              pw.SizedBox(height: 1),
              pw.Text(
                c.cardNumber,
                style: const pw.TextStyle(fontSize: 6.5, letterSpacing: 0.6),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

pw.Widget _pdfLabel(BarcodeLabel label) => pw.Column(
  crossAxisAlignment: pw.CrossAxisAlignment.center,
  children: [
    pw.Text(
      _pdfSafe(label.name),
      textAlign: pw.TextAlign.center,
      style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
    ),
    if (label.caption.isNotEmpty)
      pw.Text(_pdfSafe(label.caption), style: const pw.TextStyle(fontSize: 9)),
    pw.SizedBox(height: 4),
    pw.BarcodeWidget(
      barcode: pw.Barcode.code128(),
      data: label.barcode,
      height: 42,
      drawText: true,
      textStyle: const pw.TextStyle(fontSize: 9),
    ),
  ],
);

/// [copies] labels in one PDF, one per page. Plain labels are roll width
/// (they also print on A4); membership cards are credit-card size.
Future<Uint8List> buildPdfLabels(
  BarcodeLabel label, {
  int copies = 1,
  PaperWidth paper = PaperWidth.mm80,
}) async {
  final MemberCardInfo? card = label.card;
  final pw.Document doc = pw.Document(
    title: card != null
        ? 'Membership card ${label.barcode}'
        : 'Barcode ${label.barcode}',
    author: card?.storeName,
  );
  final PdfPageFormat format = card != null
      ? memberCardFormat
      : (paper == PaperWidth.mm58 ? PdfPageFormat.roll57 : PdfPageFormat.roll80)
            .copyWith(
              marginLeft: 4 * PdfPageFormat.mm,
              marginRight: 4 * PdfPageFormat.mm,
              marginTop: 3 * PdfPageFormat.mm,
              marginBottom: 5 * PdfPageFormat.mm,
            );
  for (int i = 0; i < copies.clamp(1, BarcodeLabel.maxCopies); i++) {
    doc.addPage(
      pw.Page(
        pageFormat: format,
        build: (context) =>
            card != null ? _pdfMemberCard(card) : _pdfLabel(label),
      ),
    );
  }
  return doc.save();
}

/// [left] and [right] on one line of [width] characters.
String _leftRight(String left, String right, int width) {
  final int room = width - right.length - 1;
  final String l = left.length > room ? left.substring(0, room) : left;
  return '$l${' ' * (width - l.length - right.length)}$right';
}

/// The card's text lines for a thermal printer (the barcode goes between
/// the last two rules).
List<String> memberCardTicketLines(MemberCardInfo c, PaperWidth paper) {
  final int w = paper.columns;
  return [
    '=' * w,
    _leftRight(c.storeName.toUpperCase(), c.tierTitle, w),
    '-' * w,
    MemberCardInfo.brand,
    '-' * w,
    c.memberName,
    if (c.contact.isNotEmpty) c.contact,
    '-' * w,
  ];
}

/// The same labels for a thermal printer (ESC/POS), cut after each one.
Uint8List buildEscPosLabels(
  BarcodeLabel label, {
  int copies = 1,
  PaperWidth paper = PaperWidth.mm80,
}) {
  final EscPosBuilder p = EscPosBuilder();
  final MemberCardInfo? card = label.card;
  for (int i = 0; i < copies.clamp(1, BarcodeLabel.maxCopies); i++) {
    if (card != null) {
      final List<String> lines = memberCardTicketLines(card, paper);
      p.alignLeft();
      p.text(lines[0]);
      p.bold(true);
      p.text(lines[1]);
      p.bold(false);
      p.text(lines[2]);
      p.alignCenter();
      p.bold(true);
      p.text(lines[3]); // Shopkeeper
      p.bold(false);
      p.alignLeft();
      for (final String l in lines.skip(4)) {
        p.text(l);
      }
      p.alignCenter();
      p.barcode128(card.cardNumber); // with the number printed below it
      p.alignLeft();
      p.text('=' * paper.columns);
    } else {
      p.alignCenter();
      p.bold(true);
      p.text(label.name);
      p.bold(false);
      if (label.caption.isNotEmpty) p.text(label.caption);
      p.barcode128(label.barcode);
    }
    p.cut();
  }
  return p.build();
}
