import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shopkeeper/printing/escpos_receipt.dart';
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

/// Builds a receipt PDF sized for a roll printer ([paper]) that also prints
/// fine on A4 through the system print dialog.
Future<Uint8List> buildPdfReceipt(
  ReceiptData r, {
  PaperWidth paper = PaperWidth.mm80,
}) async {
  final pw.Document doc = pw.Document(title: 'Receipt', author: r.storeName);
  final PdfPageFormat format = paper == PaperWidth.mm58
      ? PdfPageFormat.roll57
      : PdfPageFormat.roll80;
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

  PdfColor tone(ReceiptTone t) => switch (t) {
    ReceiptTone.normal => PdfColors.black,
    ReceiptTone.muted => PdfColors.grey700,
    ReceiptTone.discount => PdfColors.green800,
    ReceiptTone.free => PdfColors.blue900,
    ReceiptTone.refund => PdfColors.red700,
  };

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
    color: solid ? PdfColors.black : PdfColors.grey600,
  );

  doc.addPage(
    pw.Page(
      pageFormat: format.copyWith(
        marginLeft: 4 * PdfPageFormat.mm,
        marginRight: 4 * PdfPageFormat.mm,
        marginTop: 4 * PdfPageFormat.mm,
        marginBottom: 6 * PdfPageFormat.mm,
      ),
      build: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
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
                border: pw.Border.all(color: PdfColors.red, width: 1.2),
              ),
              child: text(
                r.seal!,
                size: base + 3,
                bold: true,
                align: pw.TextAlign.center,
                color: PdfColors.red,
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
                if (s.subtitle.isNotEmpty)
                  text(s.subtitle, size: base - 1.5, color: PdfColors.grey700),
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
                width: paper == PaperWidth.mm58
                    ? 42 * PdfPageFormat.mm
                    : 58 * PdfPageFormat.mm,
                height: 14 * PdfPageFormat.mm,
                textStyle: style(size: base - 1),
              ),
            ),
          ],
        ],
      ),
    ),
  );
  return doc.save();
}
