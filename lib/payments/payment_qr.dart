import 'package:barcode_widget/barcode_widget.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/products/drive_images.dart';
import 'package:shopkeeper/products/product_image_file.dart';
import 'package:shopkeeper/products/product_image_widgets.dart';
import 'package:shopkeeper/products/product_images.dart';
import 'package:shopkeeper/services/app_data.dart';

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

/// A photo of a payment QR code (from the store's Google Drive), on white,
/// shown whole.
class PaymentQrImage extends StatelessWidget {
  const PaymentQrImage({super.key, required this.url, this.size = 200});

  final String url;
  final double size;

  @override
  Widget build(BuildContext context) {
    Widget note(Widget child) => Center(
      child: Padding(padding: const EdgeInsets.all(12), child: child),
    );
    return Container(
      key: const ValueKey('payment-qr-image'),
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.04),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(size * 0.06),
      ),
      child: Image.network(
        url,
        fit: BoxFit.contain,
        // Drive's thumbnails send no CORS headers, so the web shows them
        // as a plain <img>.
        webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
        loadingBuilder: (context, child, progress) => progress == null
            ? child
            : note(
                const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 3),
                ),
              ),
        errorBuilder: (context, error, stack) => note(
          Text(
            'The QR photo can\'t be loaded. Check the internet connection.',
            key: const ValueKey('payment-qr-image-error'),
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.red.shade800, fontSize: 13),
          ),
        ),
      ),
    );
  }
}

/// A method's QR code as the customer display shows it: its photo, or the
/// QR drawn from its text.
class PaymentQrView extends StatelessWidget {
  const PaymentQrView({
    super.key,
    this.data = '',
    this.imageUrl = '',
    this.size = 200,
  });

  final String data;
  final String imageUrl;
  final double size;

  @override
  Widget build(BuildContext context) => imageUrl.trim().isNotEmpty
      ? PaymentQrImage(url: imageUrl, size: size)
      : PaymentQrCode(data: data, size: size);
}

/// Photos of payment QR codes: JPEG or PNG (screenshots from a payment
/// app are usually PNG), saved as a JPEG up to [maxDimension] px.
class PaymentQrPhoto {
  PaymentQrPhoto._();

  static const List<String> extensions = ['jpg', 'jpeg', 'png'];

  /// Large enough to stay sharp when scanned from a screen.
  static const int maxDimension = 1000;
  static const int maxBytes = 600 * 1024;

  /// Test hook: returns a "picked" file instead of opening the picker.
  @visibleForTesting
  static Future<PickedImageFile?> Function()? debugPick;

  static Future<PickedImageFile?> pick() async {
    final pick = debugPick;
    if (pick != null) return pick();
    final List<PlatformFile> files = await FilePicker.pickFiles(
      dialogTitle: 'Choose a photo of your payment QR code',
      type: FileType.custom,
      allowedExtensions: extensions,
    );
    if (files.isEmpty) return null;
    final PlatformFile file = files.first;
    final int? size = await file.length();
    if (size != null && size > ProductImageFile.maxSourceBytes) {
      throw ProductImageException(
        'That photo is too large (${ProductImageFile.sizeLabel(size)}).',
      );
    }
    return (name: file.name, bytes: await file.readAsBytes());
  }

  static bool _isPng(List<int> b) =>
      b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E;

  /// Checks [file] and returns a JPEG within the limits. Throws
  /// [ProductImageException].
  static PreparedImage prepare(PickedImageFile file) {
    final Uint8List bytes = file.bytes;
    final bool png = _isPng(bytes);
    if (!png && !ProductImageFile.hasJpegBytes(bytes)) {
      throw const ProductImageException(
        'Use a JPEG or PNG photo of the QR code.',
      );
    }
    if (bytes.length > ProductImageFile.maxSourceBytes) {
      throw ProductImageException(
        'That photo is too large '
        '(${ProductImageFile.sizeLabel(bytes.length)}).',
      );
    }
    final img.Image? decoded = png
        ? img.decodePng(bytes)
        : img.decodeJpg(bytes);
    if (decoded == null) {
      throw const ProductImageException('That photo could not be read.');
    }
    img.Image photo = img.bakeOrientation(decoded);
    // A transparent PNG goes on white, as QR codes are printed.
    if (photo.hasAlpha) {
      final img.Image white = img.Image(
        width: photo.width,
        height: photo.height,
      )..clear(img.ColorRgb8(255, 255, 255));
      photo = img.compositeImage(white, photo);
    }
    final bool resize =
        photo.width > maxDimension || photo.height > maxDimension;
    if (resize) {
      final bool wide = photo.width >= photo.height;
      photo = img.copyResize(
        photo,
        width: wide ? maxDimension : null,
        height: wide ? null : maxDimension,
        interpolation: img.Interpolation.average,
      );
    }
    for (final int quality in const [92, 85, 75]) {
      final Uint8List out = img.encodeJpg(photo, quality: quality);
      if (out.length <= maxBytes) {
        return PreparedImage(
          bytes: out,
          width: photo.width,
          height: photo.height,
          sourceName: file.name,
          resized: resize,
        );
      }
    }
    throw const ProductImageException(
      'That photo is too detailed. Crop it to just the QR code and try again.',
    );
  }

  /// Prepares off the UI thread where possible (not on the web or in
  /// widget tests).
  @visibleForTesting
  static bool inIsolate = !kIsWeb;

  static Future<PreparedImage> prepareAsync(PickedImageFile file) =>
      inIsolate ? compute(prepare, file) : Future.sync(() => prepare(file));

  /// Why a photo can't be uploaded here.
  static String get unavailableReason =>
      AppData.instance.namespace == AppData.demoNamespace
      ? 'QR photos are saved to your store\'s Google Drive, so they are not '
            'available in the demo. You can paste the QR text instead.'
      : 'Sign in to your store with Google to upload a QR photo. You can '
            'paste the QR text instead.';
}

/// Profile → Payment methods → a method → Payment QR code: a photo of the
/// store's QR (uploaded to the store's Google Drive) or the text or link it
/// holds. It is shown on the customer display while the cashier has this
/// method chosen.
Future<void> editPaymentQr(BuildContext context, PaymentMethod method) async {
  final String? done = await showDialog<String>(
    context: context,
    builder: (_) => _PaymentQrDialog(methodId: method.id),
  );
  if (done == null || !context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
}

/// Owns its text field, so the field lives until the dialog has closed.
class _PaymentQrDialog extends StatefulWidget {
  const _PaymentQrDialog({required this.methodId});

  final String methodId;

  @override
  State<_PaymentQrDialog> createState() => _PaymentQrDialogState();
}

class _PaymentQrDialogState extends State<_PaymentQrDialog> {
  PaymentMethod get _method =>
      PaymentMethods.all.firstWhere((m) => m.id == widget.methodId);

  late final TextEditingController _ctrl = TextEditingController(
    text: _method.qr,
  );
  String? _error;
  bool _uploading = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _close(String message) {
    if (mounted) Navigator.pop(context, message);
  }

  /// The old QR photo, once it is no longer used.
  void _dropPhoto(String fileId) {
    if (fileId.isNotEmpty) ProductImages.deleteQuietly(fileId);
  }

  Future<void> _upload() async {
    setState(() {
      _error = null;
      _uploading = true;
    });
    try {
      final PickedImageFile? file = await PaymentQrPhoto.pick();
      if (file == null) return;
      final PreparedImage image = await PaymentQrPhoto.prepareAsync(file);
      final PaymentMethod m = _method;
      final DriveImageRef ref = await ProductImages.uploadNamed(
        name: m.qrImageName,
        bytes: image.bytes,
        existingId: m.qrImageId,
      );
      PaymentMethods.setQrImage(m.id, ref.id);
      _close('${m.name} QR photo saved to your Google Drive.');
    } on ProductImageException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on DriveImageException catch (e) {
      if (mounted) {
        setState(
          () => _error =
              'The photo couldn\'t be saved to Google Drive: ${e.message}',
        );
      }
    } on PaymentMethodException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'The photo couldn\'t be used: $e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  void _saveText() {
    final String text = _ctrl.text.trim();
    if (text.isEmpty) {
      setState(() => _error = 'Paste the QR code\'s text or link.');
      return;
    }
    final PaymentMethod m = _method;
    try {
      PaymentMethods.setQr(m.id, text);
    } on PaymentMethodException catch (e) {
      setState(() => _error = e.message);
      return;
    }
    _dropPhoto(m.qrImageId);
    _close('${m.name} QR code saved.');
  }

  void _remove() {
    final PaymentMethod m = _method;
    PaymentMethods.setQr(m.id, '');
    _dropPhoto(m.qrImageId);
    _close('${m.name} QR code removed.');
  }

  @override
  Widget build(BuildContext context) {
    final PaymentMethod m = _method;
    final String text = _ctrl.text.trim();
    final bool canUpload = ProductImages.available;
    final TextStyle muted = TextStyle(
      fontSize: 12,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return AlertDialog(
      title: Text('${m.name} QR code'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Customers see it on the customer display while this method '
                'is chosen at checkout.',
              ),
              const SizedBox(height: 14),
              if (m.hasQrImage) ...[
                Center(
                  child: PaymentQrImage(
                    url: DriveImages.thumbnailUrl(
                      m.qrImageId,
                      width: 400,
                      version: m.qrImageVersion,
                    ),
                    size: 160,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Photo in your Google Drive',
                  textAlign: TextAlign.center,
                  style: muted,
                ),
                const SizedBox(height: 10),
              ],
              OutlinedButton.icon(
                key: const ValueKey('payment-qr-upload'),
                onPressed: canUpload && !_uploading ? _upload : null,
                icon: _uploading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.add_photo_alternate_outlined),
                label: Text(
                  _uploading
                      ? 'Uploading…'
                      : m.hasQrImage
                      ? 'Replace QR photo'
                      : 'Upload QR photo',
                ),
              ),
              const SizedBox(height: 4),
              Text(
                canUpload
                    ? 'JPEG or PNG, e.g. a screenshot of your merchant QR. '
                          'It is saved to your store\'s Google Drive, readable '
                          'by anyone with its link, so every till and display '
                          'can show it.'
                    : PaymentQrPhoto.unavailableReason,
                key: const ValueKey('payment-qr-upload-note'),
                style: muted,
              ),
              const SizedBox(height: 16),
              Text(
                'Or paste the text or link from your QR code',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('payment-qr-text'),
                controller: _ctrl,
                minLines: 1,
                maxLines: 4,
                maxLength: PaymentMethod.maxQrLength,
                decoration: InputDecoration(
                  labelText: 'QR code text or link',
                  border: const OutlineInputBorder(),
                  helperText: m.hasQrImage
                      ? 'Saving text replaces the photo.'
                      : null,
                ),
                onChanged: (_) => setState(() => _error = null),
              ),
              if (text.isNotEmpty) ...[
                const SizedBox(height: 8),
                Center(child: PaymentQrCode(data: text, size: 160)),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  key: const ValueKey('payment-qr-error'),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (m.hasQr)
          TextButton(
            key: const ValueKey('payment-qr-remove'),
            onPressed: _uploading ? null : _remove,
            child: const Text('Remove'),
          ),
        TextButton(
          onPressed: _uploading ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: const ValueKey('payment-qr-save'),
          onPressed: _uploading ? null : _saveText,
          child: const Text('Save text'),
        ),
      ],
    );
  }
}
