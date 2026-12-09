import 'dart:math';
import 'dart:typed_data';

import 'package:barcode/barcode.dart';
import 'package:flutter/foundation.dart';

import 'package:shopkeeper/printing/receipt_data.dart';

/// Paper roll width for thermal printers.
enum PaperWidth {
  mm58(32, 384),
  mm80(48, 576);

  const PaperWidth(this.columns, this.dots);

  /// Characters per line in the printer's normal font.
  final int columns;

  /// Dots across the print head at 203 dpi (48 mm / 72 mm printable).
  final int dots;
}

/// Small ESC/POS command builder. Works with the common Epson-compatible
/// thermal printers sold for shops (Bluetooth, network and USB).
///
/// Text is sent in code page 858 (Latin-1 + €), so £ and € print correctly;
/// characters the printer can't show are replaced with readable ASCII.
class EscPosBuilder {
  final BytesBuilder _out = BytesBuilder();

  static const int _esc = 0x1B;
  static const int _gs = 0x1D;

  /// Sent before every receipt and label: a known state on any printer.
  static const List<int> init = [
    _esc, 0x40, // initialise
    _fs, 0x2E, // Chinese (double-byte) mode off: many shop printers start
    // in it, and then "£" (0x9C) swallowed the next character, leaving
    // amounts blank or as stray symbols.
    _esc, 0x4D, 0, // font A (the 32 / 48 columns the layout assumes)
    _gs, 0x21, 0, // normal size
    _esc, 0x74, 19, // code page 858 (Latin-1 + €)
  ];

  static const int _fs = 0x1C;

  EscPosBuilder() {
    _out.add(init);
  }

  void alignLeft() => _out.add([_esc, 0x61, 0]);
  void alignCenter() => _out.add([_esc, 0x61, 1]);

  void bold(bool on) => _out.add([_esc, 0x45, on ? 1 : 0]);

  /// Double width and height (for the store name and the total).
  void large(bool on) => _out.add([_gs, 0x21, on ? 0x11 : 0x00]);

  void text(String line) {
    _out.add(encode(line));
    _out.addByte(0x0A);
  }

  void feed([int lines = 1]) => _out.add([_esc, 0x64, lines]);

  /// Dots per CODE128 module (0.25 mm at 203 dpi) and bar height.
  static const int moduleDots = 2;
  static const int barcodeHeightDots = 60;

  /// GS k 73 (CODE128) data in ONE code set: "{C" for an even number of
  /// digits only, otherwise "{B" (a literal "{" is sent as "{{").
  ///
  /// The ESC/POS spec allows switching sets inside the data ("{C" … "{B"),
  /// but shop printers such as the Goojprt PT-210 drop the switch symbol
  /// from the bars: `261209XFSQ004` scanned as `26120956382149161620`
  /// (the set-B letters read back as set-C digit pairs). One code set,
  /// chosen up front, is what every printer gets right.
  @visibleForTesting
  static List<int> code128Payload(String data) {
    if (data.isNotEmpty &&
        data.length.isEven &&
        data.codeUnits.every(_isDigit)) {
      return [
        0x7B, 0x43, // {C
        for (int j = 0; j < data.length; j += 2)
          int.parse(data.substring(j, j + 2)),
      ];
    }
    return [
      0x7B, 0x42, // {B
      for (final int c in encode(data)) ...(c == 0x7B ? [0x7B, 0x7B] : [c]),
    ];
  }

  /// Modules the printer draws for [payload]: start, one symbol per set-B
  /// character or set-C pair, check (11 modules each), stop (13).
  @visibleForTesting
  static int code128PayloadModules(List<int> payload) {
    int symbols = 0;
    for (int i = 2; i < payload.length; i++) {
      if (payload[i] == 0x7B) i++; // "{{" is one "{"
      symbols++;
    }
    return (symbols + 2) * 11 + 13;
  }

  /// Set B holds printable ASCII only.
  static bool _nativeOk(List<int> payload) =>
      payload[1] == 0x43 || payload.skip(2).every((c) => c >= 0x20 && c < 0x7F);

  /// How [data] prints on a head [maxDots] wide: with the printer's own
  /// CODE128 (one code set) when that fits, else as an image of the bars
  /// drawn by the same encoder as the PDF, web and on-screen barcodes
  /// (which packs digits two to a bar, so `P-` codes fit 58 mm).
  /// [dots] is the barcode's printed width; 0 when it can't be drawn.
  @visibleForTesting
  static ({bool native, int dots}) barcodePlan(String data, int maxDots) {
    final List<int> payload = code128Payload(data);
    final int nativeDots = code128PayloadModules(payload) * moduleDots;
    if (_nativeOk(payload) && payload.length <= 255 && nativeDots <= maxDots) {
      return (native: true, dots: nativeDots);
    }
    final List<bool>? bars = code128Bars(data);
    if (bars == null) return (native: false, dots: 0);
    final int per = (maxDots ~/ bars.length).clamp(1, moduleDots);
    return (native: false, dots: bars.length * per);
  }

  /// The CODE128 modules of [data] (true = black), from the barcode
  /// package's shortest encoding; null if [data] can't be encoded.
  @visibleForTesting
  static List<bool>? code128Bars(String data) {
    try {
      final List<BarcodeBar> runs = Barcode.code128()
          .make(data, width: 1, height: 1, drawText: false)
          .whereType<BarcodeBar>()
          .toList();
      if (runs.isEmpty) return null;
      // The narrowest run is one module wide (the stop pattern has one).
      final int m = (1 / runs.map((r) => r.width).reduce(min)).round();
      final List<bool> out = List<bool>.filled(m, false);
      for (final BarcodeBar r in runs.where((r) => r.black)) {
        final int from = (r.left * m).round();
        final int to = ((r.left + r.width) * m).round();
        for (int i = from; i < to && i < m; i++) {
          out[i] = true;
        }
      }
      return out;
    } on BarcodeException {
      return null;
    }
  }

  static bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

  /// A CODE128 barcode with its text below, for a head [maxDots] wide
  /// (384 on 58 mm, 576 on 80 mm). See [barcodePlan].
  void barcode128(String data, {int maxDots = 384}) {
    if (data.isEmpty) return;
    final ({bool native, int dots}) plan = barcodePlan(data, maxDots);
    if (plan.native) {
      final List<int> payload = code128Payload(data);
      _out.add([_gs, 0x68, barcodeHeightDots]); // height
      _out.add([_gs, 0x77, moduleDots]); // module width
      _out.add([_gs, 0x48, 2]); // text below
      _out.add([_gs, 0x6B, 73, payload.length, ...payload]);
      _out.addByte(0x0A);
      return;
    }
    final List<bool>? bars = code128Bars(data);
    if (bars != null) _out.add(rasterBarcode(bars, maxDots));
    text(data); // the number under the bars
  }

  /// GS v 0: [bars] as an image the full head wide, centred, each module
  /// [moduleDots] dots (fewer only if it would not fit).
  @visibleForTesting
  static Uint8List rasterBarcode(List<bool> bars, int maxDots) {
    final int per = (maxDots ~/ bars.length).clamp(1, moduleDots);
    final int widthBytes = (maxDots + 7) ~/ 8;
    final Uint8List row = Uint8List(widthBytes);
    final int left = (widthBytes * 8 - bars.length * per) ~/ 2;
    for (int i = 0; i < bars.length; i++) {
      if (!bars[i]) continue;
      for (int d = 0; d < per; d++) {
        final int x = left + i * per + d;
        row[x >> 3] |= 0x80 >> (x & 7);
      }
    }
    final BytesBuilder b = BytesBuilder()
      ..add([
        _gs, 0x76, 0x30, 0, // GS v 0, normal size
        widthBytes & 0xFF, widthBytes >> 8,
        barcodeHeightDots & 0xFF, barcodeHeightDots >> 8,
      ]);
    for (int y = 0; y < barcodeHeightDots; y++) {
      b.add(row);
    }
    return b.toBytes();
  }

  /// Feed and partial cut (ignored by printers without a cutter).
  void cut() {
    feed(3);
    _out.add([_gs, 0x56, 0x42, 0x00]);
  }

  Uint8List build() => _out.toBytes();

  static const Map<int, int> _cp858 = {
    0x00A3: 0x9C, // £
    0x20AC: 0xD5, // €
    0x00E9: 0x82, // é
    0x00E8: 0x8A, // è
    0x00E0: 0x85, // à
    0x00E7: 0x87, // ç
    0x00FC: 0x81, // ü
    0x00F6: 0x94, // ö
    0x00E4: 0x84, // ä
  };

  static const Map<String, String> _ascii = {
    '৳': 'Tk',
    '–': '-',
    '—': '-',
    '’': "'",
    '‘': "'",
    '“': '"',
    '”': '"',
    '•': '*',
    '→': '->',
    '…': '...',
  };

  static List<int> encode(String input) {
    final List<int> bytes = [];
    for (final int rune in input.runes) {
      if (rune >= 0x20 && rune < 0x7F) {
        bytes.add(rune);
      } else if (_cp858.containsKey(rune)) {
        bytes.add(_cp858[rune]!);
      } else {
        final String replacement = _ascii[String.fromCharCode(rune)] ?? '?';
        bytes.addAll(replacement.codeUnits);
      }
    }
    return bytes;
  }
}

/// Lays text out in fixed-width columns for a thermal printer.
class ReceiptTextLayout {
  ReceiptTextLayout(this.width);
  final int width;

  /// Display width of [s] on the printer (multi-byte replacements count).
  int _len(String s) => EscPosBuilder.encode(s).length;

  /// Splits [text] into lines no wider than [max], breaking on spaces.
  List<String> wrap(String text, [int? max]) {
    final int limit = max ?? width;
    final List<String> lines = [];
    String current = '';
    for (final String word in text.split(RegExp(r'\s+'))) {
      if (word.isEmpty) continue;
      String w = word;
      while (_len(w) > limit) {
        if (current.isNotEmpty) {
          lines.add(current);
          current = '';
        }
        lines.add(w.substring(0, limit));
        w = w.substring(limit);
      }
      final String candidate = current.isEmpty ? w : '$current $w';
      if (_len(candidate) <= limit) {
        current = candidate;
      } else {
        lines.add(current);
        current = w;
      }
    }
    if (current.isNotEmpty) lines.add(current);
    return lines.isEmpty ? [''] : lines;
  }

  /// "Label .......... value" on one line; long labels wrap above the value.
  List<String> row(String label, String value) {
    final int valueLen = _len(value);
    final int room = width - valueLen - 1;
    if (room < 4) return [...wrap(label), value.padLeft(width)];
    final List<String> labelLines = wrap(label, room);
    final String last = labelLines.removeLast();
    final int gap = width - _len(last) - valueLen;
    return [...labelLines, '$last${' ' * gap}$value'];
  }

  /// Item line: name, quantity column and total column.
  List<String> item(String name, String qty, String total) {
    const int qtyCol = 4;
    final int totalCol = total.length + 1 < 10 ? 10 : total.length + 1;
    final int nameCol = width - qtyCol - totalCol;
    final List<String> nameLines = wrap(name, nameCol);
    final String first = nameLines.first;
    final String line =
        first.padRight(nameCol + (first.length - _len(first))) +
        qty.padLeft(qtyCol) +
        total.padLeft(totalCol);
    return [line, ...nameLines.skip(1)];
  }

  String rule([String char = '-']) => char * width;
}

/// Builds the ESC/POS bytes for a whole receipt.
Uint8List buildEscPosReceipt(ReceiptData r, PaperWidth paper) {
  final EscPosBuilder p = EscPosBuilder();
  final ReceiptTextLayout t = ReceiptTextLayout(paper.columns);
  final ReceiptTextLayout big = ReceiptTextLayout(paper.columns ~/ 2);

  p.alignCenter();
  p.bold(true);
  p.large(true);
  for (final String l in big.wrap(r.storeName.toUpperCase())) {
    p.text(l);
  }
  p.large(false);
  p.bold(false);
  for (final String h in r.headerLines) {
    for (final String l in t.wrap(h)) {
      p.text(l);
    }
  }
  if (r.seal != null) {
    p.feed();
    p.bold(true);
    p.large(true);
    p.text('** ${r.seal} **');
    p.large(false);
    p.bold(false);
  }

  p.alignLeft();
  p.text(t.rule());
  for (final ReceiptRow m in r.meta) {
    t.row(m.label, m.value).forEach(p.text);
  }
  p.text(t.rule());
  if (r.items.isNotEmpty) {
    p.bold(true);
    t.item('ITEM', 'QTY', 'TOTAL').forEach(p.text);
    p.bold(false);
    p.text(t.rule());
  }
  for (final ReceiptItem it in r.items) {
    t.item(it.name, '${it.quantity}', it.total).forEach(p.text);
    for (final ReceiptRow n in it.notes) {
      (n.value.isEmpty ? t.wrap(n.label) : t.row(n.label, n.value)).forEach(
        p.text,
      );
    }
  }
  if (r.appliedDiscounts.isNotEmpty) {
    p.text(t.rule());
    for (final ReceiptRow d in r.appliedDiscounts) {
      t.row(d.label, d.value).forEach(p.text);
    }
  }
  p.text(t.rule());
  for (final ReceiptRow row in r.totals) {
    t.row(row.label, row.value).forEach(p.text);
  }
  p.text(t.rule('='));
  p.bold(true);
  t.row(r.grandTotal.label, r.grandTotal.value).forEach(p.text);
  p.bold(false);
  p.text(t.rule('='));
  for (final ReceiptRow row in r.payment) {
    t.row(row.label, row.value).forEach(p.text);
  }

  for (final ReceiptSection s in r.sections) {
    p.text(t.rule());
    p.bold(true);
    (s.subtitle.isEmpty ? t.wrap(s.title) : t.row(s.title, s.subtitle)).forEach(
      p.text,
    );
    p.bold(false);
    for (final ReceiptRow row in s.rows) {
      if (row.bold) p.bold(true);
      (row.value.isEmpty ? t.wrap(row.label) : t.row(row.label, row.value))
          .forEach(p.text);
      if (row.bold) p.bold(false);
    }
  }

  p.text(t.rule());
  p.alignCenter();
  for (final String f in r.footerLines) {
    t.wrap(f).forEach(p.text);
  }
  if (r.barcode.isNotEmpty) {
    p.feed();
    p.barcode128(r.barcode, maxDots: paper.dots);
  }
  p.cut();
  return p.build();
}
