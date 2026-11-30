import 'package:flutter/material.dart';
import 'package:shopkeeper/printing/receipt_data.dart';

/// On-screen preview of a receipt-shaped document such as the end-of-day
/// report, matching what the printers produce.
class ReceiptDataView extends StatelessWidget {
  const ReceiptDataView({super.key, required this.data});

  final ReceiptData data;

  Widget _row(ReceiptRow r, {double size = 12}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 1.5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            r.label,
            style: TextStyle(
              fontSize: size,
              fontWeight: r.bold ? FontWeight.w800 : FontWeight.w400,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          r.value,
          style: TextStyle(
            fontSize: size,
            fontWeight: r.bold ? FontWeight.w800 : FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );

  Widget _rule({bool solid = false}) => Divider(
    height: 12,
    thickness: solid ? 1.2 : 0.6,
    color: solid ? Colors.black87 : Colors.grey.shade400,
  );

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 340),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFDF9),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Colors.black87),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              data.storeName.toUpperCase(),
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
            ),
            for (final h in data.headerLines)
              Text(
                h,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
              ),
            _rule(),
            for (final m in data.meta) _row(m),
            _rule(),
            for (final t in data.totals) _row(t),
            _rule(solid: true),
            _row(data.grandTotal, size: 14),
            _rule(solid: true),
            for (final p in data.payment) _row(p),
            for (final s in data.sections) ...[
              _rule(),
              Text(
                s.title,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 12,
                ),
              ),
              for (final l in s.lines)
                Text(l, style: const TextStyle(fontSize: 11.5)),
            ],
            _rule(),
            for (final f in data.footerLines)
              Text(
                f,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10.5, color: Colors.grey.shade700),
              ),
          ],
        ),
      ),
    );
  }
}
