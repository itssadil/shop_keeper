import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shopkeeper/members/barcode_numbers.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// How a confirmation code reaches a member.
enum MemberChannel { phone, email }

/// Activity rule for membership cards: a card whose qualifying spend over
/// the last [months] months is below [minSpend] is frozen automatically.
/// [minSpend] 0 (the default) turns the rule off.
@immutable
class MembershipPolicy {
  const MembershipPolicy({
    this.minSpend = 0,
    this.months = 3,
    this._updatedAt,
  });

  static final DateTime unsetStamp = DateTime.utc(2000);

  /// The periods offered to the owner.
  static const List<int> periods = [3, 6];

  final double minSpend;
  final int months;
  final DateTime? _updatedAt;

  /// When the owner last changed it ([unsetStamp] for the default).
  DateTime get updatedAt => _updatedAt ?? unsetStamp;

  bool get enabled => minSpend > 0;

  MembershipPolicy copyWith({double? minSpend, int? months, DateTime? at}) =>
      MembershipPolicy(
        minSpend: minSpend ?? this.minSpend,
        months: months ?? this.months,
        updatedAt: at ?? updatedAt,
      );

  Map<String, dynamic> toJson() => {
    'minSpend': minSpend,
    'months': months,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  static MembershipPolicy fromJson(Map data) {
    final int months = ProductPricingHelper.toInt(data['months'], 3);
    final double min = ProductPricingHelper.toDouble(data['minSpend']);
    return MembershipPolicy(
      minSpend: min < 0 ? 0 : min,
      months: periods.contains(months) ? months : 3,
      updatedAt:
          DateTime.tryParse(data['updatedAt']?.toString() ?? '') ?? unsetStamp,
    );
  }

  String encode() => jsonEncode(toJson());

  static MembershipPolicy? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final dynamic data = jsonDecode(raw);
      return data is Map ? fromJson(data) : null;
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is MembershipPolicy &&
      other.minSpend == minSpend &&
      other.months == months &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(minSpend, months, updatedAt);
}

/// A card's state.
enum MemberStatus {
  active,

  /// Frozen by the owner.
  frozen,

  /// Frozen by the activity rule (spend below the policy's minimum).
  autoFrozen;

  bool get isFrozen => this != MemberStatus.active;

  String get label => switch (this) {
    MemberStatus.active => 'Active',
    MemberStatus.frozen => 'Frozen',
    MemberStatus.autoFrozen => 'Auto-frozen (low spend)',
  };
}

/// Membership cards: create, find, freeze, delete and the activity rule.
///
/// A member is a map in [Members.members] (synced to the store database's
/// `members` collection):
///
///     memberId, barcode (m-…), name, phone, email, frozen,
///     joinedAt, unfrozenAt, verifiedVia ('phone' | 'email')
///
/// Spend is never stored on the member: it is summed from the sales that
/// carry the member's id, so sales on several tills always add up.
class Membership {
  Membership._();

  static const String idKey = 'memberId';

  /// The store's activity rule.
  static final ValueNotifier<MembershipPolicy> policy =
      ValueNotifier<MembershipPolicy>(const MembershipPolicy());

  /// Saves a new rule (stamped now, strictly after the previous one).
  static void setPolicy({required double minSpend, required int months}) {
    DateTime at = DateTime.now().toUtc();
    final DateTime previous = policy.value.updatedAt;
    if (!at.isAfter(previous)) {
      at = previous.add(const Duration(milliseconds: 1));
    }
    policy.value = MembershipPolicy(
      minSpend: minSpend < 0 ? 0 : minSpend,
      months: MembershipPolicy.periods.contains(months) ? months : 3,
      updatedAt: at,
    );
  }

  static String _clean(String? v) => (v ?? '').trim();

  /// Phone numbers compare by digits (and a leading +).
  static String normalisePhone(String phone) =>
      phone.trim().replaceAll(RegExp(r'[^0-9+]'), '');

  static bool looksLikeEmail(String email) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.trim());

  static bool looksLikePhone(String phone) =>
      RegExp(r'^\+?[0-9]{6,15}$').hasMatch(normalisePhone(phone));

  /// Problems with a new member's details, or empty when they can be saved.
  static List<String> validate({
    required String name,
    required String phone,
    required String email,
  }) {
    final List<String> problems = [];
    if (name.trim().isEmpty) problems.add('Enter the member\'s name.');
    if (phone.trim().isEmpty && email.trim().isEmpty) {
      problems.add('Enter a phone number, an email address, or both.');
    }
    if (phone.trim().isNotEmpty && !looksLikePhone(phone)) {
      problems.add('The phone number doesn\'t look right.');
    }
    if (email.trim().isNotEmpty && !looksLikeEmail(email)) {
      problems.add('The email address doesn\'t look right.');
    }
    final String p = normalisePhone(phone);
    final String e = email.trim().toLowerCase();
    for (final dynamic m in Members.members) {
      if (m is! Map) continue;
      if (p.isNotEmpty && normalisePhone(m['phone']?.toString() ?? '') == p) {
        problems.add('A member with this phone number already exists.');
      }
      if (e.isNotEmpty && _clean(m['email']?.toString()).toLowerCase() == e) {
        problems.add('A member with this email address already exists.');
      }
    }
    return problems;
  }

  /// The ways [member] can get a confirmation code.
  static List<MemberChannel> channelsOf(Map member) => [
    if (_clean(member['phone']?.toString()).isNotEmpty) MemberChannel.phone,
    if (_clean(member['email']?.toString()).isNotEmpty) MemberChannel.email,
  ];

  /// Where a code goes on [channel].
  static String addressOf(Map member, MemberChannel channel) =>
      _clean(member[channel == MemberChannel.phone ? 'phone' : 'email']
          ?.toString());

  /// A short hint of an address ("•••• 4567", "j•••@mail.com").
  static String mask(String address, MemberChannel channel) {
    final String a = address.trim();
    if (channel == MemberChannel.phone) {
      final String digits = normalisePhone(a);
      return digits.length <= 4
          ? digits
          : '•••• ${digits.substring(digits.length - 4)}';
    }
    final int at = a.indexOf('@');
    if (at <= 1) return a;
    return '${a[0]}•••${a.substring(at)}';
  }

  /// A new member (not yet added to [Members.members]), with a unique
  /// `m-…` card barcode.
  static Map<String, dynamic> newMember({
    required String name,
    String phone = '',
    String email = '',
    String? barcode,
    DateTime? now,
  }) => {
    idKey: SyncLogic.newId('m'),
    'type': 'member',
    'barcode': barcode ?? BarcodeNumbers.newMemberCode(),
    'name': name.trim(),
    'phone': phone.trim(),
    'email': email.trim(),
    'frozen': false,
    'joinedAt': (now ?? DateTime.now()).toIso8601String(),
  };

  /// Adds a verified member.
  static void add(Map<String, dynamic> member, MemberChannel verifiedVia) {
    member['verifiedVia'] = verifiedVia.name;
    Members.members.add(member);
  }

  static int indexOf(String code) {
    final String target = code.trim().toLowerCase();
    if (target.isEmpty) return -1;
    return Members.members.indexWhere(
      (m) =>
          m is Map &&
          (m['barcode']?.toString() ?? '').trim().toLowerCase() == target,
    );
  }

  /// The member with card barcode [code], or null (deleted or unknown).
  static Map<String, dynamic>? find(String code) {
    final int i = indexOf(code);
    return i == -1 ? null : Members.members[i] as Map<String, dynamic>;
  }

  static Map<String, dynamic>? findById(String id) {
    for (final dynamic m in Members.members) {
      if (m is Map<String, dynamic> && m[idKey] == id) return m;
    }
    return null;
  }

  static DateTime? _date(dynamic v) =>
      v is DateTime ? v : DateTime.tryParse(v?.toString() ?? '');

  static DateTime _monthsBefore(DateTime t, int months) =>
      DateTime(t.year, t.month - months, t.day, t.hour, t.minute);

  static bool _counts(Map sale) {
    if (sale['isVoided'] == true || sale['isRefunded'] == true) return false;
    final String status = (sale['status'] ?? '').toString().toLowerCase();
    return status != 'refunded' && status != 'voided' && status != 'void';
  }

  /// What [member] spent with the card since [since] (all sales if null).
  static double spendSince(Map member, DateTime? since, {List? sales}) {
    final String id = member[idKey]?.toString() ?? '';
    if (id.isEmpty) return 0;
    double total = 0;
    for (final dynamic s in sales ?? History.historyNotifier.value) {
      if (s is! Map || s['memberId'] != id || !_counts(s)) continue;
      final DateTime? at = _date(s['completedAt'] ?? s['originalDate']);
      if (since != null && (at == null || at.isBefore(since))) continue;
      total += ProductPricingHelper.toDouble(s['grandTotal']);
    }
    return total;
  }

  /// Spend over the policy's period.
  static double recentSpend(
    Map member, {
    MembershipPolicy? rule,
    List? sales,
    DateTime? now,
  }) {
    final MembershipPolicy p = rule ?? policy.value;
    return spendSince(
      member,
      _monthsBefore(now ?? DateTime.now(), p.months),
      sales: sales,
    );
  }

  /// The card's state. The activity rule only judges a full period: a
  /// member who joined (or was unfrozen) less than [MembershipPolicy.months]
  /// ago is not frozen for low spend yet.
  static MemberStatus statusOf(
    Map member, {
    MembershipPolicy? rule,
    List? sales,
    DateTime? now,
  }) {
    if (member['frozen'] == true) return MemberStatus.frozen;
    final MembershipPolicy p = rule ?? policy.value;
    if (!p.enabled) return MemberStatus.active;
    final DateTime t = now ?? DateTime.now();
    final DateTime windowStart = _monthsBefore(t, p.months);
    final DateTime? joined = _date(member['joinedAt']);
    final DateTime? unfrozen = _date(member['unfrozenAt']);
    DateTime? start = joined;
    if (unfrozen != null && (start == null || unfrozen.isAfter(start))) {
      start = unfrozen;
    }
    if (start != null && start.isAfter(windowStart)) {
      return MemberStatus.active; // still in its first period
    }
    final double spend = spendSince(member, windowStart, sales: sales);
    return spend < p.minSpend ? MemberStatus.autoFrozen : MemberStatus.active;
  }

  /// Freezes or unfreezes. Unfreezing also restarts the activity period, so
  /// an auto-frozen card stays usable for a full period.
  static void setFrozen(Map member, bool frozen, {DateTime? now}) {
    member['frozen'] = frozen;
    if (!frozen) {
      member['unfrozenAt'] = (now ?? DateTime.now()).toIso8601String();
    }
  }

  static bool delete(Map member) {
    final String id = member[idKey]?.toString() ?? '';
    final int before = Members.members.length;
    Members.members.removeWhere((m) => m is Map && m[idKey] == id);
    if (Cart.member?[idKey] == id) Cart.member = null;
    return Members.members.length != before;
  }

  /// Members whose name, card barcode, phone or email contains [query].
  static List<Map<String, dynamic>> search(String query) {
    final String q = query.trim().toLowerCase();
    final List<Map<String, dynamic>> all = [
      for (final dynamic m in Members.members)
        if (m is Map<String, dynamic>) m,
    ];
    if (q.isEmpty) return all;
    final String qPhone = normalisePhone(q);
    return [
      for (final Map<String, dynamic> m in all)
        if ((m['name']?.toString() ?? '').toLowerCase().contains(q) ||
            (m['barcode']?.toString() ?? '').toLowerCase().contains(q) ||
            (m['email']?.toString() ?? '').toLowerCase().contains(q) ||
            (qPhone.length >= 3 &&
                normalisePhone(m['phone']?.toString() ?? '').contains(qPhone)))
          m,
    ];
  }

  // ---------------------------------------------------------------------------
  // The sale's member
  // ---------------------------------------------------------------------------

  /// Uses [member] for the open sale (after its code was confirmed).
  static void attachToCart(Map<String, dynamic> member) => Cart.member = member;

  static void detachFromCart() => Cart.member = null;

  /// True when a product line gets its discount: always, unless the
  /// product's discount is for members only. A completed sale's line keeps
  /// what was decided at checkout (`memberUnlocked`).
  static bool discountUnlocked(Map line) {
    if (line['membersOnly'] != true) return true;
    final dynamic decided = line['memberUnlocked'];
    if (decided is bool) return decided;
    return Cart.member != null;
  }

  /// Stamps a sale (and its lines) with the verified member, if any.
  static void stampSale(Map<String, dynamic> sale) {
    final Map<String, dynamic>? member = Cart.member;
    final dynamic items = sale['items'];
    if (items is List) {
      for (final dynamic line in items) {
        if (line is Map && line['membersOnly'] == true) {
          line['memberUnlocked'] = member != null;
        }
      }
    }
    if (member == null) return;
    sale['memberId'] = member[idKey];
    sale['memberName'] = member['name'];
    sale['memberCard'] = member['barcode'];
  }
}
