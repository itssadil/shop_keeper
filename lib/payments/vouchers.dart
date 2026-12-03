import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shopkeeper/tills/till_stamp.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// A gift voucher (sold to a customer) or store credit (given instead of a
/// cash refund). Both are money the shop owes until spent.
enum VoucherKind { gift, credit }

/// One change to a voucher's balance.
class VoucherMove {
  const VoucherMove({
    required this.at,
    required this.type,
    required this.amount,
    this.receipt = '',
    this.till = '',
  });

  /// issue, redeem, refund (a redemption given back) or cancel.
  final String type;
  final DateTime at;

  /// Added to the balance (negative for a redemption).
  final double amount;
  final String receipt;
  final String till;

  Map<String, dynamic> toJson() => {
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
    return VoucherMove(
      at: at,
      type: '${j['type'] ?? ''}',
      amount: ProductPricingHelper.toDouble(j['amount']),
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
    all.value
        .where((v) => v.isUsable(now))
        .fold(0.0, (s, v) => s + v.balance),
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
