import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shopkeeper/cart/unknown_items.dart';
import 'package:shopkeeper/printing/receipt_data.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/utils/time_format.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/utils/product_pricing_helper.dart';

/// Opens the Unknown item form: a new item for [cart], or [existing] to
/// change. Returns the cart line, or null when cancelled. [now] is for
/// tests.
Future<Map<String, dynamic>?> showUnknownItemDialog(
  BuildContext context, {
  Map? existing,
  List? cart,
  DateTime Function()? now,
}) => showDialog<Map<String, dynamic>>(
  context: context,
  builder: (_) => UnknownItemDialog(
    existing: existing,
    cart: cart ?? Cart.cart,
    now: now ?? DateTime.now,
  ),
);

class UnknownItemDialog extends StatefulWidget {
  const UnknownItemDialog({
    super.key,
    this.existing,
    required this.cart,
    required this.now,
  });

  final Map? existing;
  final List cart;
  final DateTime Function() now;

  @override
  State<UnknownItemDialog> createState() => _UnknownItemDialogState();
}

class _UnknownItemDialogState extends State<UnknownItemDialog> {
  final GlobalKey<FormState> _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _qty;
  late final TextEditingController _price;
  late final TextEditingController _discount;
  late DateTime _soldAt;

  @override
  void initState() {
    super.initState();
    final Map? e = widget.existing;
    String money(double? v) => v == null ? '' : v.toStringAsFixed(2);
    _name = TextEditingController(
      text: e?['name']?.toString() ?? UnknownItems.nextName(widget.cart),
    );
    _qty = TextEditingController(
      text: '${e == null ? 1 : ProductPricingHelper.safeQuantity(e)}',
    );
    _price = TextEditingController(
      text: e == null ? '' : money(ProductPricingHelper.toDouble(e['price'])),
    );
    _discount = TextEditingController(
      text: e == null ? '' : money(UnknownItems.discountPriceOf(e)),
    );
    _soldAt = (e == null ? null : UnknownItems.soldAtOf(e)) ?? widget.now();
    for (final TextEditingController c in [_qty, _price, _discount]) {
      c.addListener(_refresh);
    }
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    _name.dispose();
    _qty.dispose();
    _price.dispose();
    _discount.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final DateTime now = widget.now();
    final DateTime? day = await showDatePicker(
      context: context,
      initialDate: _soldAt.isAfter(now) ? now : _soldAt,
      firstDate: now.subtract(UnknownItems.maxBackdate),
      lastDate: now,
      helpText: 'Date of the sale',
    );
    if (day == null || !mounted) return;
    final TimeOfDay? time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_soldAt),
      helpText: 'Time of the sale',
      // The clock face follows the store's 12hr / 24hr setting.
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          alwaysUse24HourFormat:
              StoreProfileState.current.timeFormat == TimeFormat.h24,
        ),
        child: child!,
      ),
    );
    if (!mounted) return;
    final TimeOfDay t = time ?? TimeOfDay.fromDateTime(_soldAt);
    DateTime picked = DateTime(day.year, day.month, day.day, t.hour, t.minute);
    // Never in the future.
    if (picked.isAfter(now)) picked = now;
    setState(() => _soldAt = picked);
  }

  void _add() {
    if (!(_form.currentState?.validate() ?? false)) return;
    final double price = UnknownItems.parseMoney(_price.text)!;
    Navigator.of(context).pop(
      UnknownItems.build(
        name: _name.text,
        quantity: int.parse(_qty.text.trim()),
        price: price,
        discountPrice: UnknownItems.parseMoney(_discount.text),
        soldAt: _soldAt,
        barcode: widget.existing?['barcode']?.toString(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final String cur = Currencies.selectedSymbol;
    final double? price = UnknownItems.parseMoney(_price.text);
    final double? discount = UnknownItems.parseMoney(_discount.text);
    final int? qty = int.tryParse(_qty.text.trim());
    final bool showTotal = price != null && price > 0 && qty != null && qty > 0;
    final bool earlier = _soldAt.isBefore(
      widget.now().subtract(UnknownItems.nowTolerance),
    );
    final List<TextInputFormatter> moneyOnly = [
      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
    ];

    return AlertDialog(
      key: const Key('unknown-item-dialog'),
      scrollable: true,
      title: Text(widget.existing == null ? 'Unknown item' : 'Edit item'),
      content: SizedBox(
        width: 380,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: const Key('unknown-name'),
                controller: _name,
                maxLength: UnknownItems.maxNameLength,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Item name',
                  counterText: '',
                ),
                validator: UnknownItems.validateName,
              ),
              const SizedBox(height: 8),
              TextFormField(
                key: const Key('unknown-qty'),
                controller: _qty,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(labelText: 'Quantity'),
                validator: UnknownItems.validateQuantity,
              ),
              const SizedBox(height: 8),
              TextFormField(
                key: const Key('unknown-price'),
                controller: _price,
                autofocus: widget.existing == null,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: moneyOnly,
                decoration: InputDecoration(
                  labelText: 'Price each *',
                  prefixText: cur,
                ),
                validator: UnknownItems.validatePrice,
              ),
              const SizedBox(height: 8),
              TextFormField(
                key: const Key('unknown-discount-price'),
                controller: _discount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: moneyOnly,
                decoration: InputDecoration(
                  labelText: 'Discount price each (optional)',
                  helperText: 'The lower price per unit it sold at.',
                  helperMaxLines: 2,
                  prefixText: cur,
                ),
                validator: (v) =>
                    UnknownItems.validateDiscountPrice(v, _price.text),
              ),
              if (showTotal) ...[
                const SizedBox(height: 10),
                Text(
                  'Line total: $cur${UnknownItems.lineTotal(price: price, quantity: qty, discountPrice: discount).toStringAsFixed(2)}',
                  key: const Key('unknown-line-total'),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Text(
                'Sale date',
                style: TextStyle(fontSize: 12, color: p.textMuted),
              ),
              const SizedBox(height: 4),
              OutlinedButton.icon(
                key: const Key('unknown-date'),
                onPressed: _pickDate,
                icon: const Icon(Icons.event_rounded, size: 18),
                label: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    ReceiptData.formatDate(_soldAt),
                    key: const Key('unknown-date-text'),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                earlier
                    ? 'The whole sale will be dated '
                          '${ReceiptData.formatDate(_soldAt)}.'
                    : 'Change it to record an earlier sale: one made while '
                          'the app was off or not working, or sold from home.',
                key: const Key('unknown-date-note'),
                style: TextStyle(
                  fontSize: 11,
                  color: earlier ? p.warning : p.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('unknown-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('unknown-add'),
          onPressed: _add,
          child: Text(widget.existing == null ? 'Add to cart' : 'Save'),
        ),
      ],
    );
  }
}

/// The "Unknown items" box in the active cart. Ticked while the cart holds
/// unknown items; tapping it opens the form for another. [onAdd] receives
/// the new line.
class UnknownItemsCheckbox extends StatelessWidget {
  const UnknownItemsCheckbox({super.key, required this.onAdd});

  final ValueChanged<Map<String, dynamic>> onAdd;

  Future<void> _open(BuildContext context) async {
    final Map<String, dynamic>? item = await showUnknownItemDialog(context);
    if (item != null) onAdd(item);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final int count = Cart.cart
        .where(
          (i) => UnknownItems.isUnknown(i) && (i as Map)['isSelected'] != false,
        )
        .length;
    final DateTime? dated = UnknownItems.saleDateFor(Cart.cart, DateTime.now());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: const Key('unknown-items'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => _open(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                SizedBox(
                  width: 32,
                  height: 32,
                  child: Checkbox(
                    key: const Key('unknown-items-checkbox'),
                    value: count > 0,
                    onChanged: (_) => _open(context),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    count > 0 ? 'Unknown items ($count)' : 'Unknown items',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                ),
                Icon(Icons.add_circle_outline, size: 18, color: p.primary),
              ],
            ),
          ),
        ),
        if (dated != null)
          Padding(
            padding: const EdgeInsets.only(left: 6, top: 2, bottom: 4),
            child: Row(
              children: [
                Icon(Icons.history_rounded, size: 14, color: p.warning),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Sale dated ${ReceiptData.formatDate(dated)}',
                    key: const Key('unknown-sale-date'),
                    style: TextStyle(fontSize: 12, color: p.warning),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
