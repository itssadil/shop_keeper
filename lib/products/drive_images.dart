import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shopkeeper/products/product_image_file.dart';

/// A product photo in Google Drive.
@immutable
class DriveImageRef {
  const DriveImageRef({required this.id, required this.name});

  /// The Drive file ID.
  final String id;

  /// `<barcode>.jpg`.
  final String name;
}

/// The Drive account's storage, from Drive's `about` resource.
@immutable
class DriveQuota {
  const DriveQuota({this.limit, required this.usage, this.email = ''});

  /// Total space in bytes; null for unlimited (some Workspace accounts).
  final int? limit;

  /// Bytes used across Drive, Gmail and Photos.
  final int usage;

  final String email;

  int? get freeBytes =>
      limit == null ? null : (limit! - usage).clamp(0, limit!);

  /// The share of the account's space still free, 0–1 (null: unlimited).
  double? get freeFraction =>
      limit == null || limit! <= 0 ? null : freeBytes! / limit!;

  /// "73% free" (whole numbers; "<1% free" when almost full).
  String get percentLabel {
    final double? f = freeFraction;
    if (f == null) return 'Unlimited';
    final double pct = f * 100;
    if (pct > 0 && pct < 1) return '<1% free';
    return '${pct.floor()}% free';
  }

  static String bytesLabel(int bytes) {
    const double gb = 1024 * 1024 * 1024;
    if (bytes >= gb) {
      final double v = bytes / gb;
      return '${v.toStringAsFixed(v >= 100 ? 0 : 1)} GB';
    }
    return ProductImageFile.sizeLabel(bytes);
  }

  /// "4.1 GB free of 15.0 GB".
  String get detailLabel => limit == null
      ? '${bytesLabel(usage)} used'
      : '${bytesLabel(freeBytes!)} free of ${bytesLabel(limit!)}';
}

/// A Drive request that failed, with a message for the screen.
class DriveImageException implements Exception {
  const DriveImageException(
    this.message, {
    this.status,
    this.authExpired = false,
  });
  final String message;
  final int? status;

  /// Google rejected the access token: get a new one and try again.
  final bool authExpired;

  @override
  String toString() => message;
}

/// Product photos in the store Google account's Drive (Drive API v3, the
/// `drive.file` scope: Shopkeeper only sees files it created).
///
/// Photos live in one folder, [folderName], as `<barcode>.jpg`. Uploading a
/// barcode's photo again replaces that file's content (same ID and link).
/// Each photo is readable by anyone with its link, so every till, phone and
/// customer display can show it without its own Drive sign-in; nothing
/// else in the Drive is shared.
class DriveImages {
  DriveImages({required this.token, http.Client? client})
    : _client = client ?? http.Client();

  /// An access token with the `drive.file` scope.
  final Future<String> Function() token;
  final http.Client _client;

  static const String folderName = 'Shopkeeper product images';
  static const String _folderMime = 'application/vnd.google-apps.folder';
  static const String _api = 'https://www.googleapis.com/drive/v3';
  static const String _upload = 'https://www.googleapis.com/upload/drive/v3';
  static const Duration _timeout = Duration(seconds: 45);

  String? _folderId;

  /// Where a card shows the photo: Drive's thumbnail of the linked file,
  /// [width] px wide. [version] changes the address after a re-upload, so
  /// no device keeps showing the old photo.
  static String thumbnailUrl(String fileId, {int width = 200, int? version}) =>
      Uri.https('drive.google.com', '/thumbnail', {
        'id': fileId,
        'sz': 'w$width',
        if (version != null) 'v': '$version',
      }).toString();

  /// Uploads [bytes] as `<barcode>.jpg`, replacing [existingId] (or an
  /// older file of the same name) when there is one.
  Future<DriveImageRef> upload({
    required String barcode,
    required Uint8List bytes,
    String? existingId,
  }) => uploadNamed(
    name: ProductImageFile.fileNameFor(barcode),
    bytes: bytes,
    existingId: existingId,
  );

  /// Uploads a JPEG as [name] in the photos folder, replacing [existingId]
  /// (or an older file of the same name) when there is one. Shared by link,
  /// like product photos.
  Future<DriveImageRef> uploadNamed({
    required String name,
    required Uint8List bytes,
    String? existingId,
  }) async {
    final String auth = await token();
    String? id = (existingId ?? '').isEmpty ? null : existingId;
    if (id != null && !await _replace(auth, id, name, bytes)) id = null;
    if (id == null) {
      final String folder = await _folder(auth);
      final String? same = await _find(auth, folder, name);
      if (same != null && await _replace(auth, same, name, bytes)) {
        id = same;
      } else {
        id = await _create(auth, folder, name, bytes);
      }
      await _shareByLink(auth, id);
    }
    return DriveImageRef(id: id, name: name);
  }

  /// Deletes file [id] for good (Drive's `files.delete`: not the Bin).
  /// False when it was already gone (404). Throws [DriveImageException].
  Future<bool> delete(String id) async {
    final String auth = await token();
    try {
      await _json(
        () => _client.delete(
          Uri.parse('$_api/files/${Uri.encodeComponent(id)}'),
          headers: _headers(auth),
        ),
      );
      return true;
    } on DriveImageException catch (e) {
      if (e.status == 404) return false;
      rethrow;
    }
  }

  /// The ID of `<barcode>.jpg` in the photos folder, or null (no folder or
  /// no such file; nothing is created).
  Future<String?> findByName(String name) async {
    final String auth = await token();
    final String? folder = await _findFolder(auth);
    return folder == null ? null : _find(auth, folder, name);
  }

  /// The account's storage use.
  Future<DriveQuota> quota() async {
    final String auth = await token();
    final Map<String, dynamic> body = await _json(
      () => _client.get(
        Uri.parse('$_api/about?fields=storageQuota,user(emailAddress)'),
        headers: _headers(auth),
      ),
    );
    final Map q = body['storageQuota'] is Map
        ? body['storageQuota'] as Map
        : {};
    final Map u = body['user'] is Map ? body['user'] as Map : {};
    return DriveQuota(
      limit: int.tryParse('${q['limit'] ?? ''}'),
      usage: int.tryParse('${q['usage'] ?? ''}') ?? 0,
      email: '${u['emailAddress'] ?? ''}',
    );
  }

  // ---------------------------------------------------------------------------

  Map<String, String> _headers(String auth) => {
    'Authorization': 'Bearer $auth',
  };

  /// The photos folder, found or made once.
  Future<String> _folder(String auth) async {
    final String? found = await _findFolder(auth);
    if (found != null) return found;
    final Map<String, dynamic> made = await _json(
      () => _client.post(
        Uri.parse('$_api/files?fields=id'),
        headers: {..._headers(auth), 'Content-Type': 'application/json'},
        body: jsonEncode({'name': folderName, 'mimeType': _folderMime}),
      ),
    );
    return _folderId = '${made['id']}';
  }

  Future<String?> _findFolder(String auth) async {
    final String? known = _folderId;
    if (known != null) return known;
    final Map<String, dynamic> found = await _json(
      () => _client.get(
        Uri.parse('$_api/files').replace(
          queryParameters: {
            'q':
                "mimeType='$_folderMime' and name='$folderName' and "
                'trashed=false',
            'fields': 'files(id)',
            'spaces': 'drive',
          },
        ),
        headers: _headers(auth),
      ),
    );
    final List files = found['files'] is List ? found['files'] as List : [];
    if (files.isNotEmpty && files.first is Map) {
      return _folderId = '${(files.first as Map)['id']}';
    }
    return null;
  }

  Future<String?> _find(String auth, String folder, String name) async {
    final Map<String, dynamic> found = await _json(
      () => _client.get(
        Uri.parse('$_api/files').replace(
          queryParameters: {
            'q': "name='$name' and '$folder' in parents and trashed=false",
            'fields': 'files(id)',
            'spaces': 'drive',
          },
        ),
        headers: _headers(auth),
      ),
    );
    final List files = found['files'] is List ? found['files'] as List : [];
    return files.isNotEmpty && files.first is Map
        ? '${(files.first as Map)['id']}'
        : null;
  }

  Future<String> _create(
    String auth,
    String folder,
    String name,
    Uint8List bytes,
  ) async {
    final Map<String, dynamic> made = await _json(
      () => _multipart(
        auth,
        'POST',
        Uri.parse('$_upload/files?uploadType=multipart&fields=id,name'),
        {
          'name': name,
          'mimeType': ProductImageFile.mimeType,
          'parents': [folder],
        },
        bytes,
      ),
    );
    return '${made['id']}';
  }

  /// Replaces file [id]'s photo (and name). False when the file is gone
  /// (deleted or trashed from Drive), so a new one is made.
  Future<bool> _replace(
    String auth,
    String id,
    String name,
    Uint8List bytes,
  ) async {
    try {
      await _json(
        () => _multipart(
          auth,
          'PATCH',
          Uri.parse(
            '$_upload/files/$id?uploadType=multipart&fields=id,trashed',
          ),
          {'name': name, 'mimeType': ProductImageFile.mimeType},
          bytes,
        ),
      );
      return true;
    } on DriveImageException catch (e) {
      if (e.status == 404) return false;
      rethrow;
    }
  }

  Future<void> _shareByLink(String auth, String id) async {
    await _json(
      () => _client.post(
        Uri.parse('$_api/files/$id/permissions?fields=id'),
        headers: {..._headers(auth), 'Content-Type': 'application/json'},
        body: jsonEncode({'role': 'reader', 'type': 'anyone'}),
      ),
    );
  }

  Future<http.Response> _multipart(
    String auth,
    String method,
    Uri url,
    Map<String, dynamic> metadata,
    Uint8List bytes,
  ) async {
    const String boundary = 'shopkeeper-image-boundary';
    final BytesBuilder body = BytesBuilder(copy: false)
      ..add(
        utf8.encode(
          '--$boundary\r\n'
          'Content-Type: application/json; charset=UTF-8\r\n\r\n'
          '${jsonEncode(metadata)}\r\n'
          '--$boundary\r\n'
          'Content-Type: ${ProductImageFile.mimeType}\r\n\r\n',
        ),
      )
      ..add(bytes)
      ..add(utf8.encode('\r\n--$boundary--'));
    final http.Request request = http.Request(method, url)
      ..headers.addAll({
        ..._headers(auth),
        'Content-Type': 'multipart/related; boundary=$boundary',
      })
      ..bodyBytes = body.takeBytes();
    return http.Response.fromStream(await _client.send(request));
  }

  /// Runs a request and reads its JSON, turning failures into
  /// [DriveImageException]s with readable messages.
  Future<Map<String, dynamic>> _json(
    Future<http.Response> Function() send,
  ) async {
    final http.Response res;
    try {
      res = await send().timeout(_timeout);
    } catch (e) {
      throw const DriveImageException(
        'Could not reach Google Drive. Check the internet connection and '
        'try again.',
      );
    }
    dynamic json;
    try {
      json = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body);
    } catch (_) {
      json = null;
    }
    if (res.statusCode >= 200 && res.statusCode < 300 && json is Map) {
      return Map<String, dynamic>.from(json);
    }
    final Map error = json is Map && json['error'] is Map
        ? json['error'] as Map
        : {};
    final String reason = [
      for (final dynamic e
          in (error['errors'] is List ? error['errors'] as List : []))
        if (e is Map) '${e['reason'] ?? ''}',
    ].join(' ');
    final String detail = '${error['message'] ?? 'HTTP ${res.statusCode}'}';
    if (res.statusCode == 401) {
      throw const DriveImageException(
        'Google Drive access has expired. Try again to sign in to Drive.',
        status: 401,
        authExpired: true,
      );
    }
    if (reason.contains('storageQuotaExceeded')) {
      throw DriveImageException(
        'Google Drive is full, so the photo was not uploaded.',
        status: res.statusCode,
      );
    }
    if (reason.contains('accessNotConfigured') ||
        reason.contains('SERVICE_DISABLED')) {
      throw DriveImageException(
        'Google Drive is not enabled for Shopkeeper ($detail).',
        status: res.statusCode,
      );
    }
    if (reason.contains('insufficientPermissions') ||
        reason.contains('ACCESS_TOKEN_SCOPE_INSUFFICIENT')) {
      throw DriveImageException(
        'Shopkeeper was not allowed to use Google Drive. Try again and '
        'allow Drive access.',
        status: res.statusCode,
        authExpired: true,
      );
    }
    throw DriveImageException(
      'Google Drive refused the request: $detail',
      status: res.statusCode,
    );
  }
}
