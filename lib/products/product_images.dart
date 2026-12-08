import 'package:flutter/foundation.dart';
import 'package:shopkeeper/products/drive_images.dart';
import 'package:shopkeeper/products/product_image_file.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/auth_service.dart';

/// A product's photo, kept in the store Google account's Drive.
///
/// The product record holds the Drive file's ID, its name (`<barcode>.jpg`)
/// and a version (when it was last uploaded); they sync to every device with
/// the rest of the product.
class ProductImages {
  ProductImages._();

  static const String idKey = 'imageId';
  static const String nameKey = 'imageName';
  static const String versionKey = 'imageVersion';

  /// Test hook: the Drive client to use.
  @visibleForTesting
  static DriveImages? debugDrive;

  /// Test hook: whether photos can be added here.
  @visibleForTesting
  static bool? debugAvailable;

  static String idOf(Map product) => product[idKey]?.toString().trim() ?? '';

  static String nameOf(Map product) {
    final String name = product[nameKey]?.toString().trim() ?? '';
    if (name.isNotEmpty) return name;
    final String barcode = product['barcode']?.toString().trim() ?? '';
    return barcode.isEmpty ? '' : ProductImageFile.fileNameFor(barcode);
  }

  static bool has(Map product) => idOf(product).isNotEmpty;

  static int? versionOf(Map product) =>
      int.tryParse(product[versionKey]?.toString() ?? '');

  /// The photo's address for a card, or null when the product has none.
  static String? thumbnailUrl(Map product, {int width = 200}) {
    final String id = idOf(product);
    if (id.isEmpty) return null;
    return DriveImages.thumbnailUrl(
      id,
      width: width,
      version: versionOf(product),
    );
  }

  /// Records an uploaded photo on [product].
  static void set(Map product, DriveImageRef ref, {DateTime? at}) {
    product[idKey] = ref.id;
    product[nameKey] = ref.name;
    product[versionKey] = (at ?? DateTime.now()).millisecondsSinceEpoch;
  }

  /// Photos need the store's Google sign-in (not in the demo).
  static bool get available {
    final bool? forced = debugAvailable;
    if (forced != null) return forced;
    if (AppData.instance.namespace == AppData.demoNamespace) return false;
    return AuthService.instance.currentUser != null ||
        AuthService.instance.storeUser != null;
  }

  /// Why photos can't be added here.
  static String get unavailableReason =>
      AppData.instance.namespace == AppData.demoNamespace
      ? 'Product photos are saved to your store\'s Google Drive, so they '
            'are not available in the demo.'
      : 'Sign in to your store with Google to add product photos.';

  static DriveImages? _drive;
  static DriveImages get _uploads =>
      debugDrive ?? (_drive ??= DriveImages(token: () => _token(true)));

  static Future<String> _token(bool interactive) async {
    try {
      final String? token = await AuthService.instance.driveAccessToken(
        interactive: interactive,
      );
      if (token == null) {
        throw const DriveImageException(
          'Google Drive access is needed for product photos.',
          authExpired: true,
        );
      }
      return token;
    } on AuthFailure catch (e) {
      throw DriveImageException(e.message);
    }
  }

  /// Uploads [image] as `<barcode>.jpg` (replacing the product's photo when
  /// [existingId] is set). Throws [DriveImageException].
  ///
  /// On the web the first upload of a run opens Google's popup to allow
  /// Drive, so call this straight from the Save tap.
  static Future<DriveImageRef> upload({
    required String barcode,
    required PreparedImage image,
    String? existingId,
  }) async {
    final DriveImages drive = _uploads;
    try {
      return await drive.upload(
        barcode: barcode,
        bytes: image.bytes,
        existingId: existingId,
      );
    } on DriveImageException catch (e) {
      if (!e.authExpired) rethrow;
      // An old token: forget it and try once more with a new one.
      AuthService.instance.clearDriveToken();
      return drive.upload(
        barcode: barcode,
        bytes: image.bytes,
        existingId: existingId,
      );
    } finally {
      quotaChanged.value++;
    }
  }

  /// Bumped after uploads, so Profile → Image storage refreshes.
  static final ValueNotifier<int> quotaChanged = ValueNotifier<int>(0);

  /// The Drive account's storage. With [interactive] false nothing is
  /// shown to the owner: it fails with `authExpired` when Drive access
  /// hasn't been allowed in this run yet.
  static Future<DriveQuota> quota({required bool interactive}) {
    final DriveImages drive =
        debugDrive ?? DriveImages(token: () => _token(interactive));
    return drive.quota();
  }
}
