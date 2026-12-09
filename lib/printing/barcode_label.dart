import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shopkeeper/branding/brand.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/print_layout.dart';

/// Colours of a tier's card (fixed, so a card looks the same in light and
/// dark mode): a three-stop metallic gradient, the text colour and a softer
/// colour for secondary text and the decorative rings.
@immutable
class CardColours {
  const CardColours(this.stops, this.text, this.muted);

  /// Light → mid → deep, drawn diagonally for a metallic look.
  final List<int> stops;
  final int text;
  final int muted;

  int get top => stops.first;
  int get bottom => stops.last;

  static CardColours of(MemberTier tier) => switch (tier) {
    // Sapphire blue.
    MemberTier.blue => const CardColours(
      [0xFF4C7DF0, 0xFF1D44B4, 0xFF0B1E5C],
      0xFFFFFFFF,
      0xFFC9D6FF,
    ),
    // Polished bronze.
    MemberTier.bronze => const CardColours(
      [0xFFE7A872, 0xFFB06A34, 0xFF5E3112],
      0xFFFFFFFF,
      0xFFF8E0CA,
    ),
    // Brushed gold.
    MemberTier.gold => const CardColours(
      [0xFFFBE9A6, 0xFFE2B43C, 0xFF9C7210],
      0xFF2E2200,
      0xFF5A4200,
    ),
  };
}

/// What goes on a membership card (credit-card size, ISO/IEC 7810 ID-1):
///
///     [STORE NAME]                     GOLD CARD
///
///                      Shopkeeper          ← brand, centred on the card
///
///     [member name]              +880********67
///      ||||| |||| ||||| (barcode) ||| ||||| ||||
///                  m-84920878320947
@immutable
class MemberCardInfo {
  const MemberCardInfo({
    required this.storeName,
    required this.memberName,
    required this.cardNumber,
    this.contact = '',
    this.tier = MemberTier.blue,
    this.brand = Brand.defaultName,
    this.validThru = '',
  });

  final String storeName;
  final String memberName;
  final String cardNumber;

  /// The member's masked phone number ("+880********67"), or the masked
  /// email for a member without a phone ("a***@mail.com"), or empty.
  final String contact;
  final MemberTier tier;

  /// The platform's name in the centre of the card ([Brand.name]).
  final String brand;

  /// When a Bronze / Gold card runs out, as on a bank card ("12/27");
  /// empty for Blue.
  final String validThru;

  /// Card width : height (85.6 mm × 54 mm).
  static const double aspectRatio = 85.6 / 54;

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

/// The bundled brand font for the PDF, or null (e.g. no asset bundle).
Future<pw.Font?> _brandFont() async {
  try {
    return pw.Font.ttf(await rootBundle.load(Brand.fontAsset));
  } catch (_) {
    return null;
  }
}

/// A decorative ring (outline circle) for the card background.
pw.Widget _ring(double size, double stroke, PdfColor colour) => pw.Container(
  width: size,
  height: size,
  decoration: pw.BoxDecoration(
    shape: pw.BoxShape.circle,
    border: pw.Border.all(color: colour, width: stroke),
  ),
);

/// The PDF card: the same layout as the screen ([MemberCardView]), without
/// dividers: metallic gradient, rings, the brand in the exact centre.
pw.Widget _pdfMemberCard(MemberCardInfo c, pw.Font? brandFont) {
  final CardColours k = c.colours;
  final PdfColor text = PdfColor.fromInt(k.text);
  final PdfColor muted = PdfColor.fromInt(k.muted);
  final PdfColor accent = PdfColor.fromInt(k.text);
  return pw.ClipRRect(
    horizontalRadius: 10,
    verticalRadius: 10,
    child: pw.Container(
      decoration: pw.BoxDecoration(
        gradient: pw.LinearGradient(
          colors: [for (final int s in k.stops) PdfColor.fromInt(s)],
          begin: pw.Alignment.topLeft,
          end: pw.Alignment.bottomRight,
        ),
      ),
      child: pw.Stack(
        children: [
          // Accents: two rings off the right edge and one bottom-left.
          pw.Positioned(
            right: -40,
            top: -55,
            child: pw.Opacity(opacity: 0.16, child: _ring(150, 14, accent)),
          ),
          pw.Positioned(
            right: -12,
            top: -22,
            child: pw.Opacity(opacity: 0.12, child: _ring(85, 3, accent)),
          ),
          pw.Positioned(
            left: -45,
            bottom: -60,
            child: pw.Opacity(opacity: 0.10, child: _ring(120, 8, accent)),
          ),
          // Sheen: a soft light band across the top.
          pw.Positioned.fill(
            child: pw.Opacity(
              opacity: 0.18,
              child: pw.Container(
                decoration: const pw.BoxDecoration(
                  gradient: pw.LinearGradient(
                    colors: [PdfColors.white, PdfColor(1, 1, 1, 0)],
                    begin: pw.Alignment.topCenter,
                    end: pw.Alignment.center,
                  ),
                ),
              ),
            ),
          ),
          // The brand, in the exact centre of the card.
          pw.Positioned.fill(
            child: pw.Center(
              child: pw.Text(
                _pdfSafe(c.brand),
                style: pw.TextStyle(
                  font: brandFont,
                  fontStyle: brandFont == null
                      ? pw.FontStyle.italic
                      : pw.FontStyle.normal,
                  fontWeight: brandFont == null
                      ? pw.FontWeight.bold
                      : pw.FontWeight.normal,
                  color: text,
                  fontSize: 17,
                ),
              ),
            ),
          ),
          pw.Padding(
            padding: const pw.EdgeInsets.fromLTRB(11, 9, 11, 7),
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
                          fontSize: 9.5,
                          fontWeight: pw.FontWeight.bold,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 1.5,
                      ),
                      decoration: pw.BoxDecoration(
                        border: pw.Border.all(color: text, width: 0.6),
                        borderRadius: pw.BorderRadius.circular(5),
                      ),
                      child: pw.Text(
                        c.tierTitle,
                        style: pw.TextStyle(
                          color: text,
                          fontSize: 6.5,
                          fontWeight: pw.FontWeight.bold,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                  ],
                ),
                pw.Spacer(),
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Expanded(
                      child: pw.Text(
                        _pdfSafe(c.memberName),
                        maxLines: 1,
                        style: pw.TextStyle(
                          color: text,
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                    if (c.contact.isNotEmpty)
                      pw.Text(
                        _pdfSafe(c.contact),
                        style: pw.TextStyle(color: muted, fontSize: 6.5),
                      ),
                  ],
                ),
                pw.SizedBox(height: 3),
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
                        height: 16,
                        drawText: false,
                      ),
                      pw.SizedBox(height: 1),
                      pw.Text(
                        c.cardNumber,
                        style: const pw.TextStyle(
                          fontSize: 6.5,
                          letterSpacing: 0.6,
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
    ),
  );
}

/// Height of a plain label's barcode bars.
const double labelBarcodeHeight = 14 * PdfPageFormat.mm;

/// A plain label, [width] wide: the name, the caption, then the barcode at
/// [barcodeWidth] (upright, never wider than the label) with its number.
pw.Widget _pdfLabel(
  BarcodeLabel label, {
  required double width,
  required double barcodeWidth,
}) => pw.SizedBox(
  width: width,
  child: pw.Column(
    mainAxisSize: pw.MainAxisSize.min,
    crossAxisAlignment: pw.CrossAxisAlignment.center,
    children: [
      pw.Text(
        _pdfSafe(label.name),
        textAlign: pw.TextAlign.center,
        style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
      ),
      if (label.caption.isNotEmpty)
        pw.Text(
          _pdfSafe(label.caption),
          textAlign: pw.TextAlign.center,
          style: const pw.TextStyle(fontSize: 9),
        ),
      pw.SizedBox(height: 4),
      pw.BarcodeWidget(
        barcode: pw.Barcode.code128(),
        data: label.barcode,
        width: barcodeWidth,
        height: labelBarcodeHeight,
        drawText: true,
        textStyle: const pw.TextStyle(fontSize: 9),
      ),
    ],
  ),
);

/// [copies] labels in one PDF. [target] is the page the print dialog
/// offers:
///
/// - a roll (a thermal printer's driver): one label per page, inside the
///   head's printable width so no bars or digits are cut off;
/// - A4/Letter (the web's dialog, an office printer): labels at real size,
///   upright, several to a page.
///
/// Membership cards are credit-card size (several to a sheet on A4/Letter).
Future<Uint8List> buildPdfLabels(
  BarcodeLabel label, {
  int copies = 1,
  PaperWidth paper = PaperWidth.mm80,
  PdfPageFormat? target,
}) async {
  final MemberCardInfo? card = label.card;
  final pw.Document doc = pw.Document(
    title: card != null
        ? 'Membership card ${label.barcode}'
        : 'Barcode ${label.barcode}',
    author: card?.storeName,
  );
  final pw.Font? brandFont = card == null ? null : await _brandFont();
  final int n = copies.clamp(1, BarcodeLabel.maxCopies);
  final PrintLayout layout = PrintLayout.of(paper, target: target);

  if (layout.sheet) {
    final double gap = 6 * PdfPageFormat.mm;
    final PdfPageFormat page = layout.page.copyWith(
      marginLeft: 12 * PdfPageFormat.mm,
      marginRight: 12 * PdfPageFormat.mm,
    );
    final List<pw.Widget> items = [
      for (int i = 0; i < n; i++)
        card != null
            ? pw.SizedBox(
                width: memberCardFormat.width,
                height: memberCardFormat.height,
                child: _pdfMemberCard(card, brandFont),
              )
            : pw.Container(
                padding: const pw.EdgeInsets.all(3 * PdfPageFormat.mm),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey400, width: 0.4),
                ),
                child: _pdfLabel(
                  label,
                  width: layout.contentWidth * 0.8,
                  barcodeWidth: layout.barcodeWidth(paper),
                ),
              ),
    ];
    doc.addPage(
      pw.MultiPage(
        pageFormat: page,
        build: (context) => [
          pw.Wrap(spacing: gap, runSpacing: gap, children: items),
        ],
      ),
    );
    return doc.save();
  }

  for (int i = 0; i < n; i++) {
    doc.addPage(
      pw.Page(
        pageFormat: card != null ? memberCardFormat : layout.page,
        build: (context) => card != null
            ? _pdfMemberCard(card, brandFont)
            : pw.Center(
                child: _pdfLabel(
                  label,
                  width: layout.contentWidth,
                  barcodeWidth: layout.barcodeWidth(paper),
                ),
              ),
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
    c.brand,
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
      p.text(lines[3]); // the brand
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
