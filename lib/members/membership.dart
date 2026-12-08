import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shopkeeper/members/barcode_numbers.dart';
import 'package:shopkeeper/sync/sync_logic.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// How a confirmation code reaches a member.
enum MemberChannel { phone, email }

/// Membership card tiers. Blue is free (every new member); Bronze and Gold
/// are bought at the till and add extra discount on top of the tier below.
enum MemberTier {
  blue('Blue'),
  bronze('Bronze'),
  gold('Gold');

  const MemberTier(this.label);
  final String label;

  static MemberTier parse(Object? raw) => MemberTier.values.firstWhere(
    (t) => t.name == raw?.toString().trim().toLowerCase(),
    orElse: () => MemberTier.blue,
  );

  /// "Blue Discount", "Bronze Discount", "Gold Discount".
  String get discountLabel => '$label Discount';

  /// Cart line barcode of a purchasable card ("card-bronze").
  String get cardBarcode => 'card-$name';

  /// Who a product's members-only discount is for when this is its
  /// minimum card: "Blue (Blue, Bronze & Gold)" etc.
  String get eligibleLabel => switch (this) {
    MemberTier.blue => 'Blue (Blue, Bronze & Gold)',
    MemberTier.bronze => 'Bronze (Bronze & Gold)',
    MemberTier.gold => 'Gold (Gold only)',
  };

  /// "a member card" / "a Bronze or Gold card" / "a Gold card".
  String get cardNeeded => switch (this) {
    MemberTier.blue => 'a member card',
    MemberTier.bronze => 'a Bronze or Gold card',
    MemberTier.gold => 'a Gold card',
  };

  /// True when a card of this tier gets a discount for [minimum] cards.
  bool reaches(MemberTier minimum) => index >= minimum.index;
}

/// The store's membership settings:
///
/// - [membershipOn]: the master switch (off by default). Off means a plain
///   store: no registration, no member cards at the till, and members-only
///   discounts are not restricted.
/// - Activity rule: a card whose spend over the last [months] months is
///   below [minSpend] is frozen automatically ([minSpend] 0 = off).
/// - Tiers: Bronze and Gold cards are sold at [bronzePrice] / [goldPrice]
///   and add [bronzeExtra] / [goldExtra] percent on top of a product's
///   members-only discount (Gold = base + Bronze extra + Gold extra). Gold
///   needs Bronze.
@immutable
class MembershipPolicy {
  const MembershipPolicy({
    this.membershipOn = false,
    this.minSpend = defaultMinSpend,
    this.months = defaultMonths,
    this.bronzeOn = false,
    this.bronzePrice = 0,
    this.bronzeExtra = 0,
    this.goldOn = false,
    this.goldPrice = 0,
    this.goldExtra = 0,
    this.bronzeDays = defaultCardDays,
    this.goldDays = defaultCardDays,
    this._updatedAt,
  });

  static final DateTime unsetStamp = DateTime.utc(2000);

  /// How long a bought Bronze or Gold card lasts unless the owner sets
  /// otherwise.
  static const int defaultCardDays = 365;

  /// The periods offered to the owner: 1 to 12 months.
  static const List<int> periods = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];

  /// A new store's minimum spend over the period (the same for Blue,
  /// Bronze and Gold cards).
  static const double defaultMinSpend = 1000;

  /// A new store's period, in months.
  static const int defaultMonths = 3;

  /// "1 month", "3 months".
  static String periodLabel(int months) =>
      months == 1 ? '1 month' : '$months months';

  final bool membershipOn;
  final double minSpend;
  final int months;
  final bool bronzeOn;
  final double bronzePrice;
  final double bronzeExtra;
  final bool goldOn;
  final double goldPrice;
  final double goldExtra;

  /// Days a bought Bronze card lasts before it goes back to Blue.
  final int bronzeDays;

  /// Days a bought Gold card lasts before it goes back to Blue.
  final int goldDays;
  final DateTime? _updatedAt;

  /// When the owner last changed it ([unsetStamp] for the default).
  DateTime get updatedAt => _updatedAt ?? unsetStamp;

  /// The activity (auto-freeze) rule is on.
  bool get autoFreezeOn => minSpend > 0;

  /// Gold only counts while Bronze is on too.
  bool get goldActive => bronzeOn && goldOn;

  /// Tiers that can be bought at the till right now.
  List<MemberTier> get purchasableTiers => [
    if (membershipOn && bronzeOn) MemberTier.bronze,
    if (membershipOn && goldActive) MemberTier.gold,
  ];

  double priceOf(MemberTier tier) => switch (tier) {
    MemberTier.blue => 0,
    MemberTier.bronze => bronzePrice,
    MemberTier.gold => goldPrice,
  };

  /// Days a bought [tier] card lasts (0 for Blue, which never expires).
  int daysOf(MemberTier tier) => switch (tier) {
    MemberTier.blue => 0,
    MemberTier.bronze => bronzeDays,
    MemberTier.gold => goldDays,
  };

  /// Extra discount percent of [tier] over a product's member discount.
  double extraPercentOf(MemberTier tier) => switch (tier) {
    MemberTier.blue => 0,
    MemberTier.bronze => bronzeOn ? bronzeExtra : 0,
    MemberTier.gold =>
      (bronzeOn ? bronzeExtra : 0) + (goldActive ? goldExtra : 0),
  };

  /// What is wrong with these settings, or null when they can be saved.
  String? get problem {
    if (minSpend < 0) return 'Minimum spend can\'t be negative.';
    if (bronzeOn) {
      if (bronzePrice <= 0) return 'Enter the Bronze card price.';
      if (bronzeExtra <= 0) {
        return 'Enter Bronze\'s extra discount (a positive %).';
      }
      if (bronzeDays <= 0) {
        return 'Enter how many days a Bronze card lasts (1 or more).';
      }
    }
    if (goldOn) {
      if (!bronzeOn) return 'Gold needs Bronze to be on.';
      if (goldPrice <= 0) return 'Enter the Gold card price.';
      if (goldExtra <= 0) return 'Enter Gold\'s extra discount (a positive %).';
      if (goldDays <= 0) {
        return 'Enter how many days a Gold card lasts (1 or more).';
      }
    }
    if (bronzeExtra + goldExtra > 100) {
      return 'Extra discounts can\'t add up to more than 100%.';
    }
    return null;
  }

  MembershipPolicy copyWith({
    bool? membershipOn,
    double? minSpend,
    int? months,
    bool? bronzeOn,
    double? bronzePrice,
    double? bronzeExtra,
    bool? goldOn,
    double? goldPrice,
    double? goldExtra,
    int? bronzeDays,
    int? goldDays,
    DateTime? at,
  }) {
    final bool bronze = bronzeOn ?? this.bronzeOn;
    return MembershipPolicy(
      membershipOn: membershipOn ?? this.membershipOn,
      minSpend: minSpend ?? this.minSpend,
      months: months ?? this.months,
      bronzeOn: bronze,
      bronzePrice: bronzePrice ?? this.bronzePrice,
      bronzeExtra: bronzeExtra ?? this.bronzeExtra,
      // Turning Bronze off turns Gold off too.
      goldOn: bronze && (goldOn ?? this.goldOn),
      goldPrice: goldPrice ?? this.goldPrice,
      goldExtra: goldExtra ?? this.goldExtra,
      bronzeDays: bronzeDays ?? this.bronzeDays,
      goldDays: goldDays ?? this.goldDays,
      updatedAt: at ?? updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'membershipOn': membershipOn,
    'minSpend': minSpend,
    'months': months,
    'bronzeOn': bronzeOn,
    'bronzePrice': bronzePrice,
    'bronzeExtra': bronzeExtra,
    'goldOn': goldOn,
    'goldPrice': goldPrice,
    'goldExtra': goldExtra,
    'bronzeDays': bronzeDays,
    'goldDays': goldDays,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  static MembershipPolicy fromJson(Map data) {
    final int months = ProductPricingHelper.toInt(
      data['months'],
      defaultMonths,
    );
    double pos(String key) {
      final double v = ProductPricingHelper.toDouble(data[key]);
      return v < 0 ? 0 : v;
    }

    // Missing (older policies) or not a positive number: the default.
    int days(String key) {
      final int v = ProductPricingHelper.toInt(data[key], defaultCardDays);
      return v > 0 ? v : defaultCardDays;
    }

    final bool bronzeOn = data['bronzeOn'] == true;
    return MembershipPolicy(
      membershipOn: data['membershipOn'] == true,
      // A saved minimum (0 = rule off) is kept; missing: the default.
      minSpend: data.containsKey('minSpend')
          ? pos('minSpend')
          : defaultMinSpend,
      months: periods.contains(months) ? months : defaultMonths,
      bronzeOn: bronzeOn,
      bronzePrice: pos('bronzePrice'),
      bronzeExtra: pos('bronzeExtra'),
      goldOn: bronzeOn && data['goldOn'] == true,
      goldPrice: pos('goldPrice'),
      goldExtra: pos('goldExtra'),
      bronzeDays: days('bronzeDays'),
      goldDays: days('goldDays'),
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
      other is MembershipPolicy && other.encode() == encode();

  @override
  int get hashCode => encode().hashCode;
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
///     memberId, barcode (m-…), name, phone, email, tier, frozen,
///     joinedAt, unfrozenAt, verifiedVia ('phone' | 'email')
///
/// A member has a phone number, an email address or both (each unique);
/// confirmation codes go to either.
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
  /// Changes only the given values. Returns the problem when the result
  /// can't be saved (nothing changes then).
  static String? setPolicy({
    bool? membershipOn,
    double? minSpend,
    int? months,
    bool? bronzeOn,
    double? bronzePrice,
    double? bronzeExtra,
    bool? goldOn,
    double? goldPrice,
    double? goldExtra,
    int? bronzeDays,
    int? goldDays,
  }) {
    DateTime at = DateTime.now().toUtc();
    final DateTime previous = policy.value.updatedAt;
    if (!at.isAfter(previous)) {
      at = previous.add(const Duration(milliseconds: 1));
    }
    final MembershipPolicy next = policy.value.copyWith(
      membershipOn: membershipOn,
      minSpend: minSpend == null ? null : (minSpend < 0 ? 0 : minSpend),
      months: months == null
          ? null
          : (MembershipPolicy.periods.contains(months)
                ? months
                : MembershipPolicy.defaultMonths),
      bronzeOn: bronzeOn,
      bronzePrice: bronzePrice,
      bronzeExtra: bronzeExtra,
      goldOn: goldOn,
      goldPrice: goldPrice,
      goldExtra: goldExtra,
      bronzeDays: bronzeDays,
      goldDays: goldDays,
      at: at,
    );
    final String? problem = next.problem;
    if (problem != null) return problem;
    policy.value = next;
    return null;
  }

  static String _clean(String? v) => (v ?? '').trim();

  /// Phone numbers compare by digits (and a leading +).
  static String normalisePhone(String phone) =>
      phone.trim().replaceAll(RegExp(r'[^0-9+]'), '');

  static bool looksLikePhone(String phone) =>
      RegExp(r'^\+?[0-9]{6,15}$').hasMatch(normalisePhone(phone));

  static bool looksLikeEmail(String email) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.trim());

  /// Problems with a new member's details, or empty when they can be saved.
  /// A phone number, an email address or both; each belongs to one member
  /// only.
  static List<String> validate({
    required String name,
    required String phone,
    String email = '',
  }) => validateFields(name: name, phone: phone, email: email).values.toList();

  /// The same checks as [validate], keyed by the field they belong to:
  /// `name`, `contact` (neither phone nor email given), `phone`, `email`.
  static Map<String, String> validateFields({
    required String name,
    required String phone,
    String email = '',
  }) {
    final Map<String, String> problems = {};
    if (name.trim().isEmpty) problems['name'] = 'Enter the member\'s name.';
    if (phone.trim().isEmpty && email.trim().isEmpty) {
      problems['contact'] = 'Enter a phone number, an email address, or both.';
    }
    final String p = normalisePhone(phone);
    final String e = email.trim().toLowerCase();
    if (phone.trim().isNotEmpty && !looksLikePhone(phone)) {
      problems['phone'] = 'The phone number doesn\'t look right.';
    } else if (p.isNotEmpty &&
        Members.members.any(
          (m) => m is Map && normalisePhone(m['phone']?.toString() ?? '') == p,
        )) {
      problems['phone'] = 'A member with this phone number already exists.';
    }
    if (email.trim().isNotEmpty && !looksLikeEmail(email)) {
      problems['email'] = 'The email address doesn\'t look right.';
    } else if (e.isNotEmpty &&
        Members.members.any(
          (m) => m is Map && _clean(m['email']?.toString()).toLowerCase() == e,
        )) {
      problems['email'] = 'A member with this email address already exists.';
    }
    return problems;
  }

  /// The member's phone number, or ''.
  static String phoneOf(Map member) => _clean(member['phone']?.toString());

  /// The member's email address, or ''.
  static String emailOf(Map member) => _clean(member['email']?.toString());

  /// The ways [member] can get a confirmation code (phone first).
  static List<MemberChannel> channelsOf(Map member) => [
    if (phoneOf(member).isNotEmpty) MemberChannel.phone,
    if (emailOf(member).isNotEmpty) MemberChannel.email,
  ];

  /// Where a code goes on [channel].
  static String addressOf(Map member, MemberChannel channel) =>
      channel == MemberChannel.phone ? phoneOf(member) : emailOf(member);

  /// A short hint of a phone number for staff ("•••• 4567").
  static String maskPhone(String phone) {
    final String digits = normalisePhone(phone);
    return digits.length <= 4
        ? digits
        : '•••• ${digits.substring(digits.length - 4)}';
  }

  /// A short hint of an email address ("j•••@mail.com").
  static String maskEmail(String email) {
    final String a = email.trim();
    final int at = a.indexOf('@');
    if (at <= 1) return a;
    return '${a[0]}•••${a.substring(at)}';
  }

  /// A short hint of [address] on [channel].
  static String mask(String address, MemberChannel channel) =>
      channel == MemberChannel.phone ? maskPhone(address) : maskEmail(address);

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
    'tier': MemberTier.blue.name,
    'frozen': false,
    'joinedAt': (now ?? DateTime.now()).toIso8601String(),
  };

  /// Adds a member whose phone or email was confirmed with a code.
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
    if (!p.autoFreezeOn) return MemberStatus.active;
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

  /// Members whose name, `m-` card number, phone or email contains [query].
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
            emailOf(m).toLowerCase().contains(q) ||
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

  /// The master switch is on.
  static bool get isOn => policy.value.membershipOn;

  /// The tier [member] has now: a Bronze or Gold card past its
  /// `expiresAt` counts as Blue straight away (also before
  /// [expireIfDue] has saved the change).
  static MemberTier tierOf(Map member, {DateTime? now}) {
    final MemberTier stored = MemberTier.parse(member['tier']);
    if (stored == MemberTier.blue) return stored;
    final DateTime? ends = expiresAt(member);
    if (ends != null && !ends.isAfter(now ?? DateTime.now())) {
      return MemberTier.blue;
    }
    return stored;
  }

  /// When [member]'s Bronze / Gold card runs out (null: Blue, or a card
  /// bought before cards expired).
  static DateTime? expiresAt(Map member) =>
      DateTime.tryParse(member['expiresAt']?.toString() ?? '')?.toLocal();

  /// Gives [member] the bought [tier], valid for the policy's days for that
  /// tier. A higher tier replaces the current one and starts its own
  /// period; buying the same tier again renews it, adding the days to what
  /// is left. A lower tier than the member has changes nothing. True when
  /// the member changed.
  static bool upgrade(
    Map member,
    MemberTier tier, {
    DateTime? now,
    MembershipPolicy? rule,
  }) {
    if (tier == MemberTier.blue) return false;
    final DateTime t = now ?? DateTime.now();
    final MemberTier current = tierOf(member, now: t);
    if (tier.index < current.index) return false;
    final int days = (rule ?? policy.value).daysOf(tier);
    DateTime from = t;
    final DateTime? ends = expiresAt(member);
    if (tier == current && ends != null && ends.isAfter(t)) from = ends;
    member['tier'] = tier.name;
    member['tierSince'] = t.toUtc().toIso8601String();
    member['expiresAt'] = from
        .add(Duration(days: days))
        .toUtc()
        .toIso8601String();
    member.remove('expiredAt');
    return true;
  }

  /// Puts an expired Bronze / Gold card back on Blue (and notes when).
  /// A Bronze / Gold card bought before cards expired gets its period
  /// counted from now. True when [member] changed.
  static bool expireIfDue(Map member, {DateTime? now, MembershipPolicy? rule}) {
    final MemberTier stored = MemberTier.parse(member['tier']);
    if (stored == MemberTier.blue) return false;
    final DateTime t = now ?? DateTime.now();
    final DateTime? ends = expiresAt(member);
    if (ends == null) {
      final int days = (rule ?? policy.value).daysOf(stored);
      member['expiresAt'] = t
          .add(Duration(days: days))
          .toUtc()
          .toIso8601String();
      return true;
    }
    if (ends.isAfter(t)) return false;
    member['tier'] = MemberTier.blue.name;
    member['expiredAt'] = t.toUtc().toIso8601String();
    member.remove('expiresAt');
    member.remove('tierSince');
    return true;
  }

  /// Runs [expireIfDue] over every member (and the sale's member). Returns
  /// how many changed; the caller saves them.
  static int expireDue({DateTime? now}) {
    int changed = 0;
    for (final dynamic m in Members.members) {
      if (m is Map && expireIfDue(m, now: now)) changed++;
    }
    final Map<String, dynamic>? sale = Cart.member;
    if (sale != null && !Members.members.contains(sale)) {
      expireIfDue(sale, now: now);
    }
    return changed;
  }

  /// "Expires in 364 days (2 Dec 2027)" for a Bronze / Gold card; null for
  /// Blue.
  static String? expiryLabel(Map member, {DateTime? now}) {
    final DateTime t = now ?? DateTime.now();
    if (tierOf(member, now: t) == MemberTier.blue) return null;
    final DateTime? ends = expiresAt(member);
    if (ends == null) return null;
    final int days = DateTime(
      ends.year,
      ends.month,
      ends.day,
    ).difference(DateTime(t.year, t.month, t.day)).inDays;
    final String when = days <= 0
        ? 'Expires today'
        : 'Expires in $days ${days == 1 ? 'day' : 'days'}';
    return '$when (${formatDay(ends)})';
  }

  static const List<String> _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  /// "2 Dec 2027".
  static String formatDay(DateTime d) =>
      '${d.day} ${_months[d.month - 1]} ${d.year}';

  /// True when a product line gets its discount: always, unless the
  /// product's discount is for members only while membership is on. A
  /// completed sale's line keeps what was decided at checkout
  /// (`memberUnlocked`).
  static bool discountUnlocked(Map line) {
    if (line['membersOnly'] != true) return true;
    final dynamic decided = line['memberUnlocked'];
    if (decided is bool) return decided;
    if (!isOn) return true; // a plain store: no members-only rule
    final Map<String, dynamic>? member = Cart.member;
    // The member's effective tier (an expired card counts as Blue) must
    // reach the product's minimum card.
    return member != null && tierOf(member).reaches(minTierOf(line));
  }

  /// Key on a product: the lowest card tier its members-only discount is
  /// for ('blue', 'bronze' or 'gold'). Missing means Blue (every member).
  static const String minTierKey = 'memberMinTier';

  /// The lowest card tier that gets [line]'s members-only discount. Only
  /// a Free Product offer has one; a percentage or amount discount is for
  /// every member (Blue and up).
  static MemberTier minTierOf(Map line) =>
      isFreeOffer(line) ? MemberTier.parse(line[minTierKey]) : MemberTier.blue;

  /// A "buy X get Y free" product.
  static bool isFreeOffer(Map line) {
    final String t = (line['discountType']?.toString() ?? '')
        .toLowerCase()
        .trim();
    return t == 'free item' || t == 'free';
  }

  /// Why [member] can't buy a [tier] card, or null when it is an upgrade.
  /// Cards only go up (Blue → Bronze → Gold) from the member's effective
  /// tier: the same card again or a lower one is refused.
  static String? cardPurchaseProblem(Map? member, MemberTier tier) {
    if (member == null) return null;
    final MemberTier now = tierOf(member);
    if (tier.index > now.index) return null;
    final String name = member['name']?.toString().trim() ?? '';
    final String who = name.isEmpty ? 'This member' : name;
    return '$who already has a ${now.label} card. Members can only upgrade '
        'to a higher card (Blue → Bronze → Gold), not buy the same card '
        'again or a lower one.';
  }

  /// The tier whose discount a line gets (null: not a member price).
  static MemberTier? lineTier(Map line) {
    if (line['membersOnly'] != true) return null;
    final dynamic stamped = line['memberTier'];
    if (stamped is String) {
      return stamped.isEmpty ? null : MemberTier.parse(stamped);
    }
    final dynamic decided = line['memberUnlocked'];
    if (decided is bool) return decided ? MemberTier.blue : null;
    final Map<String, dynamic>? member = Cart.member;
    if (!isOn || member == null) return null;
    final MemberTier tier = tierOf(member);
    return tier.reaches(minTierOf(line)) ? tier : null;
  }

  /// Extra percent a line gets for the member's tier (on top of the
  /// product's members-only discount).
  static double extraPercentFor(Map line) {
    if (line['membersOnly'] != true || !discountUnlocked(line)) return 0;
    final dynamic stamped = line['memberExtraPercent'];
    if (stamped is num) return stamped.toDouble();
    if (line['memberUnlocked'] is bool) return 0; // decided before tiers
    final MemberTier? tier = lineTier(line);
    return tier == null ? 0 : policy.value.extraPercentOf(tier);
  }

  /// Decides a members-only [line] for a customer whose card is [tier]
  /// (null: no member): below the product's minimum card there is no
  /// discount and no free item.
  static void stampLine(Map line, MemberTier? tier) {
    if (line['membersOnly'] != true) return;
    final MemberTier? got = tier != null && tier.reaches(minTierOf(line))
        ? tier
        : null;
    line['memberUnlocked'] = got != null;
    line['memberTier'] = got?.name ?? '';
    line['memberExtraPercent'] = got == null
        ? 0.0
        : policy.value.extraPercentOf(got);
  }

  /// Stamps a sale (and its lines) with the verified member and tier.
  static void stampSale(Map<String, dynamic> sale) {
    final Map<String, dynamic>? member = isOn ? Cart.member : null;
    final MemberTier? tier = member == null ? null : tierOf(member);
    final dynamic items = sale['items'];
    if (items is List) {
      for (final dynamic line in items) {
        if (line is! Map || line['membersOnly'] != true) continue;
        if (!isOn) {
          // Membership off: an ordinary discount for everyone.
          line['memberUnlocked'] = true;
          line['memberTier'] = '';
          line['memberExtraPercent'] = 0.0;
        } else {
          stampLine(line, tier);
        }
      }
    }
    if (member == null) return;
    sale['memberId'] = member[idKey];
    sale['memberName'] = member['name'];
    sale['memberCard'] = member['barcode'];
    sale['memberTier'] = tier!.name;
  }

  // ---------------------------------------------------------------------------
  // Bronze / Gold cards sold at the till
  // ---------------------------------------------------------------------------

  /// A cart line selling a [tier] card at the policy's price.
  static Map<String, dynamic> cardLine(MemberTier tier) => {
    'type': 'membershipCard',
    'tier': tier.name,
    'name': '${tier.label} Membership Card',
    'barcode': tier.cardBarcode,
    'price': policy.value.priceOf(tier),
    'ogPrice': policy.value.priceOf(tier),
    'quantity': 1,
    'isSelected': true,
    'discountType': 'amount',
    'discountValue': 0.0,
  };

  static bool isCardLine(dynamic line) =>
      line is Map && line['type'] == 'membershipCard';

  /// The highest card tier being bought in [lines], or null.
  static MemberTier? cardTierIn(List lines) {
    MemberTier? best;
    for (final dynamic l in lines) {
      if (!isCardLine(l) || (l as Map)['isSelected'] == false) continue;
      final MemberTier t = MemberTier.parse(l['tier']);
      if (best == null || t.index > best.index) best = t;
    }
    return best;
  }
}
