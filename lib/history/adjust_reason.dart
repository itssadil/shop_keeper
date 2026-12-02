import 'package:flutter/material.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// Why a sale was refunded, partly refunded, replaced or voided, plus an
/// optional short audit note. Both are saved on the adjustment record (the
/// refund / replacement entry) and on the sale itself, and shown in History
/// details and on receipts.
class AdjustReason {
  AdjustReason._();

  /// Quick-pick reasons offered as chips.
  static const List<String> reasons = [
    'Wrong item',
    'Damaged',
    'Customer changed mind',
    'Pricing error',
    'Other',
  ];

  static const String reasonKey = 'reason';
  static const String noteKey = 'reasonNote';

  /// Longest audit note kept.
  static const int maxNoteLength = 120;

  static String reasonOf(Map? record) =>
      record?[reasonKey]?.toString().trim() ?? '';

  static String noteOf(Map? record) =>
      record?[noteKey]?.toString().trim() ?? '';

  static bool hasAny(Map? record) =>
      reasonOf(record).isNotEmpty || noteOf(record).isNotEmpty;

  static String _clean(String note) {
    final String t = note.trim().replaceAll(RegExp(r'\s+'), ' ');
    return t.length > maxNoteLength ? t.substring(0, maxNoteLength) : t;
  }

  /// Writes [reason] / [note] on [record] (nothing when both are empty).
  static void stamp(Map record, {String? reason, String note = ''}) {
    final String r = reason?.trim() ?? '';
    final String n = _clean(note);
    if (r.isNotEmpty) record[reasonKey] = r;
    if (n.isNotEmpty) record[noteKey] = n;
  }

  /// Stamps the adjustment [record] and also the [sale] (as its latest
  /// adjustment reason), plus `<kind>Reason` / `<kind>ReasonNote` on the sale
  /// for a full refund or a void (those have no section of their own).
  static void stampSale(
    Map sale, {
    required String kind,
    String? reason,
    String note = '',
    Map? record,
  }) {
    if (record != null) stamp(record, reason: reason, note: note);
    final String r = reason?.trim() ?? '';
    final String n = _clean(note);
    if (r.isEmpty && n.isEmpty) return;
    sale['lastAdjustKind'] = kind;
    sale['lastAdjustReason'] = r;
    sale['lastAdjustNote'] = n;
    if (kind == 'void' || kind == 'refund') {
      if (r.isNotEmpty) sale['${kind}Reason'] = r;
      if (n.isNotEmpty) sale['${kind}ReasonNote'] = n;
    }
  }

  /// "Reason" / "Note" receipt rows for an adjustment record.
  static List<ReceiptRow> rows(Map? record) => [
    if (reasonOf(record).isNotEmpty)
      ReceiptRow('Reason', reasonOf(record), tone: ReceiptTone.muted),
    if (noteOf(record).isNotEmpty)
      ReceiptRow('Note', noteOf(record), tone: ReceiptTone.muted),
  ];

  /// Rows for the receipt header of a voided / fully refunded sale.
  static List<ReceiptRow> saleRows(Map sale) {
    final List<ReceiptRow> out = [];
    for (final String kind in const ['void', 'refund']) {
      final String r = sale['${kind}Reason']?.toString().trim() ?? '';
      final String n = sale['${kind}ReasonNote']?.toString().trim() ?? '';
      final String label = kind == 'void' ? 'Void' : 'Refund';
      if (r.isNotEmpty) out.add(ReceiptRow('$label reason', r));
      if (n.isNotEmpty) out.add(ReceiptRow('$label note', n));
    }
    return out;
  }

  /// One line per recorded reason, for History details:
  /// "Void: Damaged — box crushed".
  static List<String> historyLines(Map sale) {
    String line(String label, String r, String n) =>
        '$label: ${r.isEmpty ? 'No reason' : r}${n.isEmpty ? '' : ' — $n'}';
    final List<String> out = [];
    for (final dynamic e in (sale['receiptChain'] as List?) ?? const []) {
      if (e is! Map || !hasAny(e)) continue;
      final String stage = e['stage']?.toString() ?? 'Adjustment';
      out.add(line(_stageLabel(stage), reasonOf(e), noteOf(e)));
    }
    final String vr = sale['voidReason']?.toString().trim() ?? '';
    final String vn = sale['voidReasonNote']?.toString().trim() ?? '';
    if (vr.isNotEmpty || vn.isNotEmpty) out.add(line('Void', vr, vn));
    return out;
  }

  static String _stageLabel(String stage) {
    final String s = stage.trim();
    if (s == 'REFUNDED') return 'Refund';
    if (s.isEmpty) return 'Adjustment';
    return s[0] + s.substring(1).toLowerCase();
  }
}

/// Reason chips plus an optional audit note field.
class AdjustReasonPicker extends StatefulWidget {
  const AdjustReasonPicker({
    super.key,
    required this.onChanged,
    this.initialReason,
  });

  final void Function(String? reason, String note) onChanged;
  final String? initialReason;

  @override
  State<AdjustReasonPicker> createState() => _AdjustReasonPickerState();
}

class _AdjustReasonPickerState extends State<AdjustReasonPicker> {
  final TextEditingController _note = TextEditingController();
  String? _reason;

  @override
  void initState() {
    super.initState();
    _reason = widget.initialReason;
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _emit() => widget.onChanged(_reason, _note.text);

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Column(
      key: const Key('adjust-reason'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Reason',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final String r in AdjustReason.reasons)
              ChoiceChip(
                key: Key('reason-$r'),
                label: Text(r, style: const TextStyle(fontSize: 12)),
                visualDensity: VisualDensity.compact,
                selected: _reason == r,
                onSelected: (on) {
                  setState(() => _reason = on ? r : null);
                  _emit();
                },
              ),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          key: const Key('adjust-reason-note'),
          controller: _note,
          maxLength: AdjustReason.maxNoteLength,
          decoration: const InputDecoration(
            labelText: 'Audit note (optional)',
            isDense: true,
            counterText: '',
          ),
          onChanged: (_) => _emit(),
        ),
      ],
    );
  }
}

/// Asks to confirm a void, with a reason and note. Null when cancelled.
Future<({String? reason, String note})?> askVoidReason(
  BuildContext context, {
  String receipt = '',
}) {
  String? reason;
  String note = '';
  return showDialog<({String? reason, String note})>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(receipt.isEmpty ? 'Void sale?' : 'Void sale $receipt?'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'The whole sale is cancelled and its items go back in stock.',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              AdjustReasonPicker(
                onChanged: (r, n) {
                  reason = r;
                  note = n;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: const Key('confirm-void'),
          onPressed: () => Navigator.pop(ctx, (reason: reason, note: note)),
          child: const Text('Void sale'),
        ),
      ],
    ),
  );
}
