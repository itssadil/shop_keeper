import 'package:flutter/material.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/printing/receipt_printer.dart';
import 'package:shopkeeper/widgets/receipt_view.dart';

/// A sale's receipt with Print and Save/share PDF buttons.
///
/// The receipt is built once as [ReceiptData] and the very same object is
/// shown, printed and turned into the PDF, so all three always match.
class PrintReceiptWidget extends StatelessWidget {
  const PrintReceiptWidget({
    super.key,
    required this.sale,
    this.buttonLabel = 'Print Receipt',
    this.buttonIcon = Icons.print,
    this.paymentMethod = 'Cash',
    this.amountTendered,
  });

  final Map<String, dynamic> sale;
  final String buttonLabel;
  final IconData buttonIcon;
  final String paymentMethod;
  final double? amountTendered;

  ReceiptData get _data => ReceiptData.fromSale(
    sale,
    amountTendered: amountTendered,
    fallbackPaymentMethod: paymentMethod,
  );

  String get _name => sale['receiptNumber']?.toString() ?? 'receipt';

  Future<void> _print(BuildContext context, ReceiptData data) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final PrintResult result = await ReceiptPrinter.instance.printReceipt(
      data,
      jobName: _name,
    );
    messenger.showSnackBar(
      SnackBar(
        content: Text(result.message),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _sharePdf(BuildContext context, ReceiptData data) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      await ReceiptPrinter.instance.sharePdf(data, fileName: 'receipt-$_name');
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not create the PDF: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ReceiptData data = _data;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ReceiptView(data: data),
        const SizedBox(height: 10),
        ElevatedButton.icon(
          onPressed: () => _print(context, data),
          icon: Icon(buttonIcon, size: 18),
          label: Text(buttonLabel),
        ),
        TextButton.icon(
          onPressed: () => _sharePdf(context, data),
          icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
          label: const Text('Save / share PDF'),
        ),
      ],
    );
  }
}
