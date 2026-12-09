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
    // as tall as the content.
    final double width = target != null && target.width > 0
        ? target.width
        : paperWidth(paper);
    final (double left, double right) = rollColumn(paper, width, target);
    return PrintLayout._(
      page: PdfPageFormat(
        width,
        double.infinity,
        marginLeft: left,
        marginRight: width - right,
        marginTop: top,
        marginBottom: bottom,
      ),
      contentWidth: right - left,
      sheet: false,
    );
  }

  /// Breathing room kept inside the printable strip.
  static const double pad = 0.5 * PdfPageFormat.mm;

  /// Where the column goes across a roll page [width] wide: its left and
  /// right edges, measured from the paper's left edge.
  ///
  /// Windows prints the page at real size from the paper's left edge, and
  /// only the driver's printable strip comes out. That strip is what the
  /// dialog's page margins describe, so when the driver reports margins the
  /// column sits inside them.
  ///
  /// When it reports none, the strip could start at the left edge (the
  /// Goojprt PT-210 / POS-58 driver: 0–48 mm of a 58 mm page) or be centred
  /// (5–53 mm). The column then uses only the part that is printable either
  /// way (5–48 mm on 58 mm paper, 4–72 mm on 80 mm), so nothing is cut off
  /// on either kind of printer. A saved PDF (no [target]) is centred.
  static (double, double) rollColumn(
    PaperWidth paper,
    double width,
    PdfPageFormat? target,
  ) {
    final double printable = printableWidth(paper);
    double lo;
    double hi;
    if (target == null) {
      final double side = ((width - printable) / 2).clamp(minSide, width);
      lo = side;
      hi = width - side;
    } else if (target.marginLeft > 0 || target.marginRight > 0) {
      lo = target.marginLeft + pad;
      hi = width - target.marginRight - pad;
      // Never wider than the head, centred in the strip.
      final double extra = (hi - lo) - printable;
      if (extra > 0) {
        lo += extra / 2;
        hi -= extra / 2;
      }
    } else {
      lo = (width - printable) / 2;
      hi = printable < width ? printable : width;
      if (lo < minSide) lo = minSide;
      if (hi > width - minSide) hi = width - minSide;
      lo += pad;
      hi -= pad;
    }
    // Anything too narrow to use: the page itself, inside the minimum side.
    if (hi - lo < 30 * PdfPageFormat.mm) {
      lo = minSide;
      hi = width - minSide;
    }
    return (lo, hi);
  }

  /// One dot of a thermal head: 8 a millimetre (203 dpi), in points.
  static const double printerDot = PdfPageFormat.mm / 8;

  /// Printer dots per CODE128 module for [modules] in [space] points: 2
  /// (0.25 mm, like the printer's own barcodes), or 1 if 2 won't fit.
  /// Whole dots matter: at 1.9 dots a bar (a barcode squeezed to a fixed
  /// 38 mm) the driver rounds bars to 1 or 2 dots unevenly and scanners
  /// misread them.
  static int dotsPerModule(int modules, double space) =>
      modules * 2 * printerDot <= space ? 2 : 1;

  /// [x] points rounded to a whole printer dot.
  static double snap(double x) => (x / printerDot).roundToDouble() * printerDot;

  /// The width of [data]'s CODE128 barcode in [space] points: whole
  /// printer dots per module. Null if [data] can't be encoded.
  static double? barcodeWidthFor(String data, double space) {
    final int? m = EscPosBuilder.code128Bars(data)?.length;
    return m == null ? null : m * dotsPerModule(m, space) * printerDot;
  }
}
