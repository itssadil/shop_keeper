import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// A product photo that can't be used, with a message for the screen.
class ProductImageException implements Exception {
  const ProductImageException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// A JPEG ready to upload: at most [ProductImageFile.maxDimension] pixels
/// on its longer side and [ProductImageFile.maxBytes] in size.
@immutable
class PreparedImage {
  const PreparedImage({
    required this.bytes,
    required this.width,
    required this.height,
    required this.sourceName,
    this.resized = false,
  });

  final Uint8List bytes;
  final int width;
  final int height;

  /// The name of the file the owner picked (it is uploaded as
  /// `<barcode>.jpg`, see [ProductImageFile.fileNameFor]).
  final String sourceName;

  /// True when the picked photo was scaled down / recompressed to fit.
  final bool resized;

  String get sizeLabel => ProductImageFile.sizeLabel(bytes.length);
}

/// Product photos only ever show on compact product cards, so they are kept
/// small: JPEG only, at most 512 px and 400 KB. Bigger JPEGs are scaled
/// down and recompressed here (pure Dart, the same on every platform).
class ProductImageFile {
  ProductImageFile._();

  static const int maxBytes = 400 * 1024;
  static const int maxDimension = 512;

  /// Photos bigger than this aren't even opened (a phone photo is ~2–8 MB).
  static const int maxSourceBytes = 20 * 1024 * 1024;

  static const List<String> extensions = ['jpg', 'jpeg'];
  static const String mimeType = 'image/jpeg';

  /// Shown under the picker.
  static const String rules =
      'JPEG only (.jpg / .jpeg). Large photos are '
      'scaled down to 512 px and up to 400 KB.';

  /// The Drive file name for a product's photo.
  static String fileNameFor(String barcode) => '${barcode.trim()}.jpg';

  static bool hasJpegName(String name) =>
      RegExp(r'\.jpe?g$', caseSensitive: false).hasMatch(name.trim());

  /// JPEG files start with FF D8 FF.
  static bool hasJpegBytes(List<int> bytes) =>
      bytes.length > 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF;

  static String sizeLabel(int bytes) => bytes < 1024
      ? '$bytes B'
      : bytes < 1024 * 1024
      ? '${(bytes / 1024).toStringAsFixed(0)} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  /// Checks [bytes] (picked as [name]) and returns a JPEG that fits the
  /// limits, scaled down and recompressed when needed. Throws
  /// [ProductImageException].
  static PreparedImage prepare({
    required String name,
    required Uint8List bytes,
  }) {
    if (!hasJpegName(name)) {
      throw const ProductImageException(
        'Only JPEG photos (.jpg or .jpeg) can be used.',
      );
    }
    if (!hasJpegBytes(bytes)) {
      throw const ProductImageException(
        'That file is not a JPEG photo (only .jpg / .jpeg).',
      );
    }
    if (bytes.length > maxSourceBytes) {
      throw ProductImageException(
        'That photo is too large (${sizeLabel(bytes.length)}). '
        'Choose one under ${sizeLabel(maxSourceBytes)}.',
      );
    }
    final img.DecodeInfo? info = img.JpegDecoder().startDecode(bytes);
    if (info == null || info.width <= 0 || info.height <= 0) {
      throw const ProductImageException('That JPEG photo could not be read.');
    }
    final bool fits =
        bytes.length <= maxBytes &&
        info.width <= maxDimension &&
        info.height <= maxDimension;
    if (fits) {
      return PreparedImage(
        bytes: bytes,
        width: info.width,
        height: info.height,
        sourceName: name,
      );
    }

    final img.Image? decoded = img.decodeJpg(bytes);
    if (decoded == null) {
      throw const ProductImageException('That JPEG photo could not be read.');
    }
    img.Image photo = img.bakeOrientation(decoded);
    if (photo.width > maxDimension || photo.height > maxDimension) {
      final bool wide = photo.width >= photo.height;
      photo = img.copyResize(
        photo,
        width: wide ? maxDimension : null,
        height: wide ? null : maxDimension,
        interpolation: img.Interpolation.average,
      );
    }
    for (final int quality in const [85, 75, 65, 55]) {
      final Uint8List out = img.encodeJpg(photo, quality: quality);
      if (out.length <= maxBytes) {
        return PreparedImage(
          bytes: out,
          width: photo.width,
          height: photo.height,
          sourceName: name,
          resized: true,
        );
      }
    }
    throw ProductImageException(
      'That photo is still over ${sizeLabel(maxBytes)} after scaling it '
      'down. Choose a simpler or smaller JPEG.',
    );
  }
}
