import 'package:flutter/foundation.dart';
import 'package:shopkeeper/tills/till.dart';

/// The shop's own details, shown in headers, receipts and the profile page.
///
/// The defaults are the values the app used to hard-code, so nothing changes
/// on screen until the shop owner fills in the setup form.
@immutable
class StoreProfile {
  const StoreProfile({
    this.name = "Nuraiza's tiny Toes",
    this.receiptPrefix = 'NT',
    this.address = '14 High Street, Bristol',
    this.phone = '0117 496 0123',
    this.email = '',
    this.vatNumber = 'GB123456789',
    this.returnDays = 15,
    this.taxPercent = 7.5,
    this.defaultDiscountPercent = 0.0,
    this.currencyCode = 'GBP',
    this.setupComplete = false,
    this.updatedAt,
    this.tills = const [],
  });

  final String name;
  final String receiptPrefix;
  final String address;
  final String phone;
  final String email;
  final String vatNumber;
  final int returnDays;

  /// Tax as a percentage, e.g. 7.5 for 7.5%.
  final double taxPercent;
  final double defaultDiscountPercent;
  final String currencyCode;

  /// True once the owner has saved the store setup form.
  final bool setupComplete;
  final DateTime? updatedAt;

  /// The store's tills (at least one once the store is set up). Kept in
  /// the profile so every device of the shop sees the same tills.
  final List<Till> tills;

  /// Tax as a fraction, e.g. 0.075.
  double get taxRate => taxPercent / 100.0;

  /// Two or three capital letters taken from [name], used when the owner
  /// leaves the receipt prefix empty.
  static String prefixFromName(String name) {
    final List<String> words = name
        .replaceAll(RegExp("['’]"), '') // "Nuraiza's" is one word
        .replaceAll(RegExp(r"[^A-Za-z0-9 ]"), ' ')
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return 'SK';
    final String letters = words.take(3).map((w) => w[0]).join();
    return letters.toUpperCase();
  }

  StoreProfile copyWith({
    String? name,
    String? receiptPrefix,
    String? address,
    String? phone,
    String? email,
    String? vatNumber,
    int? returnDays,
    double? taxPercent,
    double? defaultDiscountPercent,
    String? currencyCode,
    bool? setupComplete,
    DateTime? updatedAt,
    List<Till>? tills,
  }) {
    return StoreProfile(
      name: name ?? this.name,
      receiptPrefix: receiptPrefix ?? this.receiptPrefix,
      address: address ?? this.address,
      phone: phone ?? this.phone,
      email: email ?? this.email,
      vatNumber: vatNumber ?? this.vatNumber,
      returnDays: returnDays ?? this.returnDays,
      taxPercent: taxPercent ?? this.taxPercent,
      defaultDiscountPercent:
          defaultDiscountPercent ?? this.defaultDiscountPercent,
      currencyCode: currencyCode ?? this.currencyCode,
      setupComplete: setupComplete ?? this.setupComplete,
      updatedAt: updatedAt ?? this.updatedAt,
      tills: tills ?? this.tills,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'receiptPrefix': receiptPrefix,
    'address': address,
    'phone': phone,
    'email': email,
    'vatNumber': vatNumber,
    'returnDays': returnDays,
    'taxPercent': taxPercent,
    'defaultDiscountPercent': defaultDiscountPercent,
    'currencyCode': currencyCode,
    'setupComplete': setupComplete,
    'updatedAt': updatedAt?.toIso8601String(),
    'tills': [for (final Till t in tills) t.toJson()],
  };

  factory StoreProfile.fromJson(Map<String, dynamic> json) {
    const StoreProfile d = StoreProfile();
    String str(String key, String fallback) {
      final dynamic v = json[key];
      return v == null ? fallback : v.toString();
    }

    double dbl(String key, double fallback) {
      final dynamic v = json[key];
      if (v is num) return v.toDouble();
      return double.tryParse(v?.toString() ?? '') ?? fallback;
    }

    int integer(String key, int fallback) {
      final dynamic v = json[key];
      if (v is num) return v.toInt();
      return int.tryParse(v?.toString() ?? '') ?? fallback;
    }

    final dynamic rawUpdated = json['updatedAt'];
    return StoreProfile(
      name: str('name', d.name),
      receiptPrefix: str('receiptPrefix', d.receiptPrefix),
      address: str('address', d.address),
      phone: str('phone', d.phone),
      email: str('email', d.email),
      vatNumber: str('vatNumber', d.vatNumber),
      returnDays: integer('returnDays', d.returnDays),
      taxPercent: dbl('taxPercent', d.taxPercent),
      defaultDiscountPercent:
          dbl('defaultDiscountPercent', d.defaultDiscountPercent),
      currencyCode: str('currencyCode', d.currencyCode),
      setupComplete: json['setupComplete'] == true,
      updatedAt: rawUpdated is DateTime
          ? rawUpdated
          : DateTime.tryParse(rawUpdated?.toString() ?? ''),
      tills: [
        for (final dynamic t in (json['tills'] as List?) ?? const [])
          ?Till.fromJson(t),
      ],
    );
  }
}

/// The store profile currently in use. Widgets that show store details can
/// listen to [notifier] to update as soon as the owner edits them.
class StoreProfileState {
  StoreProfileState._();

  static final ValueNotifier<StoreProfile> notifier =
      ValueNotifier<StoreProfile>(const StoreProfile());

  static StoreProfile get current => notifier.value;
}
