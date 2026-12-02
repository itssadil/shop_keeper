import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

/// The platform's brand ("Shopkeeper"), kept in one place.
///
/// [defaultName] is the built-in name. The Shopkeeper database can override
/// it without an app update: document `config/brand` with a `name` field
/// (read by signed-in users only, see the security rules). Anything missing,
/// empty or unreachable falls back to [defaultName].
class Brand {
  Brand._();

  /// The built-in brand name. Change it here to rename it everywhere.
  static const String defaultName = 'Shopkeeper';

  /// The display font of the brand name (bundled, see pubspec.yaml).
  static const String fontFamily = 'Pacifico';

  /// The font file, also embedded in membership card PDFs.
  static const String fontAsset = 'assets/fonts/Pacifico-Regular.ttf';

  /// Where the database override lives.
  static const String configCollection = 'config';
  static const String configDoc = 'brand';

  static final ValueNotifier<String> _name = ValueNotifier<String>(defaultName);

  /// Listens for brand name changes.
  static ValueListenable<String> get listenable => _name;

  /// The brand name to show now.
  static String get name => _name.value;

  /// Uses [value] when it is a usable name, else the built-in one.
  static void apply(Object? value) {
    final String v = value?.toString().trim() ?? '';
    _name.value = v.isEmpty || v.length > 40 ? defaultName : v;
  }

  /// Back to the built-in name (tests).
  @visibleForTesting
  static void reset() => _name.value = defaultName;

  /// Reads the override from [db] (`config/brand.name`). No document (or an
  /// empty name) means the built-in name. Never throws: no connection or no
  /// permission keeps the current name.
  static Future<void> load(
    FirebaseFirestore? db, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    if (db == null) return;
    try {
      final DocumentSnapshot<Map<String, dynamic>> doc = await db
          .collection(configCollection)
          .doc(configDoc)
          .get()
          .timeout(timeout);
      // No document (or no usable name): the built-in name.
      apply(doc.data()?['name']);
    } catch (_) {
      // Offline or not allowed: keep the built-in (or last known) name.
    }
  }
}
