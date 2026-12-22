import 'package:flutter/foundation.dart';
import 'package:shopkeeper/products/drive_images.dart';
import 'package:shopkeeper/products/product_image_file.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/utils/lists.dart';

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

  /// The demo's products show a photo built into the app instead.
  static const String sampleKey = 'sampleImage';
  static const String sampleFolder = 'assets/demo/';

  /// The built-in photo of a demo product, or null.
  static String? sampleAsset(Map product) {
    final String asset = product[sampleKey]?.toString() ?? '';
    return asset.startsWith(sampleFolder) ? asset : null;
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

  /// Where a cart line's photo comes from: the catalogue product with the
  /// same barcode (its current photo, even if it changed after the item was
  /// put in the cart), else the line itself (it was copied from the
  /// product, so it carries the photo it had then).
  static Map photoSourceFor(Map line, {Iterable? catalogue}) {
    final String barcode = line['barcode']?.toString().trim() ?? '';
    if (barcode.isEmpty) return line;
    for (final dynamic p in catalogue ?? Products.products) {
      if (p is Map && (p['barcode']?.toString().trim() ?? '') == barcode) {
        return p;
      }
    }
    return line;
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

  /// Uploads a JPEG that isn't a product photo (a payment QR code) as
  /// [name] in the same folder. Throws [DriveImageException].
  static Future<DriveImageRef> uploadNamed({
    required String name,
    required Uint8List bytes,
    String? existingId,
  }) async {
    final DriveImages drive = _uploads;
    try {
      return await drive.uploadNamed(
        name: name,
        bytes: bytes,
        existingId: existingId,
      );
    } on DriveImageException catch (e) {
      if (!e.authExpired) rethrow;
      AuthService.instance.clearDriveToken();
      return drive.uploadNamed(
        name: name,
        bytes: bytes,
        existingId: existingId,
      );
    } finally {
      quotaChanged.value++;
    }
  }

  /// Deletes Drive file [id] for good, ignoring every failure (a file left
  /// behind only takes a little space). True when it is gone.
  static Future<bool> deleteQuietly(String id) async {
    if (id.trim().isEmpty) return true;
    try {
      await _uploads.delete(id);
      return true;
    } catch (_) {
      return false;
    } finally {
      quotaChanged.value++;
    }
  }

  /// Deletes a deleted product's photo from Drive for good (not the Bin).
  ///
  /// Call it after the product is gone from [remaining] (the catalogue):
  /// - no photo on the product: nothing to do, no Drive request;
  /// - the same Drive file still used by a product in [remaining]: kept;
  /// - already missing in Drive (404): fine, counts as removed;
  /// - offline, signed out or refused: [ImageDeleteResult.failed] with a
  ///   message. It never throws, so deleting products never depends on it.
  static Future<ImageDeleteResult> deleteImageOf(
    Map product, {
    Iterable? remaining,
  }) async {
    final String id = idOf(product);
    final String storedName = product[nameKey]?.toString().trim() ?? '';
    if (id.isEmpty && storedName.isEmpty) return ImageDeleteResult.none;
    final String name = nameOf(product);
    for (final dynamic other in remaining ?? Products.products) {
      if (other is Map && !identical(other, product)) {
        if (id.isNotEmpty && idOf(other) == id) return ImageDeleteResult.kept;
        if (id.isEmpty && (other[nameKey]?.toString().trim() ?? '') == name) {
          return ImageDeleteResult.kept;
        }
      }
    }
    final DriveImages drive = _uploads;
    Future<ImageDeleteResult> attempt() async {
      final String? target = id.isNotEmpty ? id : await drive.findByName(name);
      if (target == null) return ImageDeleteResult.alreadyGone(name);
      return await drive.delete(target)
          ? ImageDeleteResult.deleted(name)
          : ImageDeleteResult.alreadyGone(name);
    }

    try {
      try {
        return await attempt();
      } on DriveImageException catch (e) {
        if (!e.authExpired) rethrow;
        // An old token: forget it and try once more with a new one.
        AuthService.instance.clearDriveToken();
        return await attempt();
      }
    } on DriveImageException catch (e) {
      return ImageDeleteResult.failed(name, e.message);
    } catch (e) {
      return ImageDeleteResult.failed(
        name,
        'Google Drive could not be reached ($e).',
      );
    } finally {
      quotaChanged.value++;
    }
  }

  /// [deleteImageOf] for several deleted products, one after another.
  static Future<List<ImageDeleteResult>> deleteImagesOf(
    Iterable<Map> products, {
    Iterable? remaining,
  }) async => [
    for (final Map p in products) await deleteImageOf(p, remaining: remaining),
  ];

  /// One line for the owner when some photos stayed in Drive, else null.
  static String? warningFor(Iterable<ImageDeleteResult> results) {
    final List<ImageDeleteResult> failed = [
      for (final ImageDeleteResult r in results)
        if (r.isFailure) r,
    ];
    if (failed.isEmpty) return null;
    if (failed.length == 1) {
      return 'Its photo ${failed.single.name} is still in Google Drive: '
          '${failed.single.error}';
    }
    return '${failed.length} photos are still in Google Drive '
        '(${failed.map((r) => r.name).join(', ')}): ${failed.first.error}';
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

/// What happened to a deleted product's photo in Google Drive.
@immutable
class ImageDeleteResult {
  const ImageDeleteResult._(this.kind, {this.name = '', this.error = ''});

  /// The product had no photo: Drive wasn't asked.
  static const ImageDeleteResult none = ImageDeleteResult._(
    ImageDeleteKind.none,
  );

  /// Another product still shows the same Drive file: kept.
  static const ImageDeleteResult kept = ImageDeleteResult._(
    ImageDeleteKind.kept,
  );

  const ImageDeleteResult.deleted(String name)
    : this._(ImageDeleteKind.deleted, name: name);

  const ImageDeleteResult.alreadyGone(String name)
    : this._(ImageDeleteKind.alreadyGone, name: name);

  const ImageDeleteResult.failed(String name, String error)
    : this._(ImageDeleteKind.failed, name: name, error: error);

  final ImageDeleteKind kind;

  /// `<barcode>.jpg`.
  final String name;

  /// Why it couldn't be deleted (offline, signed out, refused).
  final String error;

  bool get isFailure => kind == ImageDeleteKind.failed;

  /// Not in Drive any more (deleted now, or already missing).
  bool get removed =>
      kind == ImageDeleteKind.deleted || kind == ImageDeleteKind.alreadyGone;
}

enum ImageDeleteKind { none, kept, deleted, alreadyGone, failed }
