part of '../cart_summary_card.dart';

/// The additional discount and cash tendered panels of the order summary.
extension _CartSummaryPanels on _CartSummaryCardState {
  /// A flat or % discount typed in at the till.
  Widget _additionalDiscountPanel(String currency) {
    final p = context.pal;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  'Additional Discount',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.textMuted,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Row(
                children: [
                  ChoiceChip(
                    label: Text(
                      currency,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: !_extraIsPercent ? p.onPrimary : p.textPrimary,
                      ),
                    ),
                    selected: !_extraIsPercent,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    selectedColor: p.primary,
                    onSelected: (_) {
                      _update(() => _extraIsPercent = false);
                      _applyAdditionalDiscount();
                    },
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: Text(
                      '%',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: _extraIsPercent ? p.onPrimary : p.textPrimary,
                      ),
                    ),
                    selected: _extraIsPercent,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    selectedColor: p.primary,
                    onSelected: (_) {
                      _update(() => _extraIsPercent = true);
                      _applyAdditionalDiscount();
                    },
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _extraDiscountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => _applyAdditionalDiscount(),
            decoration: InputDecoration(
              hintText: _extraIsPercent
                  ? 'Enter % (e.g. 10)'
                  : 'Enter amount (e.g. 5.00)',
              prefixText: _extraIsPercent ? '' : '$currency ',
              suffixText: _extraIsPercent ? '%' : '',
              suffixIcon: _extraDiscountController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: _clearAdditionalDiscount,
                    )
                  : null,
              filled: true,
              fillColor: p.surface,
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 8,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Cash tendered, quick cash amounts and the change due.
  Widget _cashTenderedPanel(
    String currency, {
    required bool isShortCash,
    required double changeDue,
  }) {
    final p = context.pal;
    final double nextFive = ((widget.grandTotal / 5).ceil() * 5).toDouble();
    final double nextTen = ((widget.grandTotal / 10).ceil() * 10).toDouble();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _tenderedController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => _update(() => _userEditedTendered = true),
            decoration: InputDecoration(
              labelText: 'Cash Tendered',
              prefixText: '$currency ',
              prefixStyle: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
                color: p.textPrimary,
              ),
              suffixIcon: _tenderedController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        _tenderedController.clear();
                        _update(() => _userEditedTendered = true);
                      },
                    )
                  : null,
              filled: true,
              fillColor: p.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ActionChip(
                visualDensity: VisualDensity.compact,
                label: Text(
                  'Exact ($currency${widget.grandTotal.toStringAsFixed(2)})',
                  style: const TextStyle(fontSize: 11),
                ),
                onPressed: () => _setQuickCash(widget.grandTotal),
              ),
              if (nextFive > widget.grandTotal)
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  label: Text(
                    '$currency${nextFive.toStringAsFixed(0)}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  onPressed: () => _setQuickCash(nextFive),
                ),
              if (nextTen > widget.grandTotal && nextTen != nextFive)
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  label: Text(
                    '$currency${nextTen.toStringAsFixed(0)}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  onPressed: () => _setQuickCash(nextTen),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: p.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Flexible(
                  child: Text(
                    'Change Due',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                // Scales down on a 320 px phone rather than overflowing.
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      '$currency${changeDue.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: p.primary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (isShortCash) ...[
            const SizedBox(height: 6),
            Text(
              'Cash tendered is less than total ($currency${widget.grandTotal.toStringAsFixed(2)}).',
              style: TextStyle(
                fontSize: 11,
                color: p.danger,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
