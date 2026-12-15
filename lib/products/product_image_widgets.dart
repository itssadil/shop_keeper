import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shopkeeper/products/product_image_file.dart';
import 'package:shopkeeper/products/product_images.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// A product photo on a card: the Drive thumbnail, a soft placeholder while
/// it loads, and a plain icon when there is no photo or it can't be loaded
/// (offline, or deleted from Drive).
class ProductThumbnail extends StatelessWidget {
  const ProductThumbnail({
    super.key,
    required this.product,
    this.size = 48,
    this.pending,
  }) : fill = false;

  /// The photo filling its parent (cropped to cover), e.g. a till quick
  /// key's background. [size] is the width it's fetched at; the placeholder
  /// icon sits near the top so text can go along the bottom.
  const ProductThumbnail.background({
    super.key,
    required this.product,
    this.size = 200,
  }) : pending = null,
       fill = true;

  /// The highest pixel ratio photos are decoded at.
  static const double maxDecodeRatio = 2;

  final Map product;
  final double size;

  /// Fill the parent instead of a [size] square.
  final bool fill;

  /// A photo picked but not uploaded yet (shown instead of the saved one).
  final Uint8List? pending;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    // Decoded (and fetched from Drive) at no more than 2x: 3x phones would
    // otherwise hold photos 2.25 times the size for no visible gain.
    final double dpr = (MediaQuery.maybeDevicePixelRatioOf(context) ?? 2).clamp(
      1.0,
      maxDecodeRatio,
    );
    final int cache = (size * dpr).round();
    Widget placeholder(IconData icon, Key key) => Container(
      key: key,
      color: p.surfaceAlt,
      alignment: fill ? const Alignment(0, -0.55) : Alignment.center,
      child: Icon(icon, size: fill ? 26 : size * 0.45, color: p.textMuted),
    );

    final Widget child;
    final Uint8List? bytes = pending;
    final String? sample = ProductImages.sampleAsset(product);
    final String? url = ProductImages.thumbnailUrl(
      product,
      width: (cache < 120 ? 120 : cache),
    );
    if (bytes != null) {
      child = Image.memory(
        bytes,
        key: const Key('product-image-pending'),
        fit: BoxFit.cover,
        cacheWidth: cache,
        gaplessPlayback: true,
      );
    } else if (url == null && sample != null) {
      child = Image.asset(
        sample,
        key: const Key('product-image-sample'),
        fit: BoxFit.cover,
        cacheWidth: cache,
        gaplessPlayback: true,
        errorBuilder: (context, error, stack) => placeholder(
          Icons.image_not_supported_outlined,
          const Key('product-image-error'),
        ),
      );
    } else if (url == null) {
      child = placeholder(
        Icons.image_outlined,
        const Key('product-image-none'),
      );
    } else {
      child = Image.network(
        url,
        key: const Key('product-image-network'),
        fit: BoxFit.cover,
        cacheWidth: cache,
        gaplessPlayback: true,
        // Drive's thumbnails send no CORS headers, so the web can't fetch
        // them; it shows them as a plain <img> straight away instead.
        webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
        loadingBuilder: (context, image, progress) => progress == null
            ? image
            : placeholder(
                Icons.hourglass_empty_rounded,
                const Key('product-image-loading'),
              ),
        errorBuilder: (context, error, stack) => placeholder(
          Icons.image_not_supported_outlined,
          const Key('product-image-error'),
        ),
      );
    }
    return Semantics(
      image: true,
      label: url == null && bytes == null && sample == null
          ? 'No product photo'
          : 'Product photo',
      child: fill
          ? SizedBox.expand(key: const Key('product-thumbnail'), child: child)
          : ClipRRect(
              key: const Key('product-thumbnail'),
              borderRadius: BorderRadius.circular(size * 0.22),
              child: SizedBox(width: size, height: size, child: child),
            ),
    );
  }
}

typedef PickedImageFile = ({String name, Uint8List bytes});

/// Choosing a photo file (JPEG only).
class ProductImagePicking {
  ProductImagePicking._();

  /// Test hook: returns a "picked" file instead of opening the picker.
  @visibleForTesting
  static Future<PickedImageFile?> Function()? debugPick;

  /// Scale big photos down off the UI thread (not on the web, which has
  /// no isolates; not in widget tests).
  @visibleForTesting
  static bool prepareInIsolate = !kIsWeb;

  static Future<PickedImageFile?> pick() async {
    final pick = debugPick;
    if (pick != null) return pick();
    final List<PlatformFile> files = await FilePicker.pickFiles(
      dialogTitle: 'Choose a product photo (JPEG)',
      type: FileType.custom,
      allowedExtensions: ProductImageFile.extensions,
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

  static Future<PreparedImage> prepare(PickedImageFile file) => prepareInIsolate
      ? compute(_prepare, file)
      : Future<PreparedImage>.sync(() => _prepare(file));

  static PreparedImage _prepare(PickedImageFile file) =>
      ProductImageFile.prepare(name: file.name, bytes: file.bytes);
}

/// Add / Edit Product: the optional photo. Picking checks and shrinks it
/// right away; it is uploaded (as `<barcode>.jpg`) when the product is
/// saved.
class ProductImageField extends StatefulWidget {
  const ProductImageField({
    super.key,
    required this.barcode,
    required this.pending,
    required this.onChanged,
    this.product,
    this.busy = false,
  });

  /// The product being edited (its saved photo), or null when adding.
  final Map? product;

  /// The barcode the photo will be named after (empty: not chosen yet).
  final String barcode;

  final PreparedImage? pending;
  final ValueChanged<PreparedImage?> onChanged;

  /// Uploading: the buttons wait.
  final bool busy;

  @override
  State<ProductImageField> createState() => _ProductImageFieldState();
}

class _ProductImageFieldState extends State<ProductImageField> {
  String? _error;
  bool _working = false;

  Future<void> _choose() async {
    setState(() {
      _error = null;
      _working = true;
    });
    try {
      final PickedImageFile? file = await ProductImagePicking.pick();
      if (file == null) return;
      final PreparedImage image = await ProductImagePicking.prepare(file);
      widget.onChanged(image);
    } on ProductImageException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'That photo could not be used: $e');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final Map product = widget.product ?? const {};
    final PreparedImage? pending = widget.pending;
    final bool saved = ProductImages.has(product);
    final String barcode = widget.barcode.trim();
    final String fileName = barcode.isEmpty
        ? '<barcode>.jpg'
        : ProductImageFile.fileNameFor(barcode);
    final bool available = ProductImages.available;

    final String status = pending != null
        ? 'Uploads as $fileName when saved · ${pending.sizeLabel}, '
              '${pending.width}×${pending.height}'
              '${pending.resized ? ' (scaled down)' : ''}'
        : saved
        ? '${ProductImages.nameOf(product)} in Google Drive'
        : ProductImages.sampleAsset(product) != null
        ? 'Sample photo'
        : 'No photo';

    return Container(
      key: const Key('product-image-field'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ProductThumbnail(
                product: product,
                size: 56,
                pending: pending?.bytes,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Product photo (optional)',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      status,
                      key: const Key('product-image-status'),
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (!available)
            Text(
              ProductImages.unavailableReason,
              key: const Key('product-image-unavailable'),
              style: TextStyle(fontSize: 12, color: p.textMuted),
            )
          else ...[
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton.icon(
                  key: const Key('product-image-pick'),
                  onPressed: widget.busy || _working ? null : _choose,
                  icon: _working
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(
                          Icons.add_photo_alternate_outlined,
                          size: 18,
                        ),
                  label: Text(
                    pending != null || saved ? 'Replace photo' : 'Choose JPEG',
                  ),
                ),
                if (pending != null)
                  TextButton(
                    key: const Key('product-image-clear'),
                    onPressed: widget.busy
                        ? null
                        : () {
                            setState(() => _error = null);
                            widget.onChanged(null);
                          },
                    child: const Text('Don\'t upload'),
                  ),
              ],
            ),
            Text(
              ProductImageFile.rules,
              style: TextStyle(fontSize: 11, color: p.textMuted),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 6),
            Text(
              _error!,
              key: const Key('product-image-field-error'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: p.danger,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Add Product with an existing product's barcode: saving only restocks
/// it, so its photo is shown (and changed in Edit Product) instead of a
/// picker.
class ExistingProductImage extends StatelessWidget {
  const ExistingProductImage({super.key, required this.product});

  final Map product;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final bool saved = ProductImages.has(product);
    return Container(
      key: const Key('product-image-existing'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          ProductThumbnail(product: product, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              saved
                  ? 'Photo: ${ProductImages.nameOf(product)} (change it in '
                        'Edit Product)'
                  : ProductImages.sampleAsset(product) != null
                  ? 'Sample photo'
                  : 'This product has no photo (add one in Edit Product).',
              key: const Key('product-image-existing-status'),
              style: TextStyle(fontSize: 12, color: p.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}
