import 'package:shopkeeper/payments/split_payment.dart';
import 'package:shopkeeper/payments/vouchers.dart';

/// How money goes back on a refund or void.
class RefundTenders {
  RefundTenders._();

  /// Key on a refund entry: the store credit issued for it.
  static const String creditCodeKey = 'creditCode';

  /// Pays [amount] back for [sale] and notes how on [entry] (the refund's
  /// history entry, or the sale itself for a void):
  ///
  /// * [toStoreCredit]: the whole amount becomes new store credit (for the
  ///   sale's member when it had one); no cash leaves the drawer.
  /// * otherwise each tender gets its share back; shares paid with gift
  ///   vouchers / store credit go back onto those vouchers, the rest is
  ///   paid back the way it was paid.
  ///
  /// Returns the store credit issued, if any.
  static Voucher? settle(
    Map sale,
    Map<String, dynamic> entry,
    double amount, {
    bool toStoreCredit = false,
    String receipt = '',
    DateTime? now,
  }) {
    if (amount <= 0.004) return null;
    if (toStoreCredit) {
      final Voucher credit = Vouchers.issue(
        kind: VoucherKind.credit,
        amount: amount,
        memberId: sale['memberId']?.toString() ?? '',
        memberName: sale['memberName']?.toString() ?? '',
        receipt: receipt,
        now: now,
      );
      entry[SalePayments.refundMethodKey] = Vouchers.creditMethod;
      entry[creditCodeKey] = credit.code;
      return credit;
    }
    for (final TenderPart share in SalePayments.share(sale, amount)) {
      if (share.voucherCode.isEmpty) continue;
      Vouchers.giveBack(
        share.voucherCode,
        share.amount,
        receipt: receipt,
        now: now,
      );
    }
    return null;
  }
}
