import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/error_reporter.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// What this device knows about the cloud, saved per account so sync can
/// resume incrementally and never upload the same change twice.
class SyncState {
  /// Cloud stock / remaining uses this device was last in sync with.
  final Map<String, int> stockBase = {};
  final Map<String, int> usesBase = {};

  /// Catalogue fingerprints last uploaded or downloaded.
  final Map<String, String> productFp = {};
  final Map<String, String> discountFp = {};

  /// Highest sale revision uploaded or downloaded, per sale id.
  final Map<String, int> saleRev = {};

  /// Cash book entries already in the cloud.
  final Set<String> cashIds = {};

  /// Per collection: the newest server timestamp already downloaded.
  final Map<String, DateTime> marks = {};

  /// The cloud catalogue has been downloaded at least once (until then this
  /// device must not upload stock levels, which could overwrite others').
  bool initialPullDone = false;
  bool legacyChecked = false;

  Map<String, dynamic> toJson() => {
    'stockBase': stockBase,
    'usesBase': usesBase,
    'productFp': productFp,
    'discountFp': discountFp,
    'saleRev': saleRev,
    'cashIds': cashIds.toList(),
    'marks': {for (final e in marks.entries) e.key: e.value.toIso8601String()},
    'initialPullDone': initialPullDone,
    'legacyChecked': legacyChecked,
  };

  static SyncState fromJson(Map<String, dynamic>? json) {
    final SyncState s = SyncState();
    if (json == null) return s;
    void ints(String key, Map<String, int> into) {
      final dynamic m = json[key];
      if (m is Map) {
        for (final e in m.entries) {
          into[e.key.toString()] = ProductPricingHelper.toInt(e.value);
        }
      }
    }

    void strings(String key, Map<String, String> into) {
      final dynamic m = json[key];
      if (m is Map) {
        for (final e in m.entries) {
          into[e.key.toString()] = e.value.toString();
        }
      }
    }

    ints('stockBase', s.stockBase);
    ints('usesBase', s.usesBase);
    strings('productFp', s.productFp);
    strings('discountFp', s.discountFp);
    ints('saleRev', s.saleRev);
    final dynamic ids = json['cashIds'];
    if (ids is List) s.cashIds.addAll(ids.map((e) => e.toString()));
    final dynamic marks = json['marks'];
    if (marks is Map) {
      for (final e in marks.entries) {
        final DateTime? t = DateTime.tryParse(e.value.toString());
        if (t != null) s.marks[e.key.toString()] = t;
      }
    }
    s.initialPullDone = json['initialPullDone'] == true;
    s.legacyChecked = json['legacyChecked'] == true;
    return s;
  }
}

/// Keeps the signed-in shop in sync with Cloud Firestore, safely across
/// several devices.
///
/// Layout under `users/{uid}`:
///
///     products/{productId}       one per product; `stock` is an atomic counter
///     discounts/{discountId}     one per discount; `remainingUses` counter
///     sales/{saleId}             append-only: the sale as first synced
///     saleRevisions/{id}         append-only: each later version of a sale
///     cashEntries/{entryId}      append-only cash book entries
///
/// Stock is never uploaded as a value once a product exists in the cloud:
/// each device uploads only its own changes as `FieldValue.increment`, so
/// sales made on two tills at the same time both count. Every write carries
/// `serverUpdatedAt`, which lets each device download only what changed
/// since it last synced, and then listen for live changes.
class CloudSync {
  CloudSync._();
  static final CloudSync instance = CloudSync._();

  static const Duration _timeout = Duration(seconds: 25);
  static const List<String> _collections = [
    'products',
    'discounts',
    'sales',
    'saleRevisions',
    'cashEntries',
  ];

  final ValueNotifier<String?> lastError = ValueNotifier<String?>(null);
  final ValueNotifier<DateTime?> lastSyncedAt = ValueNotifier<DateTime?>(null);

  String? _uid;
  SyncState _state = SyncState();
  final List<StreamSubscription> _subs = [];
  bool _pushing = false;
  bool _pushAgain = false;
  final Set<FirebaseFirestore> _configured = {};

  /// Hooks into [AppData] so every local save is also uploaded.
  void attach() {
    AppData.instance.onSnapshotSaved = (namespace, _) async {
      if (namespace == _uid) await push();
    };
    AppData.instance.onProfileSaved = _onProfileSaved;
  }

  /// Test hooks: an in-memory Firestore and a signed-in user.
  @visibleForTesting
  FirebaseFirestore? debugFirestore;
  @visibleForTesting
  User? debugUser;

  @visibleForTesting
  SyncState get debugState => _state;

  FirebaseFirestore? get _db {
    final FirebaseFirestore? db =
        debugFirestore ?? FirebaseService.instance.firestore;
    if (debugFirestore != null) return db;
    if (db != null && _configured.add(db)) {
      try {
        // Keep data and queued writes on the device, so the app works
        // offline and uploads when the connection comes back.
        // Not on the web: there several open tabs compete for the browser's
        // cache, which can stall requests; the app keeps its own local copy
        // of the data anyway.
        db.settings = const Settings(
          persistenceEnabled: !kIsWeb,
          cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
        );
      } catch (_) {
        // Settings can only be set before first use; ignore if too late.
      }
    }
    return db;
  }

  User? get _user => debugUser ?? FirebaseService.instance.auth?.currentUser;

  CollectionReference<Map<String, dynamic>> _col(
    FirebaseFirestore db,
    String uid,
    String name,
  ) => db.collection('users').doc(uid).collection(name);

  static String _stateKey(String uid) => 'sync.$uid.state.v2';

  Future<void> _saveState() async {
    final String? uid = _uid;
    if (uid == null) return;
    await LocalStore.instance.writeJson(_stateKey(uid), _state.toJson());
  }

  /// Downloads changes for [user], merges them, uploads local changes and
  /// starts live listeners. Never throws: offline, the app keeps working
  /// and catches up later.
  Completer<void> _profileReady = Completer<void>()..complete();

  /// Completes once the store profile has been downloaded (or that failed)
  /// during [syncAfterSignIn]. The app waits only for this before choosing
  /// between store setup and home; the rest syncs in the background.
  Future<void> get profileReady => _profileReady.future;

  /// True once [profileReady] completed with the cloud store profile really
  /// downloaded and merged (false when offline or it timed out). New-store
  /// setup needs this before it can mark a store as set up.
  bool get profileLoaded => _profileLoaded;
  bool _profileLoaded = false;

  Future<void> syncAfterSignIn(User user) async {
    _profileReady = Completer<void>();
    _profileLoaded = false;
    try {
      await _syncAfterSignIn(user);
    } finally {
      if (!_profileReady.isCompleted) _profileReady.complete();
    }
  }

  Future<void> _syncAfterSignIn(User user) async {
    await stop();
    final FirebaseFirestore? db = _db;
    if (db == null) return;
    _uid = user.uid;
    final dynamic saved = LocalStore.instance.readJson(_stateKey(user.uid));
    _state = SyncState.fromJson(saved is Map<String, dynamic> ? saved : null);

    try {
      try {
        final DocumentSnapshot<Map<String, dynamic>> profileDoc = await db
            .collection('users')
            .doc(user.uid)
            .get()
            .timeout(_timeout);
        await _mergeProfile(profileDoc, user);
        _profileLoaded = true;
      } finally {
        if (!_profileReady.isCompleted) _profileReady.complete();
      }

      for (final String name in _collections) {
        await _pull(db, user.uid, name);
      }
      await _migrateLegacyCatalog(db, user.uid);
      _state.initialPullDone = true;
      AppData.instance.markSynced();
      await _saveState();
      lastError.value = null;
      lastSyncedAt.value = DateTime.now();
    } catch (e, st) {
      lastError.value = 'Cloud sync is unavailable right now: ${_describe(e)}';
      ErrorReporter.instance.report(e, st, context: 'Cloud sync');
    }

    await push();
    _listen(db, user.uid);
  }

  /// Stops live listeners (sign-out / account switch).
  Future<void> stop() async {
    for (final StreamSubscription s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    _uid = null;
  }

  // ---------------------------------------------------------------------------
  // Download
  // ---------------------------------------------------------------------------

  Query<Map<String, dynamic>> _changedSince(
    FirebaseFirestore db,
    String uid,
    String name,
  ) {
    final DateTime? mark = _state.marks[name];
    final CollectionReference<Map<String, dynamic>> col = _col(db, uid, name);
    // First sync: everything (older documents may lack serverUpdatedAt).
    if (mark == null) return col;
    return col.where(
      'serverUpdatedAt',
      isGreaterThan: Timestamp.fromDate(mark),
    );
  }

  Future<void> _pull(FirebaseFirestore db, String uid, String name) async {
    final QuerySnapshot<Map<String, dynamic>> snap = await _changedSince(
      db,
      uid,
      name,
    ).get().timeout(_timeout);
    _applyDocs(name, snap.docs);
  }

  void _listen(FirebaseFirestore db, String uid) {
    // The store profile (details and tills): a newer one from another
    // device replaces this device's copy straight away.
    _subs.add(
      db.collection('users').doc(uid).snapshots().listen(
        (doc) {
          if (_uid != uid || doc.metadata.hasPendingWrites) return;
          final dynamic raw = doc.data()?['storeProfile'];
          if (raw is! Map) return;
          final StoreProfile remote = StoreProfile.fromJson(
            Map<String, dynamic>.from(raw),
          );
          final StoreProfile local = StoreProfileState.current;
          final bool newer = (remote.updatedAt ?? DateTime(2000)).isAfter(
            local.updatedAt ?? DateTime(2000),
          );
          if (!remote.setupComplete || !newer) return;
          AppData.instance.applyRemoteProfile(remote).then((_) {
            AppData.instance.notifyRemoteChange();
          });
        },
        onError: (Object e) {
          lastError.value = 'Live sync stopped: ${_describe(e)}';
        },
      ),
    );
    for (final String name in _collections) {
      final Query<Map<String, dynamic>> query = _state.marks[name] == null
          ? _col(db, uid, name)
          : _changedSince(db, uid, name);
      _subs.add(
        query.snapshots().listen(
          (snap) {
            if (_uid != uid) return;
            final docs = [
              for (final change in snap.docChanges)
                if (change.type != DocumentChangeType.removed &&
                    !change.doc.metadata.hasPendingWrites)
                  change.doc,
            ];
            if (docs.isEmpty) return;
            if (_applyDocs(name, docs)) {
              AppData.instance.notifyRemoteChange();
            }
            _saveState();
            lastSyncedAt.value = DateTime.now();
          },
          onError: (Object e) {
            lastError.value = 'Live sync stopped: ${_describe(e)}';
          },
        ),
      );
    }
  }

  /// Applies downloaded documents. Returns true when local data changed.
  bool _applyDocs(
    String name,
    List<DocumentSnapshot<Map<String, dynamic>>> docs,
  ) {
    bool changed = false;
    final List<Map<String, dynamic>> sales = [];
    final List<CashEntry> cash = [];
    for (final doc in docs) {
      final Map<String, dynamic>? data = doc.data();
      if (data == null) continue;
      final dynamic ts = data['serverUpdatedAt'];
      if (ts is Timestamp) {
        final DateTime t = ts.toDate();
        final DateTime? mark = _state.marks[name];
        if (mark == null || t.isAfter(mark)) _state.marks[name] = t;
      } else {
        _state.marks.putIfAbsent(name, () => DateTime(2000));
      }

      switch (name) {
        case 'products':
          changed |= _applyCatalogRow(
            list: Products.products,
            idKey: SyncLogic.productIdKey,
            counterKey: 'stock',
            base: _state.stockBase,
            fps: _state.productFp,
            id: doc.id,
            data: data,
          );
        case 'discounts':
          changed |= _applyCatalogRow(
            list: Discounts.discounts,
            idKey: SyncLogic.discountIdKey,
            counterKey: 'remainingUses',
            base: _state.usesBase,
            fps: _state.discountFp,
            id: doc.id,
            data: data,
          );
        case 'sales':
        case 'saleRevisions':
          final dynamic sale = _decode(data['json']);
          if (sale is Map<String, dynamic>) sales.add(sale);
        case 'cashEntries':
          final dynamic json = _decode(data['json']);
          final CashEntry? e = json is Map ? CashEntry.fromJson(json) : null;
          if (e != null) {
            cash.add(e);
            _state.cashIds.add(e.id);
          }
      }
    }
    if (sales.isNotEmpty) changed |= _applySales(sales);
    if (cash.isNotEmpty) {
      final int before = CashBook.instance.entries.value.length;
      CashBook.instance.mergeRemote(cash);
      changed |= CashBook.instance.entries.value.length != before;
    }
    return changed;
  }

  bool _applyCatalogRow({
    required List list,
    required String idKey,
    required String counterKey,
    required Map<String, int> base,
    required Map<String, String> fps,
    required String id,
    required Map<String, dynamic> data,
  }) {
    int idx = list.indexWhere((r) => r is Map && r[idKey] == id);

    if (data['deleted'] == true) {
      fps.remove(id);
      base.remove(id);
      if (idx == -1) return false;
      list.removeAt(idx);
      return true;
    }

    final dynamic decoded = _decode(data['json']);
    if (decoded is! Map) return false;
    final Map<String, dynamic> remote = Map<String, dynamic>.from(decoded)
      ..[idKey] = id;
    final bool hasCounter = data.containsKey(counterKey);
    final int cloudCount = ProductPricingHelper.toInt(data[counterKey]);

    // A row created on this device before it ever synced may already exist
    // with another id: match it by barcode and take the cloud id.
    if (idx == -1) {
      final String barcode = remote['barcode']?.toString().trim() ?? '';
      if (barcode.isNotEmpty) {
        idx = list.indexWhere(
          (r) =>
              r is Map &&
              (r['barcode']?.toString().trim() ?? '') == barcode &&
              !fps.containsKey(r[idKey]?.toString() ?? ''),
        );
        if (idx != -1) (list[idx] as Map)[idKey] = id;
      }
    }

    if (idx == -1) {
      list.add({
        ...remote,
        if (hasCounter) counterKey: cloudCount,
        'isSelected': false,
      });
      fps[id] = SyncLogic.fingerprint(remote);
      if (hasCounter) base[id] = cloudCount;
      return true;
    }

    final Map local = list[idx] as Map;
    final int localCount = ProductPricingHelper.toInt(local[counterKey]);
    final int merged = hasCounter
        ? SyncLogic.mergeCounter(
            local: localCount,
            baseline: base[id],
            cloud: cloudCount,
          )
        : localCount;

    bool changed = merged != localCount;
    if (SyncLogic.remoteFieldsWin(
      local: local,
      remote: remote,
      lastSyncedFingerprint: fps[id],
    )) {
      final Map<String, dynamic> replaced = {
        ...remote,
        counterKey: merged,
        'isSelected': local['isSelected'] ?? false,
        if (local.containsKey('quantity')) 'quantity': local['quantity'],
      };
      changed |= SyncLogic.fingerprint(local) != SyncLogic.fingerprint(replaced);
      list[idx] = replaced;
      fps[id] = SyncLogic.fingerprint(replaced);
    } else {
      local[counterKey] = merged;
    }
    if (hasCounter) base[id] = cloudCount;
    return changed;
  }

  bool _applySales(List<Map<String, dynamic>> incoming) {
    final List<dynamic> history = List<dynamic>.from(
      History.historyNotifier.value,
    );
    final Map<String, int> indexById = {
      for (int i = 0; i < history.length; i++)
        if (history[i] is Map) saleId(history[i] as Map): i,
    };
    bool changed = false;
    for (final Map<String, dynamic> sale in incoming) {
      final String id = saleId(sale);
      final int rev = SyncLogic.revisionOf(sale);
      final int known = _state.saleRev[id] ?? -1;
      if (rev > known) _state.saleRev[id] = rev;
      final int? idx = indexById[id];
      if (idx == null) {
        history.add(sale);
        indexById[id] = history.length - 1;
        changed = true;
      } else if (SyncLogic.incomingSaleWins(history[idx] as Map, sale)) {
        history[idx] = sale;
        changed = true;
      }
    }
    if (changed) {
      history.sort((a, b) => _soldAt(b).compareTo(_soldAt(a)));
      History.historyNotifier.value = history;
    }
    return changed;
  }

  /// Older shops kept the whole catalogue in `data/catalog`. A device that
  /// finds no products in the new layout imports it once; the next upload
  /// then stores it as one document per product.
  Future<void> _migrateLegacyCatalog(FirebaseFirestore db, String uid) async {
    if (_state.legacyChecked) return;
    final DocumentSnapshot<Map<String, dynamic>> doc = await _col(
      db,
      uid,
      'data',
    ).doc('catalog').get().timeout(_timeout);
    _state.legacyChecked = true;
    final dynamic catalog = _decode(doc.data()?['json']);
    if (catalog is! Map<String, dynamic>) return;
    final bool cloudHasProducts = _state.productFp.isNotEmpty;
    if (cloudHasProducts) return;
    final bool localEmpty = Products.products.isEmpty;
    if (!localEmpty) return; // this device's catalogue will be uploaded
    AppData.instance.applySnapshot({
      'products': catalog['products'],
      'discounts': catalog['discounts'],
      if (catalog['currencyCode'] != null)
        'currencyCode': catalog['currencyCode'],
    });
    AppData.instance.notifyRemoteChange();
  }

  // ---------------------------------------------------------------------------
  // Upload
  // ---------------------------------------------------------------------------

  /// Uploads everything changed on this device since the last sync.
  Future<void> push() async {
    final String? uid = _uid;
    final FirebaseFirestore? db = _db;
    final User? user = _user;
    if (uid == null || db == null || user == null || user.uid != uid) return;
    if (_pushing) {
      _pushAgain = true;
      return;
    }
    _pushing = true;
    try {
      final List<Future<void> Function()> writes = [];
      final String now = DateTime.now().toIso8601String();

      if (_state.initialPullDone) {
        SyncLogic.ensureIds(Products.products, SyncLogic.productIdKey, 'p');
        SyncLogic.ensureIds(Discounts.discounts, SyncLogic.discountIdKey, 'd');
        _queueCatalog(
          writes: writes,
          col: _col(db, uid, 'products'),
          list: Products.products,
          idKey: SyncLogic.productIdKey,
          counterKey: 'stock',
          base: _state.stockBase,
          fps: _state.productFp,
          now: now,
        );
        _queueCatalog(
          writes: writes,
          col: _col(db, uid, 'discounts'),
          list: Discounts.discounts,
          idKey: SyncLogic.discountIdKey,
          counterKey: 'remainingUses',
          base: _state.usesBase,
          fps: _state.discountFp,
          now: now,
        );
      }
      _queueSales(writes, db, uid);
      _queueCash(writes, db, uid);
      if (writes.isEmpty) return;

      // Remember what is being uploaded before the writes are queued, so a
      // crash can never upload the same stock change twice.
      await _saveState();
      final List<Future<void>> pending = [for (final w in writes) w()];
      unawaited(
        Future.wait(pending)
            .then((_) {
              lastSyncedAt.value = DateTime.now();
              lastError.value = null;
            })
            .catchError((Object e) {
              lastError.value = 'Cloud backup pending: ${_describe(e)}';
            }),
      );
    } catch (e) {
      lastError.value = 'Cloud backup pending: ${_describe(e)}';
    } finally {
      _pushing = false;
      if (_pushAgain) {
        _pushAgain = false;
        unawaited(push());
      }
    }
  }

  void _queueCatalog({
    required List<Future<void> Function()> writes,
    required CollectionReference<Map<String, dynamic>> col,
    required List list,
    required String idKey,
    required String counterKey,
    required Map<String, int> base,
    required Map<String, String> fps,
    required String now,
  }) {
    final Set<String> seen = {};
    for (final dynamic raw in list) {
      if (raw is! Map) continue;
      final String id = raw[idKey]?.toString() ?? '';
      if (id.isEmpty) continue;
      seen.add(id);
      final Map<String, dynamic> update = {};

      final String fp = SyncLogic.fingerprint(raw);
      if (fp != fps[id]) {
        raw['updatedAt'] = now;
        update['json'] = AppJson.encode(SyncLogic.catalogueFields(raw));
        update['updatedAt'] = now;
        update['deleted'] = false;
        fps[id] = fp;
      }

      if (raw.containsKey(counterKey)) {
        final int local = ProductPricingHelper.toInt(raw[counterKey]);
        final int? known = base[id];
        if (known == null) {
          update[counterKey] = local; // new in the cloud
          base[id] = local;
        } else {
          final int delta = SyncLogic.counterDelta(
            local: local,
            baseline: known,
          );
          if (delta != 0) {
            update[counterKey] = FieldValue.increment(delta);
            base[id] = local;
          }
        }
      }

      if (update.isNotEmpty) {
        update['serverUpdatedAt'] = FieldValue.serverTimestamp();
        writes.add(() => col.doc(id).set(update, SetOptions(merge: true)));
      }
    }

    // Deleted on this device: leave a marker so other devices remove it too.
    for (final String id in fps.keys.toList()) {
      if (seen.contains(id)) continue;
      fps.remove(id);
      base.remove(id);
      writes.add(
        () => col.doc(id).set({
          'deleted': true,
          'updatedAt': now,
          'serverUpdatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true)),
      );
    }
  }

  void _queueSales(
    List<Future<void> Function()> writes,
    FirebaseFirestore db,
    String uid,
  ) {
    final String device = SyncLogic.deviceCode(LocalStore.instance.deviceId);
    for (final dynamic raw in History.historyNotifier.value) {
      if (raw is! Map) continue;
      final String id = saleId(raw);
      final int rev = SyncLogic.revisionOf(raw);
      final int? known = _state.saleRev[id];
      if (known != null && rev <= known) continue;
      _state.saleRev[id] = rev;
      final Map<String, dynamic> doc = {
        'saleId': id,
        'revision': rev,
        'json': AppJson.encode(raw),
        'completedAt': Timestamp.fromDate(_soldAt(raw)),
        'updatedAt': raw['updatedAt']?.toString(),
        'serverUpdatedAt': FieldValue.serverTimestamp(),
      };
      if (known == null) {
        // First upload of this sale: create its document (never updated).
        writes.add(() => _col(db, uid, 'sales').doc(id).set(doc));
      } else {
        // A later change: a new revision document beside the sale.
        writes.add(
          () => _col(
            db,
            uid,
            'saleRevisions',
          ).doc('${id}_r${rev}_$device').set(doc),
        );
      }
    }
  }

  void _queueCash(
    List<Future<void> Function()> writes,
    FirebaseFirestore db,
    String uid,
  ) {
    for (final CashEntry e in CashBook.instance.entries.value) {
      if (_state.cashIds.contains(e.id)) continue;
      _state.cashIds.add(e.id);
      writes.add(
        () => _col(db, uid, 'cashEntries').doc(e.id).set({
          'json': AppJson.encode(e.toJson()),
          'type': e.type.name,
          'deviceId': e.deviceId,
          'at': Timestamp.fromDate(e.at),
          'serverUpdatedAt': FieldValue.serverTimestamp(),
        }),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Store profile
  // ---------------------------------------------------------------------------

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

  Future<void> _onProfileSaved(String namespace, StoreProfile profile) async {
    final FirebaseFirestore? db = _db;
    final User? user = _user;
    if (db == null || user == null || user.uid != namespace) return;
    try {
      await db
          .collection('users')
          .doc(user.uid)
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

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  /// Stable id for a sale: checkout ids, else the receipt barcode/number.
  static String saleId(Map sale) => SyncLogic.saleId(sale);

  static DateTime _soldAt(Map sale) {
    final dynamic v = sale['completedAt'] ?? sale['originalDate'];
    if (v is DateTime) return v;
    return DateTime.tryParse(v?.toString() ?? '') ?? DateTime(2000);
  }

  static dynamic _decode(dynamic json) {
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
