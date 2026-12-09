import 'package:pdf/pdf.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';

/// Where a receipt or label goes on the page the print dialog gives us.
///
/// Thermal heads print narrower than their paper: 72 mm on 80 mm rolls and
/// 48 mm on 58 mm rolls. Windows drivers often report that printable width
/// as the page, so content laid out for the full paper width lost its right
/// edge (the amounts, half a "£" left as a stray bracket, the end of the
/// barcode). Content is now always kept inside the printable width.
///
/// A4/Letter (the web's print dialog, or an office printer) gets the same
/// roll-width content at real size, upright at the top of the page, instead
/// of a short wide page the browser turned sideways and scaled up to fill
/// the sheet.
class PrintLayout {
  const PrintLayout._({
    required this.page,
    required this.contentWidth,
    required this.sheet,
  });

  /// The page to draw on (margins included).
  final PdfPageFormat page;

  /// Width of the receipt or label column.
  final double contentWidth;

  /// True on an office sheet (A4, Letter…): several labels per page and
  /// long receipts across pages.
  final bool sheet;

  /// Anything wider than this is a sheet, not a roll.
  static const double maxRollWidth = 100 * PdfPageFormat.mm;

  /// Smallest side margin on a roll page.
  static const double minSide = 1.5 * PdfPageFormat.mm;

  static double paperWidth(PaperWidth paper) =>
      (paper == PaperWidth.mm58 ? 58 : 80) * PdfPageFormat.mm;

  /// What the print head can reach on [paper].
  static double printableWidth(PaperWidth paper) =>
      (paper == PaperWidth.mm58 ? 48 : 72) * PdfPageFormat.mm;

  /// The layout on [target] (the dialog's page; null for a saved PDF).
  factory PrintLayout.of(
    PaperWidth paper, {
    PdfPageFormat? target,
    double top = 3 * PdfPageFormat.mm,
    double bottom = 5 * PdfPageFormat.mm,
  }) {
    final double printable = printableWidth(paper);
    if (target != null && target.width > maxRollWidth) {
      // A sheet: portrait, the roll column at real size, centred.
      final PdfPageFormat portrait = target.portrait;
      final double side = (portrait.width - printable) / 2;
      return PrintLayout._(
        page: portrait.copyWith(
          marginLeft: side,
          marginRight: side,
          marginTop: 12 * PdfPageFormat.mm,
          marginBottom: 12 * PdfPageFormat.mm,
        ),
        contentWidth: printable,
        sheet: true,
      );
    }
    // A roll: as wide as the driver's page (or the paper for a saved PDF),
    // as tall as the content, the column inside the printable width.
    final double width = target != null && target.width > 0
        ? target.width
        : paperWidth(paper);
    double side = (width - printable) / 2;
    if (side < minSide) side = minSide;
    return PrintLayout._(
      page: PdfPageFormat(
        width,
        double.infinity,
        marginLeft: side,
        marginRight: side,
        marginTop: top,
        marginBottom: bottom,
      ),
      contentWidth: width - 2 * side,
      sheet: false,
    );
  }

  /// Barcode width for this layout: readable, never wider than the column.
  double barcodeWidth(PaperWidth paper) {
    final double want = (paper == PaperWidth.mm58 ? 40 : 52) * PdfPageFormat.mm;
    return want < contentWidth ? want : contentWidth;
  }
}
