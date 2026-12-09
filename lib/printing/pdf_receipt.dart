import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/print_layout.dart';
import 'package:shopkeeper/printing/receipt_data.dart';

/// The PDF's built-in font covers Latin-1, so symbols outside it are spelled
/// out instead of printing as empty boxes.
String _pdfSafe(String s) => s
    .replaceAll('€', 'EUR ')
    .replaceAll('৳', 'Tk ')
    .replaceAll('—', '-')
    .replaceAll('–', '-')
    .replaceAll('’', "'")
    .replaceAll('→', '->');

/// Builds a receipt PDF for a roll printer ([paper]). [target] is the page
/// the print dialog offers: the receipt fits inside its printable width on a
/// roll, and prints at real size (over several pages if long) on A4/Letter.
Future<Uint8List> buildPdfReceipt(
  ReceiptData r, {
  PaperWidth paper = PaperWidth.mm80,
  PdfPageFormat? target,
  int copies = 1,
}) async {
  final pw.Document doc = pw.Document(title: 'Receipt', author: r.storeName);
  final PrintLayout layout = PrintLayout.of(
    paper,
    target: target,
    top: 4 * PdfPageFormat.mm,
    bottom: 6 * PdfPageFormat.mm,
  );
  final double base = paper == PaperWidth.mm58 ? 7.5 : 8.5;

  pw.TextStyle style({double? size, bool bold = false, PdfColor? color}) =>
      pw.TextStyle(
        fontSize: size ?? base,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        color: color ?? PdfColors.black,
      );

  pw.Widget text(
    String s, {
    double? size,
    bool bold = false,
    pw.TextAlign align = pw.TextAlign.left,
    PdfColor? color,
  }) => pw.Text(
    _pdfSafe(s),
    textAlign: align,
    style: style(size: size, bold: bold, color: color),
  );

  // Thermal heads print one shade: coloured or grey text is dithered into
  // faint dots, so every tone prints solid black.
  PdfColor tone(ReceiptTone t) => PdfColors.black;

  pw.Widget row(ReceiptRow r, {double? size}) => pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Expanded(
        child: text(r.label, size: size, bold: r.bold, color: tone(r.tone)),
      ),
      if (r.value.isNotEmpty) ...[
        pw.SizedBox(width: 4),
        text(r.value, size: size, bold: r.bold, color: tone(r.tone)),
      ],
    ],
  );

  pw.Widget rule({bool solid = false}) => pw.Container(
    margin: const pw.EdgeInsets.symmetric(vertical: 3),
    height: solid ? 0.8 : 0.4,
    color: PdfColors.black,
  );

  // Built afresh per copy: a widget is laid out once per page.
  List<pw.Widget> body() => <pw.Widget>[
    text(
      r.storeName.toUpperCase(),
      size: base + 4,
      bold: true,
      align: pw.TextAlign.center,
    ),
    for (final String h in r.headerLines)
      text(h, size: base - 1, align: pw.TextAlign.center),
    if (r.seal != null) ...[
      pw.SizedBox(height: 4),
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(vertical: 2),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: PdfColors.black, width: 1.2),
        ),
        child: text(
          r.seal!,
          size: base + 3,
          bold: true,
          align: pw.TextAlign.center,
          color: PdfColors.black,
        ),
      ),
    ],
    rule(),
    for (final ReceiptRow m in r.meta) row(m),
    rule(),
    if (r.items.isNotEmpty) ...[
      pw.Row(
        children: [
          pw.Expanded(flex: 5, child: text('ITEM', bold: true)),
          pw.Expanded(
            flex: 2,
            child: text('QTY', bold: true, align: pw.TextAlign.center),
          ),
          pw.Expanded(
            flex: 3,
            child: text('TOTAL', bold: true, align: pw.TextAlign.right),
          ),
        ],
      ),
      rule(),
    ],
    for (final ReceiptItem it in r.items) ...[
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(flex: 5, child: text(it.name, bold: true)),
          pw.Expanded(
            flex: 2,
            child: text('${it.quantity}', align: pw.TextAlign.center),
          ),
          pw.Expanded(
            flex: 3,
            child: text(it.total, bold: true, align: pw.TextAlign.right),
          ),
        ],
      ),
      for (final ReceiptRow n in it.notes) row(n, size: base - 1),
      pw.SizedBox(height: 1.5),
    ],
    if (r.appliedDiscounts.isNotEmpty) ...[
      rule(),
      for (final ReceiptRow d in r.appliedDiscounts) row(d),
    ],
    rule(),
    for (final ReceiptRow t in r.totals) row(t),
    rule(solid: true),
    row(r.grandTotal, size: base + 2),
    rule(solid: true),
    for (final ReceiptRow p in r.payment) row(p),
    for (final ReceiptSection s in r.sections) ...[
      rule(),
      pw.Row(
        children: [
          pw.Expanded(
            child: text(
              s.title,
              size: base - 0.5,
              bold: true,
              color: tone(s.tone),
            ),
          ),
          if (s.subtitle.isNotEmpty) text(s.subtitle, size: base - 1.5),
        ],
      ),
      for (final ReceiptRow l in s.rows) row(l, size: base - 1),
    ],
    rule(),
    for (final String f in r.footerLines)
      text(f, size: base - 0.5, align: pw.TextAlign.center),
    if (r.barcode.isNotEmpty) ...[
      pw.SizedBox(height: 6),
      pw.Center(
        child: pw.BarcodeWidget(
          barcode: pw.Barcode.code128(),
          data: r.barcode,
          width: layout.barcodeWidth(paper),
          height: 14 * PdfPageFormat.mm,
          textStyle: style(size: base - 1),
        ),
      ),
    ],
  ];

  // Each copy starts on its own page (a separate tear-off on a roll).
  for (int i = 0; i < copies.clamp(1, 5); i++) {
    if (layout.sheet) {
      // A4/Letter: real size, top-centred, continuing on the next page.
      doc.addPage(
        pw.MultiPage(
          pageFormat: layout.page,
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          build: (context) => body(),
        ),
      );
    } else {
      doc.addPage(
        pw.Page(
          pageFormat: layout.page,
          build: (context) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: body(),
          ),
        ),
      );
    }
  }
  return doc.save();
}
