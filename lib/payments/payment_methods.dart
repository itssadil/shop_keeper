import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shopkeeper/payments/due_payments.dart';

/// A way the shop takes money (Cash, Card, …), offered at checkout when
/// [enabled].
@immutable
class PaymentMethod {
  const PaymentMethod({
    required this.id,
    required this.name,
    this.enabled = true,
    this.qr = '',
    this.qrImageId = '',
    this.qrImageVersion = 0,
  });

  factory PaymentMethod.named(String name, {bool enabled = true}) =>
      PaymentMethod(id: idFor(name), name: name.trim(), enabled: enabled);

  final String id;
  final String name;
  final bool enabled;

  /// What the store's payment QR code holds (a link or the text from a
  /// bKash, bank or wallet QR). Shown on the customer display while this
  /// method is chosen. Empty: none.
  final String qr;

  /// Longest [qr] accepted (a QR code holds about 2,000 characters; long
  /// ones are hard to scan from a screen).
  static const int maxQrLength = 600;

  /// A photo of the QR code instead of its text: the Drive file ID (in
  /// the store's Google Drive, readable by link) and when it was uploaded.
  final String qrImageId;
  final int qrImageVersion;

  bool get hasQrImage => qrImageId.trim().isNotEmpty;
  bool get hasQrText => qr.trim().isNotEmpty;
  bool get hasQr => hasQrText || hasQrImage;

  /// The Drive file name of this method's QR photo.
  String get qrImageName => 'payment-qr-$id.jpg';

  /// A stable id from the name ("Bank Transfer" → "bank-transfer").
  static String idFor(String name) => name
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');

  PaymentMethod copyWith({
    String? name,
    bool? enabled,
    String? qr,
    String? qrImageId,
    int? qrImageVersion,
  }) => PaymentMethod(
    id: id,
    name: name ?? this.name,
    enabled: enabled ?? this.enabled,
    qr: qr ?? this.qr,
    qrImageId: qrImageId ?? this.qrImageId,
    qrImageVersion: qrImageVersion ?? this.qrImageVersion,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'enabled': enabled,
    if (hasQrText) 'qr': qr,
    if (hasQrImage) 'qrImage': qrImageId,
    if (hasQrImage) 'qrImageV': qrImageVersion,
  };

  static PaymentMethod? fromJson(dynamic json) {
    if (json is String && json.trim().isNotEmpty) {
      return PaymentMethod.named(json);
    }
    if (json is! Map) return null;
    final String name = json['name']?.toString().trim() ?? '';
    if (name.isEmpty) return null;
    final String id = json['id']?.toString() ?? '';
    return PaymentMethod(
      id: id.isEmpty ? idFor(name) : id,
      name: name,
      enabled: json['enabled'] != false,
      qr: json['qr']?.toString().trim() ?? '',
      qrImageId: json['qrImage']?.toString().trim() ?? '',
      qrImageVersion: json['qrImageV'] is num
          ? (json['qrImageV'] as num).toInt()
          : 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PaymentMethod &&
      other.id == id &&
      other.name == name &&
      other.enabled == enabled &&
      other.qr == qr &&
      other.qrImageId == qrImageId &&
      other.qrImageVersion == qrImageVersion;

  @override
  int get hashCode =>
      Object.hash(id, name, enabled, qr, qrImageId, qrImageVersion);
}

/// A payment method change that isn't allowed, with a message for the
/// screen.
class PaymentMethodException implements Exception {
  const PaymentMethodException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The loaded store's payment methods. They belong to the store database:
/// saved with the store on this device and synced (as one document,
/// `settings/paymentMethods`) to every device of the shop. When two devices
/// change them, the newest change ([updatedAt]) wins.
class PaymentMethods {
  PaymentMethods._();

  /// Offered by "Add new method"; any other name can be typed too.
  static const List<String> presets = [
    'Cash',
    'Card',
    'Contactless',
    'Bank Transfer',
    'Mobile Wallet',
    'bKash',
    'Cheque',
  ];

  /// The icon for a method, by its name; custom methods get a general
  /// payment icon. Used by Profile, checkout and the picker.
  static IconData iconFor(String method) {
    final String m = method.toLowerCase().trim();
    if (m == 'cash') return Icons.payments_outlined;
    if (m.contains('contactless') || m.contains('tap')) {
      return Icons.contactless_outlined;
    }
    if (m.contains('card')) return Icons.credit_card;
    if (m.contains('bank') || m.contains('transfer')) {
      return Icons.account_balance_outlined;
    }
    if (m.contains('wallet') || m.contains('mobile') || m == 'bkash') {
      return Icons.phone_android;
    }
    if (DuePayments.isMethod(m)) return Icons.pending_actions_rounded;
    if (m.contains('cheque') || m.contains('check')) {
      return Icons.receipt_long_outlined;
    }
    return Icons.payment_outlined;
  }

  /// Ids of methods the app no longer offers, dropped when a saved list is
  /// read: "Gift Voucher" was a preset tied to gift vouchers, which were
  /// removed (past sales keep the name).
  static const Set<String> retiredIds = {'gift-voucher'};

  /// What a new store starts with.
  static const List<String> starter = ['Cash', 'Card'];

  /// The stamp of a list nobody has edited yet: older than any real change,
  /// so a saved or synced list always replaces it.
  static final DateTime unsetStamp = DateTime.utc(2000);

  static final ValueNotifier<List<PaymentMethod>> notifier = ValueNotifier(
    starterList(),
  );

  static DateTime _updatedAt = unsetStamp;
  static DateTime get updatedAt => _updatedAt;

  /// Called after every edit (AppData saves, CloudSync uploads).
  static VoidCallback? onChanged;

  static List<PaymentMethod> get all => notifier.value;

  /// Names offered at checkout: the enabled methods (never empty).
  static List<String> get methods {
    final List<String> names = [
      for (final PaymentMethod m in all)
        if (m.enabled) m.name,
    ];
    return names.isEmpty ? const ['Cash'] : names;
  }

  /// The starter methods plus [extra] names (e.g. methods past sales used).
  static List<PaymentMethod> starterList([Iterable<String> extra = const []]) {
    final List<PaymentMethod> list = [];
    for (final String name in [...starter, ...extra]) {
      final String clean = name.trim();
      if (clean.isEmpty) continue;
      if (list.any((m) => m.name.toLowerCase() == clean.toLowerCase())) {
        continue;
      }
      list.add(PaymentMethod.named(clean));
    }
    return list;
  }

  /// Replaces the list (loading a store, or a change from another device).
  static void load(List<PaymentMethod> list, DateTime stamp) {
    final List<PaymentMethod> kept = [
      for (final PaymentMethod m in list)
        if (!retiredIds.contains(m.id)) m,
    ];
    notifier.value = List.unmodifiable(kept.isEmpty ? starterList() : kept);
    _updatedAt = stamp;
  }

  /// Back to a new store's list (no store loaded).
  static void reset() => load(starterList(), unsetStamp);

  /// The list as saved and synced.
  static String encode([List<PaymentMethod>? list, DateTime? stamp]) =>
      jsonEncode({
        'updatedAt': (stamp ?? _updatedAt).toUtc().toIso8601String(),
        'methods': [for (final PaymentMethod m in list ?? all) m.toJson()],
      });

  /// Reads [encode]'s output (or a plain list of names).
  static (List<PaymentMethod>, DateTime)? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final dynamic data = jsonDecode(raw);
      final dynamic list = data is Map ? data['methods'] : data;
      if (list is! List) return null;
      final List<PaymentMethod> methods = [
        for (final dynamic m in list)
          if (PaymentMethod.fromJson(m) case final PaymentMethod method
              when !retiredIds.contains(method.id))
            method,
      ];
      if (methods.isEmpty) return null;
      final DateTime stamp = data is Map
          ? (DateTime.tryParse(data['updatedAt']?.toString() ?? '') ??
                unsetStamp)
          : unsetStamp;
      return (methods, stamp);
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Editing (Profile → Payment methods)
  // ---------------------------------------------------------------------------

  /// "Due Payment" is always offered at checkout and takes no money, so it
  /// can't be one of the store's methods.
  static void _checkNotReserved(String name) {
    if (DuePayments.isMethod(name)) {
      throw const PaymentMethodException(
        '"${DuePayments.method}" is always offered at checkout for sales '
        'paid later; pick another name.',
      );
    }
  }

  /// Adds [name] (enabled). An existing method of that name is enabled
  /// again instead of added twice.
  static void add(String name) {
    final String clean = name.trim();
    if (clean.isEmpty) {
      throw const PaymentMethodException('Enter a payment method name.');
    }
    _checkNotReserved(clean);
    if (clean.length > 30) {
      throw const PaymentMethodException('Use at most 30 characters.');
    }
    final int existing = all.indexWhere(
      (m) => m.name.toLowerCase() == clean.toLowerCase(),
    );
    if (existing >= 0) {
      if (all[existing].enabled) {
        throw PaymentMethodException('"$clean" is already a payment method.');
      }
      _save([
        for (int i = 0; i < all.length; i++)
          i == existing ? all[i].copyWith(enabled: true) : all[i],
      ]);
      return;
    }
    String id = PaymentMethod.idFor(clean);
    if (id.isEmpty || all.any((m) => m.id == id)) {
      id =
          '${id.isEmpty ? 'method' : id}-${DateTime.now().millisecondsSinceEpoch}';
    }
    _save([...all, PaymentMethod(id: id, name: clean)]);
  }

  /// Applies a picker's choice in one change: exactly the methods named in
  /// [selected] are on. Existing methods keep their place (a turned-off one
  /// is turned back on, never added twice); new names are added at the end;
  /// existing methods not selected are turned off (not deleted). At least
  /// one method must be selected.
  static void applySelection(Iterable<String> selected) {
    final List<String> picked = [];
    for (final String raw in selected) {
      final String name = raw.trim();
      if (name.isEmpty) continue;
      if (name.length > 30) {
        throw const PaymentMethodException('Use at most 30 characters.');
      }
      if (picked.any((p) => p.toLowerCase() == name.toLowerCase())) continue;
      _checkNotReserved(name);
      picked.add(name);
    }
    if (picked.isEmpty) {
      throw const PaymentMethodException(
        'Keep at least one payment method turned on for checkout.',
      );
    }
    bool isPicked(String name) =>
        picked.any((p) => p.toLowerCase() == name.toLowerCase());

    final List<PaymentMethod> next = [
      for (final PaymentMethod m in all) m.copyWith(enabled: isPicked(m.name)),
    ];
    for (final String name in picked) {
      if (next.any((m) => m.name.toLowerCase() == name.toLowerCase())) {
        continue;
      }
      String id = PaymentMethod.idFor(name);
      if (id.isEmpty || next.any((m) => m.id == id)) {
        id = '${id.isEmpty ? 'method' : id}-${next.length}';
      }
      next.add(PaymentMethod(id: id, name: name));
    }
    if (listEquals(next, all)) return; // nothing changed
    _save(next);
  }

  static void rename(String id, String name) {
    final String clean = name.trim();
    if (clean.isEmpty) {
      throw const PaymentMethodException('Enter a payment method name.');
    }
    _checkNotReserved(clean);
    if (all.any(
      (m) => m.id != id && m.name.toLowerCase() == clean.toLowerCase(),
    )) {
      throw PaymentMethodException('"$clean" is already a payment method.');
    }
    _save([
      for (final PaymentMethod m in all)
        m.id == id ? m.copyWith(name: clean) : m,
    ]);
  }

  /// Turns a method on or off at checkout. The last enabled method can't be
  /// turned off, so checkout always has one.
  static void setEnabled(String id, bool enabled) {
    if (!enabled && _isLastEnabled(id)) {
      throw const PaymentMethodException(
        'Keep at least one payment method turned on for checkout.',
      );
    }
    _save([
      for (final PaymentMethod m in all)
        m.id == id ? m.copyWith(enabled: enabled) : m,
    ]);
  }

  /// A built-in method: one of the [presets] (Cash, Card, …), matched by
  /// name. These can be turned off but not deleted.
  static bool isBuiltIn(String name) =>
      presets.any((p) => p.toLowerCase() == name.trim().toLowerCase());

  /// The method named [name] (case ignored), or null.
  static PaymentMethod? byName(String name) {
    final String clean = name.trim().toLowerCase();
    if (clean.isEmpty) return null;
    return all.where((m) => m.name.toLowerCase() == clean).firstOrNull;
  }

  /// Cash and Due Payment are never paid by QR.
  static bool canHaveQr(String name) {
    final String m = name.trim().toLowerCase();
    return m.isNotEmpty && m != 'cash' && !DuePayments.isMethod(m);
  }

  /// Uses a photo of the QR code (Drive file [fileId]) for method [id],
  /// in place of any QR text.
  static void setQrImage(String id, String fileId, {DateTime? at}) {
    final PaymentMethod? method = all.where((m) => m.id == id).firstOrNull;
    if (method == null) return;
    if (!canHaveQr(method.name)) {
      throw PaymentMethodException('${method.name} has no payment QR code.');
    }
    _save([
      for (final PaymentMethod m in all)
        m.id == id
            ? m.copyWith(
                qr: '',
                qrImageId: fileId.trim(),
                qrImageVersion: (at ?? DateTime.now()).millisecondsSinceEpoch,
              )
            : m,
    ]);
  }

  /// Sets (or, with an empty [qr], removes) a method's payment QR code.
  /// QR text replaces a QR photo; removing removes both.
  static void setQr(String id, String qr) {
    final String clean = qr.trim();
    final PaymentMethod? method = all.where((m) => m.id == id).firstOrNull;
    if (method == null) return;
    if (clean.isNotEmpty && !canHaveQr(method.name)) {
      throw PaymentMethodException('${method.name} has no payment QR code.');
    }
    if (clean.length > PaymentMethod.maxQrLength) {
      throw const PaymentMethodException(
        'That is too long for a QR code a phone can scan from a screen '
        '(at most ${PaymentMethod.maxQrLength} characters).',
      );
    }
    if (clean == method.qr && !method.hasQrImage) return;
    _save([
      for (final PaymentMethod m in all)
        m.id == id
            ? m.copyWith(qr: clean, qrImageId: '', qrImageVersion: 0)
            : m,
    ]);
  }

  /// A method the store added itself ("Other method"): deletable.
  static bool isCustom(PaymentMethod m) => !isBuiltIn(m.name);

  /// Deletes a custom method (past sales keep its name). Not a built-in
  /// one (turn it off instead) and not the last enabled one.
  static void remove(String id) {
    final PaymentMethod? method = all.where((m) => m.id == id).firstOrNull;
    if (method == null) return;
    if (isBuiltIn(method.name)) {
      throw PaymentMethodException(
        '${method.name} is built in and can\'t be deleted. Turn it off '
        'instead.',
      );
    }
    if (_isLastEnabled(id)) {
      throw const PaymentMethodException(
        'Keep at least one payment method turned on for checkout.',
      );
    }
    _save([
      for (final PaymentMethod m in all)
        if (m.id != id) m,
    ]);
  }

  static bool _isLastEnabled(String id) {
    final List<PaymentMethod> enabled = all.where((m) => m.enabled).toList();
    return enabled.length == 1 && enabled.single.id == id;
  }

  static void _save(List<PaymentMethod> list) {
    // Always newer than the last change, even within one clock tick (the
    // newest change wins when devices sync).
    DateTime stamp = DateTime.now().toUtc();
    if (!stamp.isAfter(_updatedAt)) {
      stamp = _updatedAt.add(const Duration(microseconds: 1));
    }
    load(list, stamp);
    onChanged?.call();
  }
}
