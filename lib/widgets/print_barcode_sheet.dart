import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/members/member_card_view.dart';
import 'package:shopkeeper/printing/barcode_label.dart';
import 'package:shopkeeper/printing/receipt_printer.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// Prints labels for [label]. Replaceable in tests.
typedef LabelPrinter = Future<PrintResult> Function(
  BarcodeLabel label,
  int copies,
);

/// Opens "Print barcode" for an item: a preview of the barcode and how many
/// labels to print (1 by default).
Future<void> showPrintBarcodeSheet(
  BuildContext context, {
  required String name,
  required String barcode,
  String caption = '',
  MemberCardInfo? card,
  LabelPrinter? printer,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => PrintBarcodeSheet(
      label: BarcodeLabel(
        name: name,
        barcode: barcode,
        caption: caption,
        card: card,
      ),
      printer: printer,
    ),
  );
}

class PrintBarcodeSheet extends StatefulWidget {
  const PrintBarcodeSheet({super.key, required this.label, this.printer});

  final BarcodeLabel label;
  final LabelPrinter? printer;

  @override
  State<PrintBarcodeSheet> createState() => _PrintBarcodeSheetState();
}

class _PrintBarcodeSheetState extends State<PrintBarcodeSheet> {
  final TextEditingController _count = TextEditingController(text: '1');
  bool _busy = false;

  int get _copies => BarcodeLabel.copiesFrom(_count.text);

  @override
  void dispose() {
    _count.dispose();
    super.dispose();
  }

  void _step(int by) {
    final int next = (_copies + by).clamp(1, BarcodeLabel.maxCopies);
    setState(() => _count.text = '$next');
  }

  Future<void> _print() async {
    setState(() => _busy = true);
    final LabelPrinter print =
        widget.printer ??
        (label, copies) =>
            ReceiptPrinter.instance.printLabels(label, copies: copies);
    final PrintResult result = await print(widget.label, _copies);
    if (!mounted) return;
    setState(() => _busy = false);
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    if (result.success) Navigator.of(context).pop();
    messenger?.showSnackBar(SnackBar(content: Text(result.message)));
  }

  Future<void> _share() async {
    try {
      await ReceiptPrinter.instance.shareLabelsPdf(
        widget.label,
        copies: _copies,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('Could not make the PDF: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final double bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final bool hasCode = widget.label.barcode.trim().isNotEmpty;
    final MemberCardInfo? card = widget.label.card;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, bottomInset + 16),
      child: Column(
        key: const Key('print-barcode-sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            card != null ? 'Membership card' : 'Print barcode',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          if (card != null)
            MemberCardView(card: card)
          else
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.border),
              ),
              child: Column(
                children: [
                  Text(
                    widget.label.name,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.black,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (widget.label.caption.isNotEmpty)
                    Text(
                      widget.label.caption,
                      style: const TextStyle(color: Colors.black87),
                    ),
                  const SizedBox(height: 6),
                  if (hasCode)
                    BarcodeWidget(
                      barcode: Barcode.code128(),
                      data: widget.label.barcode,
                      height: 70,
                      style: const TextStyle(color: Colors.black, fontSize: 12),
                      errorBuilder: (context, error) => Text(
                        'This barcode can\'t be printed: $error',
                        style: const TextStyle(color: Colors.red),
                      ),
                    )
                  else
                    const Text(
                      'This item has no barcode.',
                      style: TextStyle(color: Colors.red),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  card != null ? 'Number of cards' : 'Number of labels',
                ),
              ),
              IconButton(
                key: const Key('print-count-minus'),
                onPressed: () => _step(-1),
                icon: const Icon(Icons.remove_circle_outline),
              ),
              SizedBox(
                width: 64,
                child: TextField(
                  key: const Key('print-count'),
                  controller: _count,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (_) => setState(() {}),
                ),
              ),
              IconButton(
                key: const Key('print-count-plus'),
                onPressed: () => _step(1),
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: hasCode && !_busy ? _share : null,
                  icon: const Icon(Icons.picture_as_pdf_rounded),
                  label: const Text('Save PDF'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  key: const Key('print-barcode-confirm'),
                  onPressed: hasCode && !_busy ? _print : null,
                  icon: const Icon(Icons.print_rounded),
                  label: Text('Print $_copies'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
