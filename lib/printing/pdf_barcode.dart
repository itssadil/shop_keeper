import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shopkeeper/printing/print_layout.dart';

/// A CODE128 barcode for a PDF that a thermal printer driver prints
/// cleanly: every bar a whole number of printer dots (see
/// [PrintLayout.dotsPerModule]), centred in [space] points whose left edge
/// is [left] points from the paper's left edge, with the barcode's own
/// left edge on a whole dot. The number is drawn under the bars.
pw.Widget pdfBarcode(
  String data, {
  required double left,
  required double space,
  double height = 14 * PdfPageFormat.mm,
  pw.TextStyle? textStyle,
}) {
  final double? w = PrintLayout.barcodeWidthFor(data, space);
  if (w == null) {
    return pw.Center(child: pw.Text(data, style: textStyle));
  }
  final double pad = PrintLayout.snap(left + (space - w) / 2) - left;
  return pw.Container(
    alignment: pw.Alignment.centerLeft,
    padding: pw.EdgeInsets.only(left: pad < 0 ? 0 : pad),
    child: pw.BarcodeWidget(
      barcode: pw.Barcode.code128(),
      data: data,
      width: w,
      height: height,
      drawText: true,
      textStyle: textStyle,
    ),
  );
}
