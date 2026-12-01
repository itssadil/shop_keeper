import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shopkeeper/printing/escpos_receipt.dart';

/// A barcode label: a product, discount or membership card's barcode with
/// its name (and price, for products) above it.
@immutable
class BarcodeLabel {
  const BarcodeLabel({
    required this.name,
    required this.barcode,
    this.caption = '',
  });

  final String name;
  final String barcode;

  /// Extra line under the name (e.g. the price).
  final String caption;

  static const int maxCopies = 100;

  /// [count] clamped to 1…[maxCopies] (1 when empty or invalid).
  static int copiesFrom(String? count) {
    final int n = int.tryParse((count ?? '').trim()) ?? 1;
    return n.clamp(1, maxCopies);
  }
}

String _pdfSafe(String s) =>
    s.replaceAll('€', 'EUR ').replaceAll('৳', 'Tk ').replaceAll('—', '-');

/// [copies] labels in one PDF, one per roll-width page (also prints on A4).
Future<Uint8List> buildPdfLabels(
  BarcodeLabel label, {
  int copies = 1,
  PaperWidth paper = PaperWidth.mm80,
}) async {
  final pw.Document doc = pw.Document(title: 'Barcode ${label.barcode}');
  final PdfPageFormat format =
      (paper == PaperWidth.mm58 ? PdfPageFormat.roll57 : PdfPageFormat.roll80)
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
        build: (context) => pw.Column(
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
                style: const pw.TextStyle(fontSize: 9),
              ),
            pw.SizedBox(height: 4),
            pw.BarcodeWidget(
              barcode: pw.Barcode.code128(),
              data: label.barcode,
              height: 42,
              drawText: true,
              textStyle: const pw.TextStyle(fontSize: 9),
            ),
          ],
        ),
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
  for (int i = 0; i < copies.clamp(1, BarcodeLabel.maxCopies); i++) {
    p.alignCenter();
    p.bold(true);
    p.text(label.name);
    p.bold(false);
    if (label.caption.isNotEmpty) p.text(label.caption);
    p.barcode128(label.barcode);
    p.cut();
  }
  return p.build();
}
