import 'package:flutter/foundation.dart';
import 'package:shopkeeper/tills/till.dart';
import 'package:shopkeeper/utils/time_format.dart';

/// The shop's own details, shown in headers, receipts and the profile page.
///
/// A new store starts blank; the owner fills it in during store setup.
@immutable
class StoreProfile {
  const StoreProfile({
    this.name = '',
    this.receiptPrefix = 'SK',
    this.address = '',
    this.phone = '',
    this.vatNumber = '',
    this.returnDays = 15,
    this.noReturns = false,
    this.taxPercent = 7.5,
    this.taxIncluded = true,
    this.defaultDiscountPercent = 0.0,
    this.currencyCode = 'GBP',
    this.timeFormat = TimeFormat.h24,
    this.setupComplete = false,
    this.updatedAt,
    this.tills = const [],
    this.googlePhotoUrl = '',
    this.customLogoUrl = '',
    this.productCategories = const [],
  });

  final String name;
  final String receiptPrefix;
  final String address;
  final String phone;
  final String vatNumber;
  final int returnDays;

  /// The store accepts no returns: receipts say "No returns accepted."
  /// instead of the return period. Off for stores saved before it existed.
  final bool noReturns;

  /// Tax as a percentage, e.g. 7.5 for 7.5%.
  final double taxPercent;

  /// Product prices already include VAT / tax (the default): checkout adds
  /// nothing on top and receipts show the tax inside the total as
  /// "VAT (20%) included". Off: tax is added on top of the subtotal.
  final bool taxIncluded;
  final double defaultDiscountPercent;
  final String currencyCode;

  /// How times are written on receipts and across the app.
  final TimeFormat timeFormat;

  /// True once the owner has saved the store setup form.
  final bool setupComplete;
  final DateTime? updatedAt;

  /// The store's tills (at least one once the store is set up). Kept in
  /// the profile so every device of the shop sees the same tills.
  final List<Till> tills;

  /// The owner's Google profile photo, saved at sign-in.
  final String googlePhotoUrl;

  /// A logo the owner chose instead (an image address). Empty: use
  /// [googlePhotoUrl].
  final String customLogoUrl;

  /// The product categories the owner made (Products → Categories), in
  /// their order. Kept in the profile so every device of the shop sees the
  /// same list; a product lists its own under `categories`.
  final List<String> productCategories;

  /// The store logo: the owner's own choice, else their Google photo.
  /// Empty when there is neither.
  String get logoUrl {
    final String custom = customLogoUrl.trim();
    return custom.isNotEmpty ? custom : googlePhotoUrl.trim();
  }

  /// This profile with the signed-in owner's Google photo, or null when
  /// nothing changes (no photo, or already saved). A custom logo is kept.
  StoreProfile? withGooglePhoto(String? photoUrl) {
    final String url = (photoUrl ?? '').trim();
    if (url.isEmpty || url == googlePhotoUrl) return null;
    return copyWith(googlePhotoUrl: url);
  }

  /// Tax as a fraction, e.g. 0.075.
  double get taxRate => taxPercent / 100.0;

  /// The shop prefix (on receipt numbers and barcodes) is at most this many
  /// letters or digits.
  static const int maxPrefixLength = 2;

  /// [raw] as a valid shop prefix: letters and digits only, upper case, at
  /// most [maxPrefixLength] characters. Empty when nothing usable is left.
  static String cleanPrefix(String raw) {
    final String clean = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    return clean.length > maxPrefixLength
        ? clean.substring(0, maxPrefixLength)
        : clean;
  }

  /// Two capital letters taken from [name], used when the owner leaves the
  /// shop prefix empty: the first letters of the first two words, or the
  /// first two letters of a one-word name.
  static String prefixFromName(String name) {
    final List<String> words = name
        .replaceAll(RegExp("['’]"), '') // "Nuraiza's" is one word
        .replaceAll(RegExp(r"[^A-Za-z0-9 ]"), ' ')
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return 'SK';
    final String letters = words.length == 1
        ? words.single
        : words.take(maxPrefixLength).map((w) => w[0]).join();
    final String prefix = cleanPrefix(letters);
    return prefix.isEmpty ? 'SK' : prefix;
  }

  StoreProfile copyWith({
    String? name,
    String? receiptPrefix,
    String? address,
    String? phone,
    String? vatNumber,
    int? returnDays,
    bool? noReturns,
    double? taxPercent,
    bool? taxIncluded,
    double? defaultDiscountPercent,
    String? currencyCode,
    TimeFormat? timeFormat,
    bool? setupComplete,
    DateTime? updatedAt,
    List<Till>? tills,
    String? googlePhotoUrl,
    String? customLogoUrl,
    List<String>? productCategories,
  }) {
    return StoreProfile(
      name: name ?? this.name,
      receiptPrefix: receiptPrefix ?? this.receiptPrefix,
      address: address ?? this.address,
      phone: phone ?? this.phone,
      vatNumber: vatNumber ?? this.vatNumber,
      returnDays: returnDays ?? this.returnDays,
      noReturns: noReturns ?? this.noReturns,
      taxPercent: taxPercent ?? this.taxPercent,
      taxIncluded: taxIncluded ?? this.taxIncluded,
      defaultDiscountPercent:
          defaultDiscountPercent ?? this.defaultDiscountPercent,
      currencyCode: currencyCode ?? this.currencyCode,
      timeFormat: timeFormat ?? this.timeFormat,
      setupComplete: setupComplete ?? this.setupComplete,
      updatedAt: updatedAt ?? this.updatedAt,
      tills: tills ?? this.tills,
      googlePhotoUrl: googlePhotoUrl ?? this.googlePhotoUrl,
      customLogoUrl: customLogoUrl ?? this.customLogoUrl,
      productCategories: productCategories ?? this.productCategories,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'receiptPrefix': receiptPrefix,
    'address': address,
    'phone': phone,
    'vatNumber': vatNumber,
    'returnDays': returnDays,
    'noReturns': noReturns,
    'taxPercent': taxPercent,
    'taxIncluded': taxIncluded,
    'defaultDiscountPercent': defaultDiscountPercent,
    'currencyCode': currencyCode,
    'timeFormat': timeFormat.code,
    'setupComplete': setupComplete,
    'updatedAt': updatedAt?.toIso8601String(),
    'tills': [for (final Till t in tills) t.toJson()],
    'googlePhotoUrl': googlePhotoUrl,
    'customLogoUrl': customLogoUrl,
    'productCategories': productCategories,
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
      receiptPrefix: cleanPrefix(str('receiptPrefix', d.receiptPrefix)).isEmpty
          ? d.receiptPrefix
          : cleanPrefix(str('receiptPrefix', d.receiptPrefix)),
      address: str('address', d.address),
      phone: str('phone', d.phone),
      vatNumber: str('vatNumber', d.vatNumber),
      returnDays: integer('returnDays', d.returnDays),
      noReturns: json['noReturns'] == true,
      taxPercent: dbl('taxPercent', d.taxPercent),
      // Stores saved before this setting existed get the default (on).
      taxIncluded: json['taxIncluded'] is bool
          ? json['taxIncluded'] as bool
          : d.taxIncluded,
      defaultDiscountPercent: dbl(
        'defaultDiscountPercent',
        d.defaultDiscountPercent,
      ),
      currencyCode: str('currencyCode', d.currencyCode),
      timeFormat: TimeFormat.fromCode(json['timeFormat']),
      setupComplete: json['setupComplete'] == true,
      updatedAt: rawUpdated is DateTime
          ? rawUpdated
          : DateTime.tryParse(rawUpdated?.toString() ?? ''),
      tills: [
        for (final dynamic t in (json['tills'] as List?) ?? const [])
          ?Till.fromJson(t),
      ],
      googlePhotoUrl: str('googlePhotoUrl', d.googlePhotoUrl),
      customLogoUrl: str('customLogoUrl', d.customLogoUrl),
      // Stores saved before categories existed: none.
      productCategories: [
        for (final dynamic c
            in (json['productCategories'] is List
                ? json['productCategories'] as List
                : const []))
          if (c != null && c.toString().trim().isNotEmpty) c.toString().trim(),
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
