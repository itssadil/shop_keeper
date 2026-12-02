import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:shopkeeper/printing/receipt_data.dart';

/// The receipt as shown on screen: the same [ReceiptData], in the same
/// order, as the PDF and the thermal printout.
class ReceiptView extends StatelessWidget {
  const ReceiptView({super.key, required this.data});

  final ReceiptData data;

  static Color _toneColor(ReceiptTone tone) => switch (tone) {
    ReceiptTone.normal => Colors.black87,
    ReceiptTone.muted => Colors.grey.shade600,
    ReceiptTone.discount => Colors.green.shade700,
    ReceiptTone.free => const Color(0xFF1E3A8A),
    ReceiptTone.refund => Colors.red.shade700,
  };

  static const List<FontFeature> _digits = [FontFeature.tabularFigures()];

  Widget _row(ReceiptRow r, {double size = 12}) {
    final Color color = _toneColor(r.tone);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      // Label on the left, value hugging the right edge (spaceBetween).
      // Both are loose Flexibles, so a long value (e.g. the member line)
      // wraps within its share instead of overflowing. No LayoutBuilder:
      // receipts are also shown inside dialogs, which measure intrinsic
      // sizes.
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            flex: r.value.isEmpty ? 1 : 3,
            child: Text(
              r.label,
              style: TextStyle(
                fontSize: size,
                color: color,
                fontWeight: r.bold ? FontWeight.w900 : FontWeight.w500,
              ),
            ),
          ),
          if (r.value.isNotEmpty) ...[
            const SizedBox(width: 8),
            Flexible(
              flex: 2,
              child: Text(
                r.value,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: size,
                  color: color,
                  fontWeight: r.bold ? FontWeight.w900 : FontWeight.w700,
                  fontFeatures: _digits,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _rule({bool solid = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: solid
        ? Container(height: 1.4, color: Colors.black87)
        // A painter, not a LayoutBuilder, so the receipt also works inside
        // dialogs that measure their content's intrinsic size.
        : CustomPaint(
            size: const Size(double.infinity, 1),
            painter: _DashedLine(Colors.grey.shade400),
          ),
  );

  Widget _columns(String a, String b, String c, {bool header = false}) {
    final TextStyle style = TextStyle(
      fontSize: header ? 10 : 12,
      fontWeight: header ? FontWeight.w900 : FontWeight.w600,
      color: header ? Colors.grey.shade700 : Colors.black87,
      letterSpacing: header ? 0.5 : null,
      fontFeatures: _digits,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: 5, child: Text(a, style: style)),
        Expanded(
          flex: 2,
          child: Text(b, textAlign: TextAlign.center, style: style),
        ),
        Expanded(
          flex: 3,
          child: Text(
            c,
            textAlign: TextAlign.right,
            style: header ? style : style.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _section(ReceiptSection s) {
    final Color color = s.tone == ReceiptTone.refund
        ? Colors.red.shade700
        : Colors.black87;
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: s.tone == ReceiptTone.refund
            ? Colors.red.withValues(alpha: 0.03)
            : Colors.grey.shade50,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: s.tone == ReceiptTone.refund
              ? Colors.red.shade200
              : Colors.grey.shade300,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  s.title,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                    color: color,
                  ),
                ),
              ),
              if (s.subtitle.isNotEmpty)
                Text(
                  s.subtitle,
                  style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (final ReceiptRow r in s.rows) _row(r, size: 10.5),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          decoration: BoxDecoration(
            color: const Color(0xFFFFFDF9),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: Colors.grey.shade300),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: Colors.black87),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  data.storeName.toUpperCase(),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 15,
                    letterSpacing: 0.7,
                    color: Colors.black,
                  ),
                ),
                for (final String h in data.headerLines)
                  Text(
                    h,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                  ),
                if (data.seal != null)
                  Align(
                    child: Container(
                      margin: const EdgeInsets.only(top: 6, bottom: 2),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: Colors.red.shade700,
                          width: 1.8,
                        ),
                      ),
                      child: Text(
                        data.seal!,
                        style: TextStyle(
                          color: Colors.red.shade700,
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                  ),
                _rule(),
                for (final ReceiptRow m in data.meta) _row(m),
                _rule(),
                if (data.items.isNotEmpty) ...[
                  _columns('ITEM', 'QTY', 'TOTAL', header: true),
                  _rule(),
                ],
                for (final ReceiptItem it in data.items)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2.5),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _columns(it.name, '${it.quantity}', it.total),
                        for (final ReceiptRow n in it.notes)
                          _row(n, size: 10.5),
                      ],
                    ),
                  ),
                if (data.appliedDiscounts.isNotEmpty) ...[
                  _rule(),
                  for (final ReceiptRow d in data.appliedDiscounts) _row(d),
                ],
                _rule(),
                for (final ReceiptRow t in data.totals) _row(t),
                _rule(solid: true),
                _row(data.grandTotal, size: 15),
                _rule(solid: true),
                for (final ReceiptRow p in data.payment) _row(p),
                for (final ReceiptSection s in data.sections) _section(s),
                _rule(),
                for (final String f in data.footerLines)
                  Text(
                    f,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: Colors.grey.shade700,
                    ),
                  ),
                if (data.barcode.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: BarcodeWidget(
                      barcode: Barcode.code128(),
                      data: data.barcode,
                      height: 52,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.black,
                        letterSpacing: 1.4,
                      ),
                      errorBuilder: (_, _) => Center(
                        child: Text('Invalid barcode: ${data.barcode}'),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedLine extends CustomPainter {
  const _DashedLine(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const double dash = 4, gap = 3;
    final Paint paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (double x = 0; x < size.width; x += dash + gap) {
      canvas.drawLine(Offset(x, 0.5), Offset(x + dash, 0.5), paint);
    }
  }

  @override
  bool shouldRepaint(_DashedLine old) => old.color != color;
}
