import 'package:flutter/material.dart';
import 'package:shopkeeper/cart/parked_carts.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';

/// "Park sale" and the parked-sales badge as chips, after [leading] (the
/// membership card chips) in one wrapping row.
class ParkedCartsBar extends StatelessWidget {
  const ParkedCartsBar({
    super.key,
    required this.onCartChanged,
    this.leading = const [],
  });

  /// Chips shown first in the row (e.g. Bronze / Gold card).
  final List<Widget> leading;

  /// The active cart changed (parked or resumed): recompute totals.
  final VoidCallback onCartChanged;

  static String _money(double v) =>
      '${Currencies.selectedSymbol}${v.toStringAsFixed(2)}';

  void _snack(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  Future<void> _park(BuildContext context) async {
    if (ParkedCarts.isFull) {
      _snack(
        context,
        '${ParkedCarts.maxParked} sales are already parked. Resume or '
        'delete one first.',
      );
      return;
    }
    final String? text = await showDialog<String>(
      context: context,
      builder: (_) => const _ParkDialog(),
    );
    if (text == null || !context.mounted) return;
    final ParkedCart? parked = ParkedCarts.park(note: text);
    if (parked == null) return;
    onCartChanged();
    _snack(
      context,
      'Sale parked (${_money(parked.total)}). Ready for the next customer.',
    );
  }

  Future<void> _openList(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) => SafeArea(
        child: ValueListenableBuilder<List<ParkedCart>>(
          valueListenable: ParkedCarts.parked,
          builder: (context, carts, _) {
            final p = context.pal;
            if (carts.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Text('No parked sales.', textAlign: TextAlign.center),
              );
            }
            return ListView(
              key: const Key('parked-list'),
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              children: [
                Text(
                  'Parked sales',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Resuming brings the items, discounts and member back. '
                  'Stock is checked again at checkout.',
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
                const SizedBox(height: 8),
                for (final ParkedCart c in carts)
                  Card(
                    key: Key('parked-${c.id}'),
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    child: ListTile(
                      contentPadding: const EdgeInsets.only(left: 14, right: 8),
                      title: Text(
                        '${c.itemCount} item${c.itemCount == 1 ? '' : 's'} · '
                        '${_money(c.total)}',
                      ),
                      subtitle: Text(
                        [
                          'Parked ${ReceiptData.formatDate(c.parkedAt).substring(11)}',
                          if (c.memberName.isNotEmpty) c.memberName,
                          if (c.note.isNotEmpty) c.note,
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: Key('delete-parked-${c.id}'),
                            tooltip: 'Delete',
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              color: p.danger,
                            ),
                            onPressed: () {
                              ParkedCarts.remove(c.id);
                              if (ParkedCarts.count == 0) {
                                Navigator.pop(sheetCtx);
                              }
                              _snack(context, 'Parked sale deleted.');
                            },
                          ),
                          FilledButton(
                            key: Key('resume-parked-${c.id}'),
                            onPressed: () {
                              final bool swapping = ParkedCarts.canPark;
                              if (ParkedCarts.resume(c.id) == null) {
                                _snack(context, 'Could not resume that sale.');
                                return;
                              }
                              Navigator.pop(sheetCtx);
                              onCartChanged();
                              _snack(
                                context,
                                swapping
                                    ? 'Sale resumed. The previous cart was '
                                          'parked.'
                                    : 'Sale resumed.',
                              );
                            },
                            child: const Text('Resume'),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<ParkedCart>>(
      valueListenable: ParkedCarts.parked,
      builder: (context, carts, _) {
        final bool canPark = ParkedCarts.canPark;
        if (leading.isEmpty && !canPark && carts.isEmpty) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Wrap(
            key: const Key('sell-action-chips'),
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ...leading,
              if (canPark)
                ActionChip(
                  key: const Key('park-sale'),
                  onPressed: () => _park(context),
                  avatar: const Icon(
                    Icons.pause_circle_outline_rounded,
                    size: 18,
                  ),
                  label: const Text('Park sale'),
                ),
              if (carts.isNotEmpty)
                Badge.count(
                  count: carts.length,
                  child: ActionChip(
                    key: const Key('parked-carts'),
                    onPressed: () => _openList(context),
                    avatar: const Icon(
                      Icons.history_toggle_off_rounded,
                      size: 18,
                    ),
                    label: Text('Parked (${carts.length})'),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Asks to park the sale, with an optional note. Pops the note (possibly
/// empty) to park, or null to cancel.
class _ParkDialog extends StatefulWidget {
  const _ParkDialog();

  @override
  State<_ParkDialog> createState() => _ParkDialogState();
}

class _ParkDialogState extends State<_ParkDialog> {
  final TextEditingController _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Park this sale?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'The cart is kept on hold and emptied for the next customer. '
              'No stock is taken until the sale is completed.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('park-note'),
              controller: _note,
              maxLength: 60,
              decoration: const InputDecoration(
                labelText: 'Note (optional)',
                hintText: 'e.g. Blue jacket, back in 5 min',
                isDense: true,
                counterText: '',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton.icon(
          key: const Key('confirm-park'),
          onPressed: () => Navigator.pop(context, _note.text),
          icon: const Icon(Icons.pause_circle_outline_rounded, size: 18),
          label: const Text('Park sale'),
        ),
      ],
    );
  }
}
