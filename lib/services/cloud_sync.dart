import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shopkeeper/cashbook/cash_book.dart';
import 'package:shopkeeper/cashbook/cash_entry.dart';
import 'package:shopkeeper/members/membership.dart';
import 'package:shopkeeper/payments/payment_methods.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/error_reporter.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/json_codec.dart';
import 'package:shopkeeper/services/local_store.dart';
import 'package:shopkeeper/sync/cleanup_marks.dart';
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
  final Map<String, String> memberFp = {};
  final Map<String, String> categoryFp = {};

  /// Highest sale revision uploaded or downloaded, per sale id.
  final Map<String, int> saleRev = {};

  /// Cash book entries already in the cloud.
  final Set<String> cashIds = {};

  /// The payment methods document last uploaded or downloaded.
  String paymentMethodsFp = '';

  /// The membership policy document last uploaded or downloaded.
  String membershipPolicyFp = '';

  /// Per collection: the newest server timestamp already downloaded.
  final Map<String, DateTime> marks = {};

  /// The cloud catalogue has been downloaded at least once (until then this
  /// device must not upload stock levels, which could overwrite others').
  bool initialPullDone = false;
  bool legacyChecked = false;

  /// Sales and cash book entries the owner deleted (all devices).
  CleanupMarks cleanup = CleanupMarks();

  /// This device deleted records whose cloud documents may not all be gone
  /// yet (e.g. it was offline): finish on the next sync.
  bool cleanupPending = false;

  Map<String, dynamic> toJson() => {
    'stockBase': stockBase,
    'usesBase': usesBase,
    'productFp': productFp,
    'discountFp': discountFp,
    'memberFp': memberFp,
    'categoryFp': categoryFp,
    'saleRev': saleRev,
    'cashIds': cashIds.toList(),
    'paymentMethodsFp': paymentMethodsFp,
    'membershipPolicyFp': membershipPolicyFp,
    'marks': {for (final e in marks.entries) e.key: e.value.toIso8601String()},
    'initialPullDone': initialPullDone,
    'legacyChecked': legacyChecked,
    'cleanup': cleanup.toJson(),
    'cleanupPending': cleanupPending,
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
    strings('memberFp', s.memberFp);
    strings('categoryFp', s.categoryFp);
    ints('saleRev', s.saleRev);
    final dynamic ids = json['cashIds'];
    if (ids is List) s.cashIds.addAll(ids.map((e) => e.toString()));
    s.paymentMethodsFp = json['paymentMethodsFp']?.toString() ?? '';
    s.membershipPolicyFp = json['membershipPolicyFp']?.toString() ?? '';
    final dynamic marks = json['marks'];
    if (marks is Map) {
      for (final e in marks.entries) {
        final DateTime? t = DateTime.tryParse(e.value.toString());
        if (t != null) s.marks[e.key.toString()] = t;
      }
    }
    s.initialPullDone = json['initialPullDone'] == true;
    s.legacyChecked = json['legacyChecked'] == true;
    s.cleanup = CleanupMarks.fromJson(json['cleanup']);
    s.cleanupPending = json['cleanupPending'] == true;
    return s;
  }
}

/// Keeps the shop's operational data in sync with its store database (the
/// shop's own Firebase project), safely across several
/// devices. (Store details and tills live in the Shopkeeper database; see
/// ShopkeeperAccounts.)
///
/// Layout under `users/{uid}`:
///
///     products/{productId}       one per product; `stock` is an atomic counter
///     discounts/{discountId}     one per discount; `remainingUses` counter
///     sales/{saleId}             append-only: the sale as first synced
///     saleRevisions/{id}         append-only: each later version of a sale
///     cashEntries/{entryId}      append-only cash book entries
///     members/{memberId}         one per membership card (m-… barcode)
///     productCategories/{id}    one per product category (id from the name)
///     settings/paymentMethods    the payment methods (whole list, newest wins)
///     settings/membershipPolicy  minimum spend / period (newest wins)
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
    'members',
    'productCategories',
    'sales',
    'saleRevisions',
    'cashEntries',
    'settings',
  ];

  final ValueNotifier<String?> lastError = ValueNotifier<String?>(null);
  final ValueNotifier<DateTime?> lastSyncedAt = ValueNotifier<DateTime?>(null);

  String? _uid;

  /// Bumped by every start and stop, so a sync still running for an old
  /// session (e.g. after a quick account switch) never attaches to the new
  /// one.
  int _generation = 0;

  /// The local account the synced data belongs to (the Shopkeeper account
  /// id), which differs from the user id inside the store project.
  String? _namespace;
  SyncState _state = SyncState();
  final List<StreamSubscription> _subs = [];
  bool _pushing = false;
  bool _pushAgain = false;
  final Set<FirebaseFirestore> _configured = {};

  /// Hooks into [AppData] so every local save is also uploaded.
  void attach() {
    AppData.instance.onSnapshotSaved = (namespace, _) async {
      if (namespace == _namespace) await push();
    };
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

  /// Downloads changes for the store database user [user], merges them
  /// into the account [namespace], uploads local changes and starts live
  /// listeners. Never throws: offline, the app keeps working and catches up
  /// later.
  Future<void> syncAfterSignIn(User user, {required String namespace}) async {
    await stop();
    final int generation = ++_generation;
    final FirebaseFirestore? db = _db;
    if (db == null) return;
    _uid = user.uid;
    _namespace = namespace;
    final dynamic saved = LocalStore.instance.readJson(_stateKey(user.uid));
    _state = SyncState.fromJson(saved is Map<String, dynamic> ? saved : null);

    try {
      for (final String name in _collections) {
        await _pull(db, user.uid, name);
        if (generation != _generation) return; // stopped meanwhile
      }
      await _migrateLegacyCatalog(db, user.uid);
      _state.initialPullDone = true;
      await _saveState();
      lastError.value = null;
      lastSyncedAt.value = DateTime.now();
    } catch (e, st) {
      lastError.value = 'Cloud sync is unavailable right now: ${_describe(e)}';
      ErrorReporter.instance.report(e, st, context: 'Cloud sync');
    }

    if (generation != _generation) return;
    await push();
    if (generation != _generation) return;
    _listen(db, user.uid);
    // Finish removing deleted records from the cloud: old ones another
    // device uploaded meanwhile, or ones this device couldn't delete before.
    if (!_state.cleanup.isEmpty) {
      unawaited(
        _deleteCovered(
          db,
          user.uid,
          _state.cleanup,
          includeIds: _state.cleanupPending,
        ).then((error) async {
          if (error == null && _uid == user.uid) {
            _state.cleanupPending = false;
            await _saveState();
          }
        }),
      );
    }
  }

  /// Whether an account is syncing right now.
  bool get active => _uid != null;

  /// After a backup was restored on this device: forgets what was synced
  /// and merges this device's data with the cloud again from scratch, so
  /// the restored data is uploaded and nothing the cloud holds is lost.
  /// Does nothing when no account is syncing.
  Future<void> resyncAfterRestore() async {
    final String? uid = _uid;
    final String? namespace = _namespace;
    final User? user = _user;
    if (uid == null || namespace == null || user == null || user.uid != uid) {
      return;
    }
    await LocalStore.instance.writeJson(_stateKey(uid), null);
    await syncAfterSignIn(user, namespace: namespace);
  }

  /// Stops live listeners (sign-out / account switch).
  Future<void> stop() async {
    _generation++;
    final List<StreamSubscription> subs = List.of(_subs);
    _subs.clear();
    for (final StreamSubscription s in subs) {
      await s.cancel();
    }
    _uid = null;
    _namespace = null;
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
    if (_uid != uid) return; // stopped or switched while downloading
    _applyDocs(name, snap.docs);
  }

  void _listen(FirebaseFirestore db, String uid) {
    for (final String name in _collections) {
      final Query<Map<String, dynamic>> query = _state.marks[name] == null
          ? _col(db, uid, name)
          : _changedSince(db, uid, name);
      _subs.add(
        query.snapshots().listen(
          (snap) {
            if (_uid != uid) return;
            // Another account (or the demo) is open on this device: leave
            // the change for the next sync of this account.
            if (AppData.instance.namespace != _namespace) return;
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
        case 'members':
          changed |= _applyCatalogRow(
            list: Members.members,
            idKey: Membership.idKey,
            counterKey: _noCounter,
            base: <String, int>{},
            fps: _state.memberFp,
            id: doc.id,
            data: data,
          );
        case 'productCategories':
          final bool here = _applyCatalogRow(
            list: ProductCategories.records,
            idKey: ProductCategories.idKey,
            counterKey: _noCounter,
            base: <String, int>{},
            fps: _state.categoryFp,
            id: doc.id,
            data: data,
          );
          if (here) ProductCategories.changed.value++;
          changed |= here;
        case 'sales':
        case 'saleRevisions':
          final dynamic sale = _decode(data['json']);
          if (sale is Map<String, dynamic>) sales.add(sale);
        case 'cashEntries':
          final dynamic json = _decode(data['json']);
          final CashEntry? e = json is Map ? CashEntry.fromJson(json) : null;
          if (e != null && !_state.cleanup.coversCash(e.id, e.at)) {
            cash.add(e);
            _state.cashIds.add(e.id);
          }
        case 'settings':
          if (doc.id == paymentMethodsDoc) {
            changed |= _applyPaymentMethods(data);
          } else if (doc.id == membershipPolicyDoc) {
            changed |= _applyMembershipPolicy(data);
          } else if (doc.id == dataCleanupDoc) {
            changed |= _applyCleanup(data);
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
        if (hasCounter || local.containsKey(counterKey)) counterKey: merged,
        'isSelected': local['isSelected'] ?? false,
        if (local.containsKey('quantity')) 'quantity': local['quantity'],
      };
      changed |=
          SyncLogic.fingerprint(local) != SyncLogic.fingerprint(replaced);
      list[idx] = replaced;
      fps[id] = SyncLogic.fingerprint(replaced);
    } else if (hasCounter || local.containsKey(counterKey)) {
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
      if (_state.cleanup.coversSale(id, _soldAt(sale))) continue;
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
    // Never upload another account's data (e.g. right after switching).
    if (AppData.instance.namespace != _namespace) return;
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
        SyncLogic.ensureIds(Members.members, Membership.idKey, 'm');
        _queueCatalog(
          writes: writes,
          col: _col(db, uid, 'members'),
          list: Members.members,
          idKey: Membership.idKey,
          counterKey: _noCounter,
          base: <String, int>{},
          fps: _state.memberFp,
          now: now,
        );
        _queueCatalog(
          writes: writes,
          col: _col(db, uid, 'productCategories'),
          list: ProductCategories.records,
          idKey: ProductCategories.idKey,
          counterKey: _noCounter,
          base: <String, int>{},
          fps: _state.categoryFp,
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
      // After the first download, so another device's list isn't replaced
      // by this device's untouched defaults.
      if (_state.initialPullDone) {
        _queuePaymentMethods(writes, db, uid);
        _queueMembershipPolicy(writes, db, uid);
      }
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
      if (_state.cleanup.coversSale(id, _soldAt(raw))) continue;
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

  // ---------------------------------------------------------------------------
  // Payment methods (settings/paymentMethods): the whole list, newest wins
  // ---------------------------------------------------------------------------

  /// Document id of the store's payment methods in `settings`.
  static const String paymentMethodsDoc = 'paymentMethods';

  void _queuePaymentMethods(
    List<Future<void> Function()> writes,
    FirebaseFirestore db,
    String uid,
  ) {
    final String encoded = PaymentMethods.encode();
    if (encoded == _state.paymentMethodsFp) return;
    _state.paymentMethodsFp = encoded;
    writes.add(
      () => _col(db, uid, 'settings').doc(paymentMethodsDoc).set({
        'json': encoded,
        'updatedAt': PaymentMethods.updatedAt.toUtc().toIso8601String(),
        'serverUpdatedAt': FieldValue.serverTimestamp(),
      }),
    );
  }

  /// Applies the payment methods from the store database when they are
  /// newer than this device's (an untouched default list always loses).
  bool _applyPaymentMethods(Map<String, dynamic> data) {
    final String encoded = data['json']?.toString() ?? '';
    final (List<PaymentMethod>, DateTime)? remote = PaymentMethods.decode(
      encoded,
    );
    if (remote == null) return false;
    _state.paymentMethodsFp = encoded;
    final bool newer = remote.$2.isAfter(PaymentMethods.updatedAt);
    if (!newer || PaymentMethods.encode() == encoded) return false;
    PaymentMethods.load(remote.$1, remote.$2);
    AppData.instance.saveSoon(); // keep it on this device too
    return true;
  }

  // ---------------------------------------------------------------------------
  // Membership policy (settings/membershipPolicy): newest wins
  // ---------------------------------------------------------------------------

  static const String membershipPolicyDoc = 'membershipPolicy';

  /// Members have no synced counter.
  static const String _noCounter = '_noCounter';

  void _queueMembershipPolicy(
    List<Future<void> Function()> writes,
    FirebaseFirestore db,
    String uid,
  ) {
    final MembershipPolicy rule = Membership.policy.value;
    // An untouched default never overwrites another device's policy.
    if (rule.updatedAt == MembershipPolicy.unsetStamp) return;
    final String encoded = rule.encode();
    if (encoded == _state.membershipPolicyFp) return;
    _state.membershipPolicyFp = encoded;
    writes.add(
      () => _col(db, uid, 'settings').doc(membershipPolicyDoc).set({
        'json': encoded,
        'updatedAt': rule.updatedAt.toUtc().toIso8601String(),
        'serverUpdatedAt': FieldValue.serverTimestamp(),
      }),
    );
  }

  bool _applyMembershipPolicy(Map<String, dynamic> data) {
    final String encoded = data['json']?.toString() ?? '';
    final MembershipPolicy? remote = MembershipPolicy.decode(encoded);
    if (remote == null) return false;
    _state.membershipPolicyFp = encoded;
    if (!remote.updatedAt.isAfter(Membership.policy.value.updatedAt)) {
      return false;
    }
    Membership.policy.value = remote;
    AppData.instance.saveSoon();
    return true;
  }

  void _queueCash(
    List<Future<void> Function()> writes,
    FirebaseFirestore db,
    String uid,
  ) {
    for (final CashEntry e in CashBook.instance.entries.value) {
      if (_state.cashIds.contains(e.id)) continue;
      if (_state.cleanup.coversCash(e.id, e.at)) continue;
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
  // Data cleanup (settings/dataCleanup): deleted sales and cash book entries
  // ---------------------------------------------------------------------------

  /// Cash book entries made before this were deleted by the owner; a new
  /// entry dated earlier would not be kept.
  DateTime? get cashDeletedBefore => _state.cleanup.cashBefore;

  /// Document id of the cleanup marks in `settings`.
  static const String dataCleanupDoc = 'dataCleanup';

  /// Removes the sales and cash book entries [marks] cover from this
  /// device's data. Returns true when anything was removed.
  static bool removeCoveredLocally(CleanupMarks marks) {
    if (marks.isEmpty) return false;
    bool changed = false;
    final List<dynamic> history = History.historyNotifier.value;
    final List<dynamic> kept = [
      for (final dynamic s in history)
        if (s is! Map || !marks.coversSale(saleId(s), _soldAt(s))) s,
    ];
    if (kept.length != history.length) {
      History.historyNotifier.value = kept;
      changed = true;
    }
    changed |=
        CashBook.instance.removeWhere((e) => marks.coversCash(e.id, e.at)) > 0;
    return changed;
  }

  bool _applyCleanup(Map<String, dynamic> data) {
    final CleanupMarks remote = CleanupMarks.fromJson(_decode(data['json']));
    _state.cleanup.mergeFrom(remote);
    return removeCoveredLocally(_state.cleanup);
  }

  /// Records that the owner deleted the records [added] covers: shares the
  /// marks with every device and deletes the documents from the store
  /// database. Returns null when the cloud is up to date, else why not (the
  /// rest is finished on a later sync). Does nothing when not syncing.
  Future<String?> recordCleanup(CleanupMarks added) async {
    final String? uid = _uid;
    final FirebaseFirestore? db = _db;
    if (uid == null || db == null) return null;
    _state.cleanup.mergeFrom(added);
    _state.cleanupPending = true;
    for (final String id in added.saleIds) {
      _state.saleRev.remove(id);
    }
    _state.cashIds.removeAll(added.cashIds);
    await _saveState();
    try {
      await _col(db, uid, 'settings')
          .doc(dataCleanupDoc)
          .set({
            'json': _state.cleanup.encode(),
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
            'serverUpdatedAt': FieldValue.serverTimestamp(),
          })
          .timeout(_timeout);
    } catch (e) {
      return lastError.value = 'Cleanup not synced yet: ${_describe(e)}';
    }
    final String? error = await _deleteCovered(db, uid, added);
    if (error == null && _uid == uid) {
      _state.cleanupPending = false;
      await _saveState();
    }
    return error;
  }

  /// Deletes the cloud documents [marks] cover. With [includeIds] false
  /// only the date cut-offs are applied (cheap: finds just the leftovers).
  Future<String?> _deleteCovered(
    FirebaseFirestore db,
    String uid,
    CleanupMarks marks, {
    bool includeIds = true,
  }) async {
    try {
      final List<DocumentReference<Map<String, dynamic>>> refs = [];
      Future<void> addQuery(Query<Map<String, dynamic>> q) async {
        final snap = await q.get().timeout(_timeout);
        refs.addAll(snap.docs.map((d) => d.reference));
      }

      final DateTime? sales = marks.salesBefore;
      if (sales != null) {
        final Timestamp t = Timestamp.fromDate(sales);
        await addQuery(
          _col(db, uid, 'sales').where('completedAt', isLessThan: t),
        );
        await addQuery(
          _col(db, uid, 'saleRevisions').where('completedAt', isLessThan: t),
        );
      }
      final DateTime? cash = marks.cashBefore;
      if (cash != null) {
        await addQuery(
          _col(
            db,
            uid,
            'cashEntries',
          ).where('at', isLessThan: Timestamp.fromDate(cash)),
        );
      }
      if (includeIds) {
        for (final String id in marks.saleIds) {
          refs.add(_col(db, uid, 'sales').doc(id));
          await addQuery(
            _col(db, uid, 'saleRevisions').where('saleId', isEqualTo: id),
          );
        }
        for (final String id in marks.cashIds) {
          refs.add(_col(db, uid, 'cashEntries').doc(id));
        }
      }
      // Batches of at most 500 writes.
      for (int i = 0; i < refs.length; i += 400) {
        final WriteBatch batch = db.batch();
        for (final ref in refs.skip(i).take(400)) {
          batch.delete(ref);
        }
        await batch.commit().timeout(_timeout);
      }
      return null;
    } catch (e) {
      return lastError.value =
          'Some deleted records are still in the cloud: ${_describe(e)}. '
          'They are removed on the next sync.';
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
