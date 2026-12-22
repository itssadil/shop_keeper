import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:shopkeeper/payments/payment_methods.dart';

/// A payment method's QR code, drawn black on white with a quiet zone so a
/// phone can scan it from a screen in light and dark mode.
class PaymentQrCode extends StatelessWidget {
  const PaymentQrCode({super.key, required this.data, this.size = 200});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('payment-qr'),
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.06),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(size * 0.06),
      ),
      child: BarcodeWidget(
        barcode: Barcode.qrCode(),
        data: data,
        color: Colors.black,
        backgroundColor: Colors.white,
        drawText: false,
        errorBuilder: (context, error) => Center(
          child: Text(
            'This QR code text can\'t be drawn.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.red.shade800, fontSize: 12),
          ),
        ),
      ),
    );
  }
}

/// Profile → Payment methods → a method → Payment QR code: the text or link
/// the store's QR holds (as printed by bKash, the bank or the wallet). It is
/// shown on the customer display while the cashier has this method chosen.
Future<void> editPaymentQr(BuildContext context, PaymentMethod method) async {
  final String? result = await showDialog<String>(
    context: context,
    builder: (_) => _PaymentQrDialog(method: method),
  );
  if (result == null || !context.mounted) return;
  try {
    PaymentMethods.setQr(method.id, result);
  } on PaymentMethodException catch (e) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(e.message)));
  }
}

/// Owns its text field, so the field lives until the dialog has closed.
class _PaymentQrDialog extends StatefulWidget {
  const _PaymentQrDialog({required this.method});

  final PaymentMethod method;

  @override
  State<_PaymentQrDialog> createState() => _PaymentQrDialogState();
}

class _PaymentQrDialogState extends State<_PaymentQrDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.method.qr,
  );
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String text = _ctrl.text.trim();
    return AlertDialog(
      title: Text('${widget.method.name} QR code'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Paste the link or text from your payment QR code (scan your '
                'printed QR with a phone to see it). Customers see it on the '
                'customer display while this method is chosen at checkout.',
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('payment-qr-text'),
                controller: _ctrl,
                autofocus: true,
                minLines: 1,
                maxLines: 4,
                maxLength: PaymentMethod.maxQrLength,
                decoration: InputDecoration(
                  labelText: 'QR code text or link',
                  errorText: _error,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() => _error = null),
              ),
              if (text.isNotEmpty) ...[
                const SizedBox(height: 8),
                Center(child: PaymentQrCode(data: text, size: 160)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (widget.method.hasQr)
          TextButton(
            key: const ValueKey('payment-qr-remove'),
            onPressed: () => Navigator.pop(context, ''),
            child: const Text('Remove'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: const ValueKey('payment-qr-save'),
          onPressed: () {
            if (_ctrl.text.trim().isEmpty) {
              setState(() => _error = 'Paste the QR code\'s text or link.');
              return;
            }
            Navigator.pop(context, _ctrl.text);
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
