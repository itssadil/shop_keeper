import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shopkeeper/printing/escpos_receipt.dart';

/// What goes on a membership card: the shop's name, the member and the
/// card number (also its barcode).
@immutable
class MemberCardInfo {
  const MemberCardInfo({
    required this.storeName,
    required this.memberName,
    required this.cardNumber,
    this.contact = '',
  });

  final String storeName;
  final String memberName;
  final String cardNumber;

  /// Masked phone or email ("•••• 0123"), or empty.
  final String contact;

  static const String badge = 'MEMBERSHIP CARD';

  /// The card number in groups for reading ("m-0278 2839 8290").
  String get formattedNumber {
    final String n = cardNumber.trim();
    final int dash = n.indexOf('-');
    final String prefix = dash == -1 ? '' : n.substring(0, dash + 1);
    final String digits = dash == -1 ? n : n.substring(dash + 1);
    final List<String> groups = [
      for (int i = 0; i < digits.length; i += 4)
        digits.substring(i, i + 4 > digits.length ? digits.length : i + 4),
    ];
    return '$prefix${groups.join(' ')}';
  }
}

/// A barcode label: a product, discount or membership card's barcode with
/// its name (and price, for products) above it. With [card] set it prints
/// as a branded membership card instead.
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

/// Card colours (fixed, so the card looks the same in light and dark mode).
const PdfColor _cardBlue = PdfColor.fromInt(0xFF18389A);
const PdfColor _cardBlueDeep = PdfColor.fromInt(0xFF0E2266);
const PdfColor _cardGold = PdfColor.fromInt(0xFFF2C14E);

/// Credit-card size (85.6 × 54 mm, like a Clubcard or Nectar card).
const PdfPageFormat memberCardFormat = PdfPageFormat(
  85.6 * PdfPageFormat.mm,
  54 * PdfPageFormat.mm,
  marginAll: 0,
);

pw.Widget _pdfMemberCard(MemberCardInfo c) => pw.Container(
  decoration: pw.BoxDecoration(
    borderRadius: pw.BorderRadius.circular(10),
    gradient: const pw.LinearGradient(
      colors: [_cardBlue, _cardBlueDeep],
      begin: pw.Alignment.topLeft,
      end: pw.Alignment.bottomRight,
    ),
  ),
  padding: const pw.EdgeInsets.fromLTRB(12, 9, 12, 8),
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
                color: PdfColors.white,
                fontSize: 13,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: pw.BoxDecoration(
              color: _cardGold,
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Text(
              'MEMBER',
              style: pw.TextStyle(
                fontSize: 6.5,
                fontWeight: pw.FontWeight.bold,
                color: _cardBlueDeep,
              ),
            ),
          ),
        ],
      ),
      pw.Text(
        MemberCardInfo.badge,
        style: const pw.TextStyle(color: _cardGold, fontSize: 6.5),
      ),
      pw.Spacer(),
      pw.Text(
        _pdfSafe(c.memberName),
        maxLines: 1,
        style: pw.TextStyle(
          color: PdfColors.white,
          fontSize: 10,
          fontWeight: pw.FontWeight.bold,
        ),
      ),
      if (c.contact.isNotEmpty)
        pw.Text(
          _pdfSafe(c.contact),
          style: const pw.TextStyle(color: PdfColors.grey300, fontSize: 6.5),
        ),
      pw.SizedBox(height: 4),
      pw.Container(
        padding: const pw.EdgeInsets.fromLTRB(6, 4, 6, 2),
        decoration: pw.BoxDecoration(
          color: PdfColors.white,
          borderRadius: pw.BorderRadius.circular(5),
        ),
        child: pw.Column(
          children: [
            pw.BarcodeWidget(
              barcode: pw.Barcode.code128(),
              data: c.cardNumber,
              height: 22,
              drawText: false,
            ),
            pw.SizedBox(height: 1.5),
            pw.Text(
              c.formattedNumber,
              style: const pw.TextStyle(fontSize: 7, letterSpacing: 0.6),
            ),
          ],
        ),
      ),
    ],
  ),
);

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

/// The same labels for a thermal printer (ESC/POS), cut after each one.
Uint8List buildEscPosLabels(
  BarcodeLabel label, {
  int copies = 1,
  PaperWidth paper = PaperWidth.mm80,
}) {
  final EscPosBuilder p = EscPosBuilder();
  final MemberCardInfo? card = label.card;
  final String rule = '-' * paper.columns;
  for (int i = 0; i < copies.clamp(1, BarcodeLabel.maxCopies); i++) {
    p.alignCenter();
    if (card != null) {
      p.text(rule);
      p.bold(true);
      p.large(true);
      p.text(card.storeName.toUpperCase());
      p.large(false);
      p.text(MemberCardInfo.badge);
      p.bold(false);
      p.text(rule);
      p.bold(true);
      p.text(card.memberName);
      p.bold(false);
      if (card.contact.isNotEmpty) p.text(card.contact.replaceAll('•', '*'));
      p.feed();
      p.barcode128(card.cardNumber);
      p.text(rule);
    } else {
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
