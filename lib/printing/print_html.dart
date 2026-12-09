import 'dart:convert';

import 'package:barcode/barcode.dart';
import 'package:shopkeeper/printing/barcode_label.dart';
import 'package:shopkeeper/printing/escpos_receipt.dart';
import 'package:shopkeeper/printing/receipt_data.dart';

/// Receipts and barcode labels as a printable HTML page, for the web app.
///
/// The browser lays out and previews HTML reliably (a PDF in a hidden
/// iframe often came out as a blank print preview in Chrome), and it can
/// size the column to the printer's paper with CSS:
///
/// - on a roll ([PaperWidth] 58 / 80 mm, e.g. "POS-58, 58 x 210 mm"), the
///   column sits in the strip that every head can print (5–48 mm on 58 mm
///   paper, 4–72 mm on 80 mm), whether the driver's printable area starts
///   at the left edge (Goojprt PT-210) or is centred;
/// - on A4/Letter it prints at real size, centred.
class PrintHtml {
  PrintHtml._();

  /// Column edges on a roll, in mm from the paper's left edge.
  static (double, double) rollColumnMm(PaperWidth paper) =>
      paper == PaperWidth.mm58 ? (5.5, 47.5) : (4.5, 71.5);

  /// Column width on A4/Letter (the roll's printable width).
  static double sheetColumnMm(PaperWidth paper) =>
      paper == PaperWidth.mm58 ? 48 : 72;

  static String esc(String s) =>
      const HtmlEscape(HtmlEscapeMode.element).convert(s);

  /// The page's CSS for [paper]. Print media queries use the page's width,
  /// so one stylesheet fits rolls and sheets alike.
  static String css(PaperWidth paper) {
    final (double lo, double hi) = rollColumnMm(paper);
    final double sheet = sheetColumnMm(paper);
    final double base = paper == PaperWidth.mm58 ? 7.5 : 8.5;
    return '''
@page { margin: 0; }
* { box-sizing: border-box; }
html, body { margin: 0; padding: 0; background: #fff; color: #000; }
body {
  font-family: Arial, Helvetica, sans-serif;
  font-size: ${base}pt;
  line-height: 1.25;
  -webkit-print-color-adjust: exact;
  print-color-adjust: exact;
}
.col { margin: 3mm 0 6mm ${lo}mm; width: ${hi - lo}mm; }
@media print and (min-width: 100mm) {
  .col { margin: 12mm auto; width: ${sheet}mm; }
}
@media screen { .col { margin: 6mm auto; width: ${sheet}mm; } }
.c { text-align: center; }
.b { font-weight: bold; }
.store { font-size: ${base + 4}pt; font-weight: bold; text-align: center; }
.small { font-size: ${base - 1}pt; }
.muted { color: #000; }
.row { display: flex; justify-content: space-between; gap: 1.5mm; }
.row > span:first-child { flex: 1 1 auto; min-width: 0; overflow-wrap: anywhere; }
.row > span:last-child { flex: 0 0 auto; text-align: right; white-space: nowrap; }
.items .row > span.q { flex: 0 0 7mm; text-align: center; }
.items .row > span:first-child { font-weight: bold; }
.rule { border-top: 0.3mm solid #000; margin: 1mm 0; }
.rule.solid { border-top: 0.5mm solid #000; }
.total { font-size: ${base + 2}pt; font-weight: bold; }
.seal { border: 0.4mm solid #000; color: #000; font-weight: bold;
  text-align: center; margin: 1mm 0; font-size: ${base + 3}pt; }
.copy + .copy { break-before: page; page-break-before: always; }
.code { margin-top: 2mm; text-align: center; }
.code svg { display: block; max-width: 100%; shape-rendering: crispEdges; }
@media screen { .code svg { margin-left: auto !important; margin-right: auto; } }
@media print and (min-width: 100mm) {
  .code svg { margin-left: auto !important; margin-right: auto; }
}
.label { break-inside: avoid; page-break-inside: avoid; text-align: center;
  padding: 2mm 0 4mm; }
.label .name { font-weight: bold; font-size: 10pt; }
.card { break-inside: avoid; page-break-inside: avoid; margin: 0 0 6mm; }
.card img { display: block; width: 85.6mm; max-width: 100%; height: auto; }
''';
  }

  /// [copies] of [body], each starting on its own page.
  static String _page(
    String title,
    PaperWidth paper,
    String body, {
    int copies = 1,
  }) =>
      '<!DOCTYPE html><html><head><meta charset="utf-8">'
      '<title>${esc(title)}</title><style>${css(paper)}</style></head>'
      '<body>${'<div class="col copy">$body</div>' * copies.clamp(1, 5)}'
      '</body></html>';

  static String _tone(ReceiptTone t) => switch (t) {
    ReceiptTone.normal => '',
    ReceiptTone.muted => ' muted',
    ReceiptTone.discount => ' discount',
    ReceiptTone.free => ' free',
    ReceiptTone.refund => ' refund',
  };

  static String _row(ReceiptRow r, {String extra = ''}) =>
      '<div class="row${r.bold ? ' b' : ''}${_tone(r.tone)}$extra">'
      '<span>${esc(r.label)}</span>'
      '${r.value.isEmpty ? '' : '<span>${esc(r.value)}</span>'}</div>';

  static const String _rule = '<div class="rule"></div>';
  static const String _solid = '<div class="rule solid"></div>';

  /// One dot of a thermal head (8 a millimetre, 203 dpi), in mm.
  static const double dotMm = 1 / 8;

  /// A CODE128 barcode as inline SVG with its number under it, drawn in
  /// printer dots: every bar a whole number of dots (2 a module, or 1 if
  /// 2 won't fit the roll column) and its left edge on a whole dot of the
  /// column, so the printer driver never rounds bars unevenly. A barcode
  /// squeezed to a fixed 36 mm (1.9 dots a bar) misread on a PT-210.
  static String barcodeSvg(String data, PaperWidth paper) {
    if (data.trim().isEmpty) return '';
    final List<bool>? bars = EscPosBuilder.code128Bars(data);
    if (bars == null) return '<div class="c">${esc(data)}</div>';
    final (double lo, double hi) = rollColumnMm(paper);
    final int columnDots = ((hi - lo) / dotMm).round();
    final int per = bars.length * 2 <= columnDots ? 2 : 1;
    final int w = bars.length * per;
    const int barDots = 112, fontDots = 24, gapDots = 4; // 14 mm bars
    const int h = barDots + gapDots + fontDots;
    final int left = ((columnDots - w) ~/ 2).clamp(0, columnDots);
    final String svg = Barcode.code128().toSvg(
      data,
      width: w.toDouble(),
      height: h.toDouble(),
      fontHeight: fontDots.toDouble(),
      textPadding: gapDots.toDouble(),
    );
    // Sized in mm to the same whole dots, placed on a whole dot.
    return svg.replaceFirst(
      ' xmlns=',
      ' style="width: ${_mm(w)}mm; height: ${_mm(h)}mm; '
          'margin-left: ${_mm(left)}mm" xmlns=',
    );
  }

  static String _mm(int dots) =>
      (dots * dotMm).toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

  /// The whole receipt (same content as the PDF and the thermal print).
  static String receipt(ReceiptData r, PaperWidth paper, {int copies = 1}) {
    final StringBuffer b = StringBuffer()
      ..write('<div class="store">${esc(r.storeName.toUpperCase())}</div>');
    for (final String h in r.headerLines) {
      b.write('<div class="c small">${esc(h)}</div>');
    }
    if (r.seal != null) b.write('<div class="seal">${esc(r.seal!)}</div>');
    b.write(_rule);
    for (final ReceiptRow m in r.meta) {
      b.write(_row(m));
    }
    b.write(_rule);
    if (r.items.isNotEmpty) {
      b
        ..write('<div class="items">')
        ..write(
          '<div class="row b"><span>ITEM</span><span class="q">QTY</span>'
          '<span>TOTAL</span></div>',
        )
        ..write(_rule);
      for (final ReceiptItem it in r.items) {
        b.write(
          '<div class="row"><span>${esc(it.name)}</span>'
          '<span class="q">${it.quantity}</span>'
          '<span class="b">${esc(it.total)}</span></div>',
        );
        for (final ReceiptRow n in it.notes) {
          b.write(_row(n, extra: ' small'));
        }
      }
      b.write('</div>');
    }
    if (r.appliedDiscounts.isNotEmpty) {
      b.write(_rule);
      r.appliedDiscounts.map(_row).forEach(b.write);
    }
    b.write(_rule);
    r.totals.map(_row).forEach(b.write);
    b
      ..write(_solid)
      ..write(_row(r.grandTotal, extra: ' total'))
      ..write(_solid);
    r.payment.map(_row).forEach(b.write);
    for (final ReceiptSection s in r.sections) {
      b
        ..write(_rule)
        ..write(
          '<div class="row b${_tone(s.tone)}"><span>${esc(s.title)}</span>'
          '${s.subtitle.isEmpty ? '' : '<span class="small muted">${esc(s.subtitle)}</span>'}'
          '</div>',
        );
      for (final ReceiptRow l in s.rows) {
        b.write(_row(l, extra: ' small'));
      }
    }
    b.write(_rule);
    for (final String f in r.footerLines) {
      b.write('<div class="c">${esc(f)}</div>');
    }
    if (r.barcode.isNotEmpty) {
      b.write('<div class="code">${barcodeSvg(r.barcode, paper)}</div>');
    }
    return _page('Receipt', paper, b.toString(), copies: copies);
  }

  /// [copies] plain barcode labels: name, then the barcode with its number.
  static String labels(BarcodeLabel label, int copies, PaperWidth paper) {
    final String one =
        '<div class="label"><div class="name">${esc(label.name)}</div>'
        '<div class="code">${barcodeSvg(label.barcode, paper)}</div></div>';
    final int n = copies.clamp(1, BarcodeLabel.maxCopies);
    return _page('Barcode ${label.barcode}', paper, one * n);
  }

  /// Pages already drawn as PNG images (membership cards), one per copy.
  static String images(
    String title,
    List<String> pngDataUrls,
    PaperWidth paper,
  ) => _page(
    title,
    paper,
    pngDataUrls
        .map((u) => '<div class="card"><img src="$u" alt=""></div>')
        .join(),
  );
}
