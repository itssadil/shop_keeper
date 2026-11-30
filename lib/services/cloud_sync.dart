import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Mirrors the signed-in shop's data to Cloud Firestore.
///
/// Layout (everything lives under the owner's user id, so Firestore rules
/// can simply allow `request.auth.uid == uid`):
///
///     users/{uid}                 store profile + setup flag
///     users/{uid}/data/catalog    products, discounts, currency
///     users/{uid}/sales/{saleId}  one document per sale
///
/// Each sale is its own document so history can grow past Firestore's 1 MB
/// document limit, and only changed sales are uploaded. Values are stored as
/// JSON text (see [AppJson]) so nested lists and dates round-trip exactly.
class CloudSync {
  CloudSync._();
  static final CloudSync instance = CloudSync._();

  static const Duration _timeout = Duration(seconds: 15);
  static const int _batchLimit = 400;

  /// Last uploaded JSON per sale id / for the catalogue, per user.
  final Map<String, String> _pushedSales = {};
  String? _pushedCatalog;
  String? _pushedForUid;

  final ValueNotifier<String?> lastError = ValueNotifier<String?>(null);
  final ValueNotifier<DateTime?> lastSyncedAt = ValueNotifier<DateTime?>(null);

  /// Hooks into [AppData] so every local save is also uploaded.
  void attach() {
    AppData.instance.onSnapshotSaved = _onSnapshotSaved;
    AppData.instance.onProfileSaved = _onProfileSaved;
  }

  FirebaseFirestore? get _db => FirebaseService.instance.firestore;

  User? get _user => FirebaseService.instance.auth?.currentUser;

  DocumentReference<Map<String, dynamic>> _userDoc(
    FirebaseFirestore db,
    String uid,
  ) => db.collection('users').doc(uid);

  /// Loads the cloud copy of [user]'s shop and merges it with what is on
  /// this device, then uploads the merged result. Never throws: when the
  /// cloud can't be reached the app keeps working with local data.
  Future<void> syncAfterSignIn(User user) async {
    final FirebaseFirestore? db = _db;
    if (db == null) return;
    _resetPushState(user.uid);

    try {
      final DocumentReference<Map<String, dynamic>> userDoc = _userDoc(
        db,
        user.uid,
      );
      final List<dynamic> results = await Future.wait<dynamic>([
        userDoc.get(),
        userDoc.collection('data').doc('catalog').get(),
        userDoc.collection('sales').get(),
      ]).timeout(_timeout);

      await _mergeProfile(
        results[0] as DocumentSnapshot<Map<String, dynamic>>,
        user,
      );
      _mergeCatalogAndSales(
        results[1] as DocumentSnapshot<Map<String, dynamic>>,
        results[2] as QuerySnapshot<Map<String, dynamic>>,
      );
      // Only after a successful download may this device's catalogue
      // overwrite the cloud copy.
      AppData.instance.markSynced();
      lastError.value = null;
      lastSyncedAt.value = DateTime.now();
    } catch (e) {
      lastError.value = 'Cloud sync is unavailable right now: ${_describe(e)}';
      debugPrint('CloudSync: $e');
    }

    // Upload the merged data (and anything that only existed locally).
    await AppData.instance.saveNow(force: true);
  }

  Future<void> _mergeProfile(
    DocumentSnapshot<Map<String, dynamic>> doc,
    User user,
  ) async {
    final StoreProfile local = StoreProfileState.current;
    final dynamic raw = doc.data()?['storeProfile'];
    final StoreProfile? remote = raw is Map
        ? StoreProfile.fromJson(Map<String, dynamic>.from(raw))
        : null;

    final bool useRemote =
        remote != null &&
        (!local.setupComplete ||
            (remote.setupComplete &&
                (remote.updatedAt ?? DateTime(2000)).isAfter(
                  local.updatedAt ?? DateTime(2000),
                )));

    if (useRemote) {
      await AppData.instance.applyRemoteProfile(remote);
    } else if (local.setupComplete) {
      await _onProfileSaved(user.uid, local);
    }
  }

  void _mergeCatalogAndSales(
    DocumentSnapshot<Map<String, dynamic>> catalogDoc,
    QuerySnapshot<Map<String, dynamic>> salesQuery,
  ) {
    final Map<String, dynamic> merged = {};

    // Catalogue: newest side wins as a whole.
    final Map<String, dynamic>? catalogData = catalogDoc.data();
    final dynamic remoteCatalog = _decodeJsonField(catalogData);
    final DateTime? remoteUpdated = DateTime.tryParse(
      catalogData?['updatedAt']?.toString() ?? '',
    );
    final DateTime? localUpdated = AppData.instance.isNewOnThisDevice
        ? null
        : AppData.instance.updatedAt;
    if (remoteCatalog is Map<String, dynamic> &&
        (localUpdated == null ||
            (remoteUpdated != null && remoteUpdated.isAfter(localUpdated)))) {
      merged['products'] = remoteCatalog['products'];
      merged['discounts'] = remoteCatalog['discounts'];
      merged['currencyCode'] = remoteCatalog['currencyCode'];
      merged['updatedAt'] = remoteUpdated?.toIso8601String();
    }

    // Sales: union by id; for the same sale keep the most recently changed
    // copy, so refunds made on another device are not lost.
    final Map<String, Map<String, dynamic>> byId = {};
    for (final dynamic raw in History.historyNotifier.value) {
      if (raw is Map) {
        final Map<String, dynamic> sale = Map<String, dynamic>.from(raw);
        byId[saleId(sale)] = sale;
      }
    }
    bool salesChanged = false;
    for (final QueryDocumentSnapshot<Map<String, dynamic>> doc
        in salesQuery.docs) {
      final dynamic remote = _decodeJsonField(doc.data());
      if (remote is! Map<String, dynamic>) continue;
      final String id = saleId(remote);
      final Map<String, dynamic>? local = byId[id];
      if (local == null || _changedAt(remote).isAfter(_changedAt(local))) {
        byId[id] = remote;
        salesChanged = true;
      }
    }
    if (salesChanged) {
      final List<Map<String, dynamic>> sales = byId.values.toList()
        ..sort((a, b) => _soldAt(b).compareTo(_soldAt(a)));
      merged['history'] = sales;
    }

    if (merged.isNotEmpty) AppData.instance.applySnapshot(merged);
  }

  Future<void> _onSnapshotSaved(
    String namespace,
    Map<String, dynamic> snapshot,
  ) async {
    final FirebaseFirestore? db = _db;
    final User? user = _user;
    if (db == null || user == null || user.uid != namespace) return;
    if (_pushedForUid != user.uid) _resetPushState(user.uid);

    final DocumentReference<Map<String, dynamic>> userDoc = _userDoc(
      db,
      user.uid,
    );
    final List<void Function(WriteBatch)> writes = [];

    final String catalogJson = AppJson.encode({
      'products': snapshot['products'],
      'discounts': snapshot['discounts'],
      'currencyCode': snapshot['currencyCode'],
    });
    // Until the cloud copy has been downloaded once on this device, don't
    // let an empty local catalogue overwrite it. Sales are safe to upload:
    // each one is its own document and they are merged, never replaced.
    final bool catalogUploadAllowed = !AppData.instance.isNewOnThisDevice;
    if (catalogUploadAllowed && catalogJson != _pushedCatalog) {
      writes.add(
        (batch) => batch.set(userDoc.collection('data').doc('catalog'), {
          'json': catalogJson,
          'updatedAt': snapshot['updatedAt'],
          'schemaVersion': snapshot['schemaVersion'],
        }),
      );
    }

    final Map<String, String> pendingSales = {};
    final dynamic history = snapshot['history'];
    if (history is List) {
      for (final dynamic raw in history) {
        if (raw is! Map) continue;
        final String id = saleId(raw);
        final String json = AppJson.encode(raw);
        if (_pushedSales[id] == json) continue;
        pendingSales[id] = json;
        final DateTime soldAt = _soldAt(raw);
        writes.add(
          (batch) => batch.set(userDoc.collection('sales').doc(id), {
            'json': json,
            'completedAt': Timestamp.fromDate(soldAt),
            'updatedAt': _changedAt(raw).toIso8601String(),
          }),
        );
      }
    }
    if (writes.isEmpty) return;

    try {
      for (int start = 0; start < writes.length; start += _batchLimit) {
        final WriteBatch batch = db.batch();
        for (final write in writes.skip(start).take(_batchLimit)) {
          write(batch);
        }
        await batch.commit().timeout(_timeout);
      }
      if (catalogUploadAllowed) _pushedCatalog = catalogJson;
      _pushedSales.addAll(pendingSales);
      lastSyncedAt.value = DateTime.now();
      lastError.value = null;
    } catch (e) {
      // Firestore keeps queued writes offline; the next save retries the rest.
      lastError.value = 'Cloud backup pending: ${_describe(e)}';
    }
  }

  Future<void> _onProfileSaved(String namespace, StoreProfile profile) async {
    final FirebaseFirestore? db = _db;
    final User? user = _user;
    if (db == null || user == null || user.uid != namespace) return;
    try {
      await _userDoc(db, user.uid)
          .set({
            'storeProfile': profile.toJson(),
            'storeSetupComplete': profile.setupComplete,
            'email': user.email,
            'updatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true))
          .timeout(_timeout);
    } catch (e) {
      lastError.value = 'Cloud backup pending: ${_describe(e)}';
    }
  }

  void _resetPushState(String uid) {
    _pushedForUid = uid;
    _pushedCatalog = null;
    _pushedSales.clear();
  }

  /// Stable id for a sale: checkout ids, else the receipt barcode/number.
  static String saleId(Map sale) {
    final String raw =
        (sale['id'] ?? sale['receiptBarcode'] ?? sale['receiptNumber'] ?? '')
            .toString()
            .trim();
    final String safe = raw.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    if (safe.isNotEmpty) return safe;
    return 'sale_${_soldAt(sale).millisecondsSinceEpoch}';
  }

  static DateTime _soldAt(Map sale) {
    final dynamic v = sale['completedAt'] ?? sale['originalDate'];
    if (v is DateTime) return v;
    return DateTime.tryParse(v?.toString() ?? '') ?? DateTime(2000);
  }

  static DateTime _changedAt(Map sale) {
    final DateTime? updated = DateTime.tryParse(
      sale['updatedAt']?.toString() ?? '',
    );
    return updated ?? _soldAt(sale);
  }

  static dynamic _decodeJsonField(Map<String, dynamic>? data) {
    final dynamic json = data?['json'];
    if (json is! String || json.isEmpty) return null;
    try {
      return AppJson.decode(json);
    } catch (_) {
      return null;
    }
  }

  static String _describe(Object e) {
    if (e is FirebaseException) {
      if (e.code == 'permission-denied') {
        return 'permission denied. Check your Firestore security rules.';
      }
      return e.message ?? e.code;
    }
    if (e is TimeoutException) return 'the request timed out.';
    return e.toString();
  }
}
