import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shopkeeper/models/firebase_user_config.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/services/auth_service.dart';
import 'package:shopkeeper/services/firebase_service.dart';
import 'package:shopkeeper/services/store_profile.dart';

/// A Shopkeeper account, as kept in the Shopkeeper database
/// (`users/{uid}` in the app's own Firebase project).
@immutable
class ShopkeeperAccount {
  const ShopkeeperAccount({
    required this.uid,
    required this.profile,
    this.email = '',
    this.displayName = '',
    this.storeSetupComplete = false,
    this.storeDatabases = const {},
    this.legacyPaymentMethods = const [],
    this.deletionRequestedAt,
  });

  final String uid;
  final String email;
  final String displayName;

  /// Store details and tills.
  final StoreProfile profile;
  final bool storeSetupComplete;

  /// The store database settings per platform ("web", "android"), so a new
  /// device of the shop connects on its own after sign-in.
  final Map<String, FirebaseUserConfig> storeDatabases;

  /// Payment methods an older version kept here (`appSettings`). They now
  /// live in the store database; this is read once to move them there.
  final List<String> legacyPaymentMethods;

  /// When the owner asked (in Profile → Account) for this account and its
  /// store data to be deleted; null when not asked. The developer deletes
  /// it within 30 days (see docs/PLAY_RELEASE.md).
  final DateTime? deletionRequestedAt;

  bool get deletionRequested => deletionRequestedAt != null;

  /// This Google account already has a store.
  bool get isRegistered => storeSetupComplete || profile.setupComplete;

  FirebaseUserConfig? get storeDatabaseHere =>
      storeDatabaseFor(ShopkeeperAccounts.platformKey);

  /// The store database settings for [platform] ("web", "android",
  /// "windows", …). A platform's own saved settings win; otherwise Android
  /// and the desktop apps use the store project's Web app settings, so a
  /// new device connects on its own after sign-in.
  FirebaseUserConfig? storeDatabaseFor(String platform) {
    final FirebaseUserConfig? own = storeDatabases[platform];
    if (own != null) return own;
    return webFallbackPlatforms.contains(platform)
        ? storeDatabases['web']
        : null;
  }

  /// Platforms that can use the web store database settings.
  static const Set<String> webFallbackPlatforms = {
    'android',
    'windows',
    'macos',
    'linux',
  };

  /// True when [platform] has no settings of its own and uses the web ones.
  bool usesWebFallback(String platform) =>
      storeDatabases[platform] == null &&
      webFallbackPlatforms.contains(platform) &&
      storeDatabases['web'] != null;

  factory ShopkeeperAccount.fromData(String uid, Map<String, dynamic> data) {
    final dynamic rawProfile = data['storeProfile'];
    final dynamic rawDbs = data['storeDatabases'];
    final dynamic rawSettings = data['appSettings'];
    final dynamic rawDeletion = data[ShopkeeperAccounts.deletionRequestedKey];
    return ShopkeeperAccount(
      uid: uid,
      email: data['email']?.toString() ?? '',
      displayName: data['displayName']?.toString() ?? '',
      profile: rawProfile is Map
          ? StoreProfile.fromJson(Map<String, dynamic>.from(rawProfile))
          : const StoreProfile(),
      storeSetupComplete: data['storeSetupComplete'] == true,
      storeDatabases: {
        if (rawDbs is Map)
          for (final MapEntry e in rawDbs.entries)
            if (e.value is Map)
              e.key.toString(): FirebaseUserConfig.fromJson(
                Map<String, dynamic>.from(e.value as Map),
              ),
      },
      legacyPaymentMethods: [
        if (rawSettings is Map && rawSettings['paymentMethods'] is List)
          for (final dynamic m in rawSettings['paymentMethods'] as List)
            if (m.toString().trim().isNotEmpty) m.toString(),
      ],
      deletionRequestedAt: rawDeletion is Timestamp
          ? rawDeletion.toDate()
          : rawDeletion is DateTime
          ? rawDeletion
          : DateTime.tryParse(rawDeletion?.toString() ?? ''),
    );
  }
}

/// Setup tried to register a Google account that already has a store.
class DuplicateAccountFailure extends AuthFailure {
  const DuplicateAccountFailure({required this.email, required this.storeName})
    : super(
        'This Google account is already registered with a Shopkeeper store.',
      );

  final String email;
  final String storeName;
}

/// The Shopkeeper database: accounts (user, store profile, tills, store
/// database settings). Store data (products, discounts, sales, cash book,
/// payment methods) is never written here; that goes to the store database
/// through CloudSync.
class ShopkeeperAccounts {
  ShopkeeperAccounts._();
  static final ShopkeeperAccounts instance = ShopkeeperAccounts._();

  static const Duration _timeout = Duration(seconds: 20);

  /// Set on the account document when the owner asks for deletion.
  static const String deletionRequestedKey = 'deletionRequestedAt';

  /// Key for this device's platform in [ShopkeeperAccount.storeDatabases].
  static String get platformKey =>
      kIsWeb ? 'web' : defaultTargetPlatform.name.toLowerCase();

  /// Test hook: an in-memory Firestore for the Shopkeeper database.
  @visibleForTesting
  FirebaseFirestore? debugFirestore;

  FirebaseFirestore? get _db =>
      debugFirestore ?? FirebaseService.instance.registryFirestore;

  final ValueNotifier<String?> lastError = ValueNotifier<String?>(null);

  String? _uid;
  StreamSubscription? _sub;

  /// The account whose profile changes are saved and listened to.
  String? get activeUid => _uid;

  DocumentReference<Map<String, dynamic>> _doc(FirebaseFirestore db, String uid) =>
      db.collection('users').doc(uid);

  FirebaseFirestore _requireDb() {
    final FirebaseFirestore? db = _db;
    if (db == null) {
      throw const AuthFailure('The Shopkeeper database is not available.');
    }
    return db;
  }

  /// The account for [uid], or null when this Google account has never
  /// been registered. Throws [AuthFailure] when it can't be checked.
  Future<ShopkeeperAccount?> fetch(String uid) async {
    try {
      final DocumentSnapshot<Map<String, dynamic>> snap = await _doc(
        _requireDb(),
        uid,
      ).get().timeout(_timeout);
      final Map<String, dynamic>? data = snap.data();
      return data == null ? null : ShopkeeperAccount.fromData(uid, data);
    } on AuthFailure {
      rethrow;
    } catch (e) {
      throw AuthFailure(
        'Your Shopkeeper account could not be checked. Check the internet '
        'connection and try again. ($e)',
      );
    }
  }

  /// Registers a new store for [user]. Refuses (with
  /// [DuplicateAccountFailure]) when the account already has one, so a
  /// second setup never replaces an existing store.
  Future<void> register({
    required User user,
    required StoreProfile profile,
    FirebaseUserConfig? storeDatabase,
  }) async {
    final FirebaseFirestore db = _requireDb();
    final DocumentReference<Map<String, dynamic>> ref = _doc(db, user.uid);
    await db.runTransaction((tx) async {
      final DocumentSnapshot<Map<String, dynamic>> snap = await tx.get(ref);
      final Map<String, dynamic>? data = snap.data();
      if (data != null) {
        final ShopkeeperAccount existing = ShopkeeperAccount.fromData(
          user.uid,
          data,
        );
        if (existing.isRegistered) {
          throw DuplicateAccountFailure(
            email: user.email ?? existing.email,
            storeName: existing.profile.name,
          );
        }
      }
      tx.set(ref, {
        'email': user.email ?? '',
        'displayName': user.displayName ?? '',
        'storeProfile': profile.toJson(),
        'storeSetupComplete': true,
        'storeDatabases': {
          if (storeDatabase != null) platformKey: storeDatabase.toJson(),
        },
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    }).timeout(_timeout);
  }

  /// Remembers this platform's store database settings for the account.
  Future<void> saveStoreDatabase(String uid, FirebaseUserConfig config) async {
    await _doc(_requireDb(), uid).set({
      'storeDatabases': {platformKey: config.trimmed().toJson()},
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true)).timeout(_timeout);
  }

  /// Removes the old payment methods field once they were moved to the
  /// store database.
  Future<void> clearLegacyPaymentMethods(String uid) async {
    await _doc(_requireDb(), uid).update({
      'appSettings': FieldValue.delete(),
    }).timeout(_timeout);
  }

  /// Asks for the account [uid] and its store data to be deleted. Marks the
  /// account document, which the developer checks (Firebase console:
  /// users where deletionRequestedAt is set). Returns when it was asked.
  Future<DateTime> requestDeletion(
    String uid, {
    String email = '',
    DateTime? now,
  }) async {
    final DateTime at = now ?? DateTime.now();
    await _doc(_requireDb(), uid).set({
      deletionRequestedKey: Timestamp.fromDate(at),
      'deletionRequestEmail': email,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true)).timeout(_timeout);
    return at;
  }

  /// Withdraws a deletion request.
  Future<void> cancelDeletion(String uid) async {
    await _doc(_requireDb(), uid).set({
      deletionRequestedKey: FieldValue.delete(),
      'deletionRequestEmail': FieldValue.delete(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true)).timeout(_timeout);
  }

  /// Starts saving and receiving profile changes for [uid].
  void start(String uid) {
    stop();
    _uid = uid;
    final FirebaseFirestore? db = _db;
    if (db == null) return;
    _sub = _doc(db, uid).snapshots().listen(
      (snap) {
        if (_uid != uid || snap.metadata.hasPendingWrites) return;
        final Map<String, dynamic>? data = snap.data();
        if (data == null) return;
        _applyRemote(ShopkeeperAccount.fromData(uid, data));
      },
      onError: (Object e) => lastError.value = 'Account sync stopped: $e',
    );
  }

  void stop() {
    _sub?.cancel();
    _sub = null;
    _uid = null;
  }

  /// Hooked to [AppData.onProfileSaved]: store details are saved to the
  /// Shopkeeper database, never to the store database.
  Future<void> onProfileSaved(String namespace, StoreProfile profile) async {
    final FirebaseFirestore? db = _db;
    if (db == null || namespace != _uid) return;
    try {
      await _doc(db, namespace).set({
        'storeProfile': profile.toJson(),
        'storeSetupComplete': profile.setupComplete,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true)).timeout(_timeout);
      lastError.value = null;
    } catch (e) {
      lastError.value = 'Store details not saved to your account yet: $e';
    }
  }

  /// A newer profile (from another device) replaces this device's copy.
  void _applyRemote(ShopkeeperAccount account) {
    final StoreProfile remote = account.profile;
    final StoreProfile local = StoreProfileState.current;
    final bool newer = (remote.updatedAt ?? DateTime(2000)).isAfter(
      local.updatedAt ?? DateTime(2000),
    );
    if (!remote.setupComplete || !newer) return;
    AppData.instance.applyRemoteProfile(remote).then((_) {
      AppData.instance.notifyRemoteChange();
    });
  }
}
