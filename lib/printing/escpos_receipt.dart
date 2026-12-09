import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'package:shopkeeper/printing/receipt_data.dart';

/// Paper roll width for thermal printers.
enum PaperWidth {
  mm58(32),
  mm80(48);

  const PaperWidth(this.columns);

  /// Characters per line in the printer's normal font.
  final int columns;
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

  /// CODE128 data for GS k 73, with code-set selectors ("{B" text, "{C"
  /// two digits per symbol). Every run of digits worth packing goes in set
  /// C: 4+ digits at the start or end, 6+ in the middle (where switching in
  /// and out costs two symbols); an odd run leaves one digit in set B.
  /// That roughly halves the width of numbers, so receipt barcodes like
  /// `0912261405K7Q20003`, product codes like `P-26120914053207` and
  /// `d-`/`m-` codes all fit a 58 mm head (384 dots) at a scannable module
  /// width.
  @visibleForTesting
  static List<int> code128Payload(String data) {
    final int n = data.length;
    // Set C ranges [from, to), each an even number of digits.
    final List<(int, int)> packed = [];
    int i = 0;
    while (i < n) {
      if (!_isDigit(data.codeUnitAt(i))) {
        i++;
        continue;
      }
      final int s = i;
      while (i < n && _isDigit(data.codeUnitAt(i))) {
        i++;
      }
      final int e = i;
      final bool atStart = s == 0, atEnd = e == n;
      if (e - s < (atStart || atEnd ? 4 : 6)) continue;
      if ((e - s).isOdd) {
        // Keep the odd digit in set B next to the text it sits beside.
        packed.add(atStart && !atEnd ? (s, e - 1) : (s + 1, e));
      } else {
        packed.add((s, e));
      }
    }
    final List<int> out = [];
    int at = 0;
    void text(int to) {
      if (to <= at) return;
      out
        ..addAll([0x7B, 0x42]) // {B
        ..addAll(encode(data.substring(at, to)));
      at = to;
    }

    for (final (int from, int to) in packed) {
      text(from);
      out.addAll([0x7B, 0x43]); // {C
      for (int j = from; j < to; j += 2) {
        out.add(int.parse(data.substring(j, j + 2)));
      }
      at = to;
    }
    text(n);
    return out;
  }

  static bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

  /// A CODE128 barcode, centred by the caller, with its text below.
  void barcode128(String data) {
    if (data.isEmpty) return;
    final List<int> payload = code128Payload(data);
    if (payload.length > 250) return;
    _out.add([_gs, 0x68, 60]); // height
    _out.add([_gs, 0x77, 2]); // module width
    _out.add([_gs, 0x48, 2]); // text below
    // GS k m=73 (CODE128), length, data (with its code set selectors).
    _out.add([_gs, 0x6B, 73, payload.length, ...payload]);
    _out.addByte(0x0A);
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
    p.barcode128(r.barcode);
  }
  p.cut();
  return p.build();
}
