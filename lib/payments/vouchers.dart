import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// A gift voucher (sold to a customer) or store credit (given instead of a
/// cash refund). Both are money the shop owes until spent.
enum VoucherKind { gift, credit }

/// One change to a voucher's balance. Moves are append-only and carry an
/// [id], so tills can sync them through Firestore and merge them without
/// ever losing or double-counting a redemption.
class VoucherMove {
  const VoucherMove({
    this.id = '',
    required this.at,
    required this.type,
    required this.amount,
    this.receipt = '',
    this.till = '',
  });

  /// Unique across tills.
  final String id;

  /// issue, redeem, refund (a redemption given back) or cancel.
  final String type;
  final DateTime at;

  /// Added to the balance (negative for a redemption).
  final double amount;
  final String receipt;
  final String till;

  Map<String, dynamic> toJson() => {
    'id': id,
    'at': at.toIso8601String(),
    'type': type,
    'amount': amount,
    if (receipt.isNotEmpty) 'receipt': receipt,
    if (till.isNotEmpty) 'till': till,
  };

  static VoucherMove? fromJson(dynamic j) {
    if (j is! Map) return null;
    final DateTime? at = DateTime.tryParse('${j['at'] ?? ''}');
    if (at == null) return null;
    final String type = '${j['type'] ?? ''}';
    final double amount = ProductPricingHelper.toDouble(j['amount']);
    final String id = '${j['id'] ?? ''}'.trim();
    return VoucherMove(
      // Moves saved before ids existed get a stable one from their content.
      id: id.isNotEmpty
          ? id
          : 'legacy-${at.microsecondsSinceEpoch}-$type-${amount.toStringAsFixed(2)}',
      at: at,
      type: type,
      amount: amount,
      receipt: '${j['receipt'] ?? ''}',
      till: '${j['till'] ?? ''}',
    );
  }
}

@immutable
class Voucher {
  const Voucher({
    required this.code,
    required this.kind,
    required this.balance,
    required this.initial,
    required this.issuedAt,
    this.memberId = '',
    this.memberName = '',
    this.expiresAt,
    this.moves = const [],
  });

  final String code;
  final VoucherKind kind;
  final double balance;
  final double initial;
  final DateTime issuedAt;
  final String memberId;
  final String memberName;
  final DateTime? expiresAt;
  final List<VoucherMove> moves;

  bool isExpired([DateTime? now]) {
    final DateTime? e = expiresAt;
    return e != null && (now ?? DateTime.now()).isAfter(e);
  }

  bool isUsable([DateTime? now]) => balance >= 0.005 && !isExpired(now);

  String get kindLabel =>
      kind == VoucherKind.gift ? Vouchers.giftMethod : Vouchers.creditMethod;

  Voucher _with(double newBalance, VoucherMove move) => Voucher(
    code: code,
    kind: kind,
    balance: ProductPricingHelper.roundMoney(newBalance),
    initial: initial,
    issuedAt: issuedAt,
    memberId: memberId,
    memberName: memberName,
    expiresAt: expiresAt,
    moves: [...moves, move],
  );

  /// A copy holding [all] moves (merged, by time) with the balance they add
  /// up to.
  Voucher withMoves(List<VoucherMove> all) {
    final List<VoucherMove> sorted = List.of(all)
      ..sort((a, b) {
        final int t = a.at.compareTo(b.at);
        return t != 0 ? t : a.id.compareTo(b.id);
      });
    return Voucher(
      code: code,
      kind: kind,
      balance: ProductPricingHelper.roundMoney(
        sorted.fold(0.0, (s, m) => s + m.amount),
      ),
      initial: initial,
      issuedAt: issuedAt,
      memberId: memberId,
      memberName: memberName,
      expiresAt: expiresAt,
      moves: sorted,
    );
  }

  /// The voucher without its balance and moves (what never changes).
  Map<String, dynamic> headerJson() => toJson()
    ..remove('balance')
    ..remove('moves');

  Map<String, dynamic> toJson() => {
    'code': code,
    'kind': kind.name,
    'balance': balance,
    'initial': initial,
    'issuedAt': issuedAt.toIso8601String(),
    if (memberId.isNotEmpty) 'memberId': memberId,
    if (memberName.isNotEmpty) 'memberName': memberName,
    if (expiresAt != null) 'expiresAt': expiresAt!.toIso8601String(),
    'moves': [for (final VoucherMove m in moves) m.toJson()],
  };

  static Voucher? fromJson(dynamic j) {
    if (j is! Map) return null;
    final String code = '${j['code'] ?? ''}'.trim();
    final DateTime? issued = DateTime.tryParse('${j['issuedAt'] ?? ''}');
    if (code.isEmpty || issued == null) return null;
    return Voucher(
      code: code,
      kind: j['kind'] == 'credit' ? VoucherKind.credit : VoucherKind.gift,
      balance: ProductPricingHelper.toDouble(j['balance']),
      initial: ProductPricingHelper.toDouble(j['initial']),
      issuedAt: issued,
      memberId: '${j['memberId'] ?? ''}',
      memberName: '${j['memberName'] ?? ''}',
      expiresAt: DateTime.tryParse('${j['expiresAt'] ?? ''}'),
      moves: [
        for (final dynamic m in (j['moves'] as List?) ?? const [])
          ?VoucherMove.fromJson(m),
      ],
    );
  }
}

/// Gift vouchers and store credit for this store: issue, look up, check,
/// redeem (as a tender at checkout), give back, and the total still owed.
class Vouchers {
  Vouchers._();

  /// Payment method names used on sales and refunds.
  static const String giftMethod = 'Gift voucher';
  static const String creditMethod = 'Store credit';

  /// Gift vouchers are valid for this long (store credit doesn't expire).
  static const Duration giftValidity = Duration(days: 365);

  static const double maxAmount = 10000;

  static final ValueNotifier<List<Voucher>> all = ValueNotifier(const []);

  /// Called after every change (saves the store).
  static VoidCallback? onChanged;

  static bool isVoucherMethod(String method) =>
      method == giftMethod || method == creditMethod;

  /// True for payment methods the shop added that mean a voucher ("Gift
  /// Voucher", "Gift card", "Store credit"...). Taking one of those as a
  /// plain tender would complete a sale without checking or using any
  /// voucher, so checkout sends them to the voucher check instead.
  static bool isVoucherLikeMethod(String method) {
    final String m = method.toLowerCase().trim();
    return m.contains('voucher') ||
        m.contains('gift card') ||
        m.contains('giftcard') ||
        m.contains('store credit');
  }

  /// [methods] without the voucher-like ones (never empty: Cash then).
  static List<String> plainMethods(List<String> methods) {
    final List<String> plain = [
      for (final String m in methods)
        if (!isVoucherLikeMethod(m)) m,
    ];
    return plain.isEmpty ? const ['Cash'] : plain;
  }

  static void load(dynamic json) {
    all.value = [
      if (json is List)
        for (final dynamic j in json) ?Voucher.fromJson(j),
    ];
  }

  static List<Map<String, dynamic>> toJsonList() => [
    for (final Voucher v in all.value) v.toJson(),
  ];

  /// Money owed on unspent, unexpired vouchers and credit (a liability).
  static double outstanding([DateTime? now]) => ProductPricingHelper.roundMoney(
    all.value.where((v) => v.isUsable(now)).fold(0.0, (s, v) => s + v.balance),
  );

  static String _norm(String code) =>
      code.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  static Voucher? find(String code) {
    final String n = _norm(code);
    if (n.isEmpty) return null;
    for (final Voucher v in all.value) {
      if (_norm(v.code) == n) return v;
    }
    return null;
  }

  /// Unspent store credit held for a member.
  static List<Voucher> creditFor(String memberId) => [
    for (final Voucher v in all.value)
      if (memberId.isNotEmpty && v.memberId == memberId && v.isUsable()) v,
  ];

  // No 0/O or 1/I so codes can be read out and typed.
  static const String _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static Random _rng = Random.secure();

  @visibleForTesting
  static set debugRandom(Random r) => _rng = r;

  /// A move id no other till will pick.
  static String newMoveId(DateTime at) =>
      '${at.microsecondsSinceEpoch.toRadixString(36)}-'
      '${List.generate(8, (_) => _alphabet[_rng.nextInt(_alphabet.length)]).join()}';

  /// Merges moves downloaded from the store database (another till's
  /// issues, redemptions and refunds). Each entry is the voucher's
  /// [Voucher.headerJson] and one [VoucherMove] as JSON; moves already here
  /// are skipped, so applying the same download twice changes nothing.
  /// Returns true when anything changed. Doesn't call [onChanged] (the
  /// caller saves).
  static bool applyRemote(Iterable<(Map header, Map move)> incoming) {
    final Map<String, Voucher> byCode = {
      for (final Voucher v in all.value) _norm(v.code): v,
    };
    final Map<String, List<VoucherMove>> added = {};
    for (final (Map header, Map moveJson) in incoming) {
      final VoucherMove? move = VoucherMove.fromJson(moveJson);
      if (move == null) continue;
      final String key = _norm('${header['code'] ?? ''}');
      if (key.isEmpty) continue;
      Voucher? v = byCode[key];
      if (v == null) {
        v = Voucher.fromJson({...header, 'balance': 0, 'moves': const []});
        if (v == null) continue;
        byCode[key] = v;
      }
      final List<VoucherMove> extra = added.putIfAbsent(key, () => []);
      if (v.moves.any((m) => m.id == move.id) ||
          extra.any((m) => m.id == move.id)) {
        continue;
      }
      extra.add(move);
    }
    bool changed = false;
    for (final MapEntry<String, List<VoucherMove>> e in added.entries) {
      if (e.value.isEmpty) continue;
      final Voucher v = byCode[e.key]!;
      byCode[e.key] = v.withMoves([...v.moves, ...e.value]);
      changed = true;
    }
    if (!changed) return false;
    // Keep this till's order; new vouchers go at the end.
    final List<Voucher> next = [];
    final Set<String> placed = {};
    for (final Voucher v in all.value) {
      final String k = _norm(v.code);
      next.add(byCode[k]!);
      placed.add(k);
    }
    for (final MapEntry<String, Voucher> e in byCode.entries) {
      if (!placed.contains(e.key)) next.add(e.value);
    }
    all.value = next;
    return true;
  }

  static String newCode(VoucherKind kind) {
    String code;
    do {
      final String body = List.generate(
        8,
        (_) => _alphabet[_rng.nextInt(_alphabet.length)],
      ).join();
      code =
          '${kind == VoucherKind.gift ? 'GV' : 'SC'}-'
          '${body.substring(0, 4)}-${body.substring(4)}';
    } while (find(code) != null);
    return code;
  }

  static void _replace(Voucher v) {
    all.value = [
      for (final Voucher x in all.value)
        if (x.code == v.code) v else x,
    ];
    onChanged?.call();
  }

  /// Issues a gift voucher or store credit worth [amount].
  static Voucher issue({
    required VoucherKind kind,
    required double amount,
    String memberId = '',
    String memberName = '',
    String receipt = '',
    DateTime? now,
  }) {
    final double value = ProductPricingHelper.roundMoney(amount);
    if (value <= 0) throw ArgumentError('Enter an amount above zero.');
    if (value > maxAmount) {
      throw ArgumentError('The most one voucher can hold is $maxAmount.');
    }
    final DateTime at = now ?? DateTime.now();
    final Voucher v = Voucher(
      code: newCode(kind),
      kind: kind,
      balance: value,
      initial: value,
      issuedAt: at,
      memberId: memberId,
      memberName: memberName,
      expiresAt: kind == VoucherKind.gift ? at.add(giftValidity) : null,
      moves: [
        VoucherMove(
          id: newMoveId(at),
          at: at,
          type: 'issue',
          amount: value,
          receipt: receipt,
          till: TillStamp.currentName,
        ),
      ],
    );
    all.value = [...all.value, v];
    onChanged?.call();
    return v;
  }

  /// Why [code] can't pay (null when it can).
  static String? problemWith(String code, {DateTime? now}) {
    final Voucher? v = find(code);
    if (v == null) return 'No voucher or store credit with that code.';
    if (v.isExpired(now)) return '${v.code} expired.';
    if (v.balance < 0.005) return '${v.code} has no balance left.';
    return null;
  }

  /// How much of [due] the voucher can pay (0 when it can't).
  static double usableFor(String code, double due, {DateTime? now}) {
    if (problemWith(code, now: now) != null || due <= 0) return 0;
    final double bal = find(code)!.balance;
    return ProductPricingHelper.roundMoney(bal < due ? bal : due);
  }

  /// Takes [amount] off the voucher's balance. Throws [StateError] when it
  /// can't (unknown, expired or not enough left).
  static Voucher redeem(
    String code,
    double amount, {
    String receipt = '',
    DateTime? now,
  }) {
    final String? problem = problemWith(code, now: now);
    if (problem != null) throw StateError(problem);
    final Voucher v = find(code)!;
    final double value = ProductPricingHelper.roundMoney(amount);
    if (value <= 0 || value > v.balance + 0.004) {
      throw StateError('${v.code} only has ${v.balance.toStringAsFixed(2)}.');
    }
    final Voucher next = v._with(
      v.balance - value,
      VoucherMove(
        id: newMoveId(now ?? DateTime.now()),
        at: now ?? DateTime.now(),
        type: 'redeem',
        amount: -value,
        receipt: receipt,
        till: TillStamp.currentName,
      ),
    );
    _replace(next);
    return next;
  }

  /// Puts [amount] back on a voucher (its sale was refunded or voided).
  static Voucher? giveBack(
    String code,
    double amount, {
    String receipt = '',
    DateTime? now,
  }) {
    final Voucher? v = find(code);
    final double value = ProductPricingHelper.roundMoney(amount);
    if (v == null || value <= 0) return null;
    final Voucher next = v._with(
      v.balance + value,
      VoucherMove(
        id: newMoveId(now ?? DateTime.now()),
        at: now ?? DateTime.now(),
        type: 'refund',
        amount: value,
        receipt: receipt,
        till: TillStamp.currentName,
      ),
    );
    _replace(next);
    return next;
  }
}
