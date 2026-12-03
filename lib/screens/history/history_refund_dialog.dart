part of '../history_screen.dart';

/// The reprint dialog and the refund / replace dialog.
extension _HistoryRefundDialog on _HistoryScreenState {
  void _openReprintReceiptDialog(Map sale) {
    final Map<String, dynamic> saleMap = Map<String, dynamic>.from(sale);
    final List items = _saleItems(saleMap);
    final Map<String, double> summary = _computeCartSummary(items, saleMap);

    saleMap['items'] = items;
    saleMap['subtotal'] ??= summary['subtotal'] ?? 0.0;
    saleMap['discounts'] ??= summary['discount'] ?? 0.0;
    saleMap['tax'] ??= summary['tax'] ?? 0.0;
    saleMap['grandTotal'] = _saleTotal(saleMap) > 0
        ? _saleTotal(saleMap)
        : (summary['grandTotal'] ?? 0.0);
    saleMap['receiptChain'] = _ensureReceiptChain(saleMap);
    saleMap['refundHistory'] = List<dynamic>.from(
      (saleMap['refundHistory'] as List?) ?? const [],
    );

    showDialog(
      context: context,
      builder: (receiptCtx) => AlertDialog(
        title: CustomTexts.titleText(
          title: 'Receipt Preview',
          fontSize: 18,
          isLightColor: false,
        ),
        content: SizedBox(
          width: kIsWeb ? 380 : double.maxFinite,
          child: SingleChildScrollView(
            child: PrintReceiptWidget(sale: saleMap),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(receiptCtx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _openRefundOrReplaceDialog(Map sale) {
    final p = context.pal;
    final List indexedSaleItems = [];
    final List allRawItems = _paidItems(sale);
    final double dialogTaxRate = _taxRate(sale);
    for (int i = 0; i < allRawItems.length; i++) {
      final raw = allRawItems[i];
      if (raw is Map && !ProductPricingHelper.isDiscountRow(raw)) {
        indexedSaleItems.add({'saleIndex': i, 'item': raw});
      }
    }

    final List<String> availableProductNames = Products.products
        .whereType()
        .map((p) => p['name']?.toString() ?? '')
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList();

    String mode = 'refund'; // 'refund' | 'replace'
    bool toCredit = false;
    String owedBy = 'customer'; // 'customer' | 'me'
    bool userSelectedOwer = false;

    final Map<int, bool> selectedForReturn = {
      for (int i = 0; i < indexedSaleItems.length; i++) i: true,
    };
    final Map<int, int> returnQtyPerItem = {
      for (int i = 0; i < indexedSaleItems.length; i++)
        i: ProductPricingHelper.safeQuantity(indexedSaleItems[i]['item'] as Map)
            .clamp(1, 999999),
    };

    final Map<int, bool> selectedForReplace = {
      for (int i = 0; i < indexedSaleItems.length; i++) i: i == 0,
    };
    final Map<int, int> prevQtyPerItem = {
      for (int i = 0; i < indexedSaleItems.length; i++)
        i: 1.clamp(
          1,
          ProductPricingHelper.safeQuantity(indexedSaleItems[i]['item'] as Map),
        ),
    };
    final Map<int, int> newQtyPerItem = {
      for (int i = 0; i < indexedSaleItems.length; i++) i: 1,
    };
    final Map<int, String> chosenReplacementProduct = {
      for (int i = 0; i < indexedSaleItems.length; i++)
        i: (() {
          final String origName =
              (indexedSaleItems[i]['item'] as Map)['name']?.toString() ?? '';
          if (availableProductNames.contains(origName)) return origName;
          return availableProductNames.isNotEmpty
              ? availableProductNames.first
              : origName;
        })(),
    };
    String? validationError;
    String? adjReason;
    String adjNote = '';

    void syncAutoOwer(void Function(void Function()) setDialogState) {
      if (userSelectedOwer) return;
      double oldSum = 0.0;
      double newSum = 0.0;
      for (int i = 0; i < indexedSaleItems.length; i++) {
        if (selectedForReplace[i] != true) continue;
        final Map item = indexedSaleItems[i]['item'] as Map;
        final int maxPrev = ProductPricingHelper.safeQuantity(item)
            .clamp(1, 999999);
        final int pQty = (prevQtyPerItem[i] ?? 1).clamp(1, maxPrev);
        final int nQty = (newQtyPerItem[i] ?? 1).clamp(1, 999999);
        final double oldUnit = _paidUnit(item);
        final String repName = chosenReplacementProduct[i] ?? '';
        final Map<String, dynamic>? matched = _findProductByName(repName);
        final double newUnit = matched != null
            ? _replacementUnit(
                item,
                matched,
                dialogTaxRate,
                taxIncluded: _taxIncluded(sale),
              )
            : oldUnit;
        oldSum += oldUnit * pQty;
        newSum += newUnit * nQty;
      }
      setDialogState(() {
        owedBy = newSum >= oldSum ? 'customer' : 'me';
      });
    }

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            if (!userSelectedOwer && mode == 'replace') {
              double oldSum = 0.0;
              double newSum = 0.0;
              for (int i = 0; i < indexedSaleItems.length; i++) {
                if (selectedForReplace[i] != true) continue;
                final Map item = indexedSaleItems[i]['item'] as Map;
                final int maxPrev = ProductPricingHelper.safeQuantity(item)
                    .clamp(1, 999999);
                final int pQty = (prevQtyPerItem[i] ?? 1).clamp(1, maxPrev);
                final int nQty = (newQtyPerItem[i] ?? 1).clamp(1, 999999);
                final double oldUnit = _paidUnit(item);
                final String repName = chosenReplacementProduct[i] ?? '';
                final Map<String, dynamic>? matched = _findProductByName(
                  repName,
                );
                final double newUnit = matched != null
                    ? _replacementUnit(
                        item,
                        matched,
                        dialogTaxRate,
                        taxIncluded: _taxIncluded(sale),
                      )
                    : oldUnit;
                oldSum += oldUnit * pQty;
                newSum += newUnit * nQty;
              }
              owedBy = newSum >= oldSum ? 'customer' : 'me';
            }

            List collectSelectedReturns() {
              final List pickedReturns = [];
              for (int i = 0; i < indexedSaleItems.length; i++) {
                if (selectedForReturn[i] == true) {
                  final Map item = indexedSaleItems[i]['item'] as Map;
                  final int maxQty = ProductPricingHelper.safeQuantity(item)
                      .clamp(1, 999999);
                  final int chosenQty = (returnQtyPerItem[i] ?? maxQty).clamp(
                    1,
                    maxQty,
                  );
                  pickedReturns.add({
                    'itemIndex': indexedSaleItems[i]['saleIndex'],
                    'item': item,
                    'returnQty': chosenQty,
                  });
                }
              }
              return pickedReturns;
            }

            List collectSelectedReplacements() {
              final List pickedEntries = [];
              for (int i = 0; i < indexedSaleItems.length; i++) {
                if (selectedForReplace[i] == true) {
                  final Map item = indexedSaleItems[i]['item'] as Map;
                  final int maxPrevQty = ProductPricingHelper.safeQuantity(item)
                      .clamp(1, 999999);
                  final int chosenPrevQty = (prevQtyPerItem[i] ?? 1).clamp(
                    1,
                    maxPrevQty,
                  );
                  final int chosenNewQty = (newQtyPerItem[i] ?? chosenPrevQty)
                      .clamp(1, 999999);
                  pickedEntries.add({
                    'itemIndex': indexedSaleItems[i]['saleIndex'],
                    'originalItem': item,
                    'replacementProduct':
                        chosenReplacementProduct[i] ??
                        (item['name']?.toString() ?? 'Item'),
                    'prevQty': chosenPrevQty,
                    'newQty': chosenNewQty,
                    'qty': chosenPrevQty,
                  });
                }
              }
              return pickedEntries;
            }

            double estimatedReturnSubtotal = 0.0;
            int totalPickedReturnQty = 0;
            int totalBoughtQtyAllItems = 0;
            for (int i = 0; i < indexedSaleItems.length; i++) {
              final Map item = indexedSaleItems[i]['item'] as Map;
              final int maxQty = ProductPricingHelper.safeQuantity(item)
                  .clamp(1, 999999);
              totalBoughtQtyAllItems += maxQty;
              if (selectedForReturn[i] == true) {
                final int rQty = (returnQtyPerItem[i] ?? maxQty).clamp(
                  1,
                  maxQty,
                );
                totalPickedReturnQty += rQty;
                estimatedReturnSubtotal += _paidUnit(item) * rQty;
              }
            }
            final double estimatedRefundTotal = estimatedReturnSubtotal;

            // Small phones (e.g. 720×1280) with the keyboard up: tighter
            // margins, no title, short button labels, and the whole dialog
            // scrolls so the reason chips and the note stay reachable.
            final Size screen = MediaQuery.sizeOf(dialogCtx);
            final bool compact = screen.width < 420;
            final bool keyboardUp =
                MediaQuery.viewInsetsOf(dialogCtx).bottom > 0;
            return AlertDialog(
              key: const Key('refund-dialog'),
              scrollable: true,
              insetPadding: compact
                  ? const EdgeInsets.symmetric(horizontal: 12, vertical: 12)
                  : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
              titlePadding: compact
                  ? const EdgeInsets.fromLTRB(16, 14, 16, 0)
                  : null,
              contentPadding: compact
                  ? const EdgeInsets.fromLTRB(16, 10, 16, 4)
                  : const EdgeInsets.fromLTRB(24, 20, 24, 24),
              actionsPadding: compact
                  ? const EdgeInsets.fromLTRB(8, 0, 8, 6)
                  : null,
              title: compact && keyboardUp
                  ? null
                  : CustomTexts.titleText(
                      title: 'Refund / Replace',
                      fontSize: 18,
                      isLightColor: false,
                    ),
              content: SizedBox(
                width: kIsWeb ? 420 : double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(child: Text('Refund')),
                              selected: mode == 'refund',
                              onSelected: (_) => setDialogState(() {
                                mode = 'refund';
                                validationError = null;
                              }),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(child: Text('Replace')),
                              selected: mode == 'replace',
                              onSelected: (_) => setDialogState(() {
                                mode = 'replace';
                                validationError = null;
                              }),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (mode == 'refund') ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Flexible(
                              child: Text(
                                'Select item(s) and quantity to return:',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (indexedSaleItems.isNotEmpty)
                              TextButton(
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(0, 28),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () {
                                  final bool allCurrentlySelected =
                                      totalPickedReturnQty >=
                                          totalBoughtQtyAllItems &&
                                      totalBoughtQtyAllItems > 0;
                                  setDialogState(() {
                                    for (
                                      int i = 0;
                                      i < indexedSaleItems.length;
                                      i++
                                    ) {
                                      final Map item =
                                          indexedSaleItems[i]['item'] as Map;
                                      final int maxQty =
                                          ProductPricingHelper.safeQuantity(
                                            item,
                                          ).clamp(1, 999999);
                                      selectedForReturn[i] =
                                          !allCurrentlySelected;
                                      returnQtyPerItem[i] = maxQty;
                                    }
                                    validationError = null;
                                  });
                                },
                                child: Text(
                                  totalPickedReturnQty >=
                                              totalBoughtQtyAllItems &&
                                          totalBoughtQtyAllItems > 0
                                      ? 'Unselect All'
                                      : 'Select All',
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (indexedSaleItems.isEmpty)
                          const Text(
                            'No items found in this sale. Confirm full refund?',
                          )
                        else ...[
                          ...List.generate(indexedSaleItems.length, (idx) {
                            final Map item =
                                indexedSaleItems[idx]['item'] as Map;
                            final String itemName =
                                item['name']?.toString() ?? 'Item';
                            final int maxQty =
                                ProductPricingHelper.safeQuantity(item)
                                    .clamp(1, 999999);
                            final int currentRetQty =
                                (returnQtyPerItem[idx] ?? maxQty).clamp(
                                  1,
                                  maxQty,
                                );
                            final bool checked = selectedForReturn[idx] == true;
                            final double unitPrice = _paidUnit(item);

                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    CheckboxListTile(
                                      contentPadding: EdgeInsets.zero,
                                      value: checked,
                                      title: Text(
                                        '$itemName (bought x$maxQty)',
                                        style: const TextStyle(fontSize: 13),
                                      ),
                                      subtitle: Text(
                                        '${_formatMoney(unitPrice)} each',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: p.textMuted,
                                        ),
                                      ),
                                      onChanged: (val) {
                                        setDialogState(() {
                                          selectedForReturn[idx] = val == true;
                                          if (val == true &&
                                              (returnQtyPerItem[idx] ?? 0) <=
                                                  0) {
                                            returnQtyPerItem[idx] = maxQty;
                                          }
                                          validationError = null;
                                        });
                                      },
                                    ),
                                    if (checked)
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          const Text(
                                            'Return Qty:',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          Row(
                                            children: [
                                              IconButton(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.remove_circle_outline,
                                                ),
                                                onPressed: currentRetQty > 1
                                                    ? () => setDialogState(() {
                                                        returnQtyPerItem[idx] =
                                                            currentRetQty - 1;
                                                      })
                                                    : null,
                                              ),
                                              Text(
                                                '$currentRetQty / $maxQty',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                              IconButton(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.add_circle_outline,
                                                ),
                                                onPressed:
                                                    currentRetQty < maxQty
                                                    ? () => setDialogState(() {
                                                        returnQtyPerItem[idx] =
                                                            currentRetQty + 1;
                                                      })
                                                    : null,
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                            );
                          }),
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: p.surfaceAlt,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: Text(
                                    'Returning $totalPickedReturnQty / $totalBoughtQtyAllItems units:',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  _formatMoney(estimatedRefundTotal),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ] else ...[
                        const Text(
                          'Select item(s), previous & new quantities, and replacement product:',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (indexedSaleItems.isEmpty)
                          const Text('No items found in this sale.')
                        else
                          ...List.generate(indexedSaleItems.length, (idx) {
                            final Map item =
                                indexedSaleItems[idx]['item'] as Map;
                            final String itemName =
                                item['name']?.toString() ?? 'Item';
                            final int maxPrevQty =
                                ProductPricingHelper.safeQuantity(item)
                                    .clamp(1, 999999);
                            final int currentPrevQty =
                                (prevQtyPerItem[idx] ?? 1).clamp(1, maxPrevQty);
                            final int currentNewQty = (newQtyPerItem[idx] ?? 1)
                                .clamp(1, 999999);
                            final bool checked =
                                selectedForReplace[idx] == true;
                            final List<String> dropdownItems =
                                availableProductNames.isNotEmpty
                                ? availableProductNames
                                : [itemName];
                            final String currentDropdownVal =
                                dropdownItems.contains(
                                  chosenReplacementProduct[idx],
                                )
                                ? chosenReplacementProduct[idx]!
                                : dropdownItems.first;

                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    CheckboxListTile(
                                      contentPadding: EdgeInsets.zero,
                                      value: checked,
                                      title: Text(
                                        '$itemName (bought x$maxPrevQty)',
                                      ),
                                      onChanged: (val) {
                                        setDialogState(() {
                                          selectedForReplace[idx] = val == true;
                                          validationError = null;
                                        });
                                        syncAutoOwer(setDialogState);
                                      },
                                    ),
                                    if (checked) ...[
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          const Text(
                                            'Previous Item Qty:',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          Row(
                                            children: [
                                              IconButton(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.remove_circle_outline,
                                                ),
                                                onPressed: currentPrevQty > 1
                                                    ? () {
                                                        setDialogState(() {
                                                          prevQtyPerItem[idx] =
                                                              currentPrevQty -
                                                              1;
                                                        });
                                                        syncAutoOwer(
                                                          setDialogState,
                                                        );
                                                      }
                                                    : null,
                                              ),
                                              Text(
                                                '$currentPrevQty / $maxPrevQty',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                              IconButton(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.add_circle_outline,
                                                ),
                                                onPressed:
                                                    currentPrevQty < maxPrevQty
                                                    ? () {
                                                        setDialogState(() {
                                                          prevQtyPerItem[idx] =
                                                              currentPrevQty +
                                                              1;
                                                        });
                                                        syncAutoOwer(
                                                          setDialogState,
                                                        );
                                                      }
                                                    : null,
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          const Text(
                                            'New Item Qty:',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          Row(
                                            children: [
                                              IconButton(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.remove_circle_outline,
                                                ),
                                                onPressed: currentNewQty > 1
                                                    ? () {
                                                        setDialogState(() {
                                                          newQtyPerItem[idx] =
                                                              currentNewQty - 1;
                                                        });
                                                        syncAutoOwer(
                                                          setDialogState,
                                                        );
                                                      }
                                                    : null,
                                              ),
                                              Text(
                                                'x$currentNewQty',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                              IconButton(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                icon: const Icon(
                                                  Icons.add_circle_outline,
                                                ),
                                                onPressed: () {
                                                  setDialogState(() {
                                                    newQtyPerItem[idx] =
                                                        currentNewQty + 1;
                                                  });
                                                  syncAutoOwer(setDialogState);
                                                },
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      DropdownButtonFormField<String>(
                                        isExpanded: true,
                                        initialValue: currentDropdownVal,
                                        decoration: const InputDecoration(
                                          labelText: 'Replace With Product',
                                          isDense: true,
                                        ),
                                        items: dropdownItems
                                            .map(
                                              (pName) =>
                                                  DropdownMenuItem<String>(
                                                    value: pName,
                                                    child: Text(
                                                      pName,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                            )
                                            .toList(),
                                        onChanged: (val) {
                                          if (val != null) {
                                            setDialogState(() {
                                              chosenReplacementProduct[idx] =
                                                  val;
                                            });
                                            syncAutoOwer(setDialogState);
                                          }
                                        },
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          }),
                        const SizedBox(height: 6),
                        const Text(
                          'Change Due / Who owes money:',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: ChoiceChip(
                                label: const Center(
                                  child: Text(
                                    'Balance Due',
                                    style: TextStyle(fontSize: 11),
                                  ),
                                ),
                                selected: owedBy == 'customer',
                                onSelected: (_) => setDialogState(() {
                                  owedBy = 'customer';
                                  userSelectedOwer = true;
                                }),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ChoiceChip(
                                label: const Center(
                                  child: Text(
                                    'Refund Due',
                                    style: TextStyle(fontSize: 11),
                                  ),
                                ),
                                selected: owedBy == 'me',
                                onSelected: (_) => setDialogState(() {
                                  owedBy = 'me';
                                  userSelectedOwer = true;
                                }),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 12),
                      AdjustReasonPicker(
                        onChanged: (r, n) {
                          adjReason = r;
                          adjNote = n;
                        },
                      ),
                      if (mode == 'refund')
                        SwitchListTile(
                          key: const Key('refund-store-credit'),
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: const Text('Refund as store credit'),
                          subtitle: const Text(
                            'No cash back: a store credit code to spend later',
                          ),
                          value: toCredit,
                          onChanged: (v) => setDialogState(() => toCredit = v),
                        ),
                      if (validationError != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          validationError!,
                          style: TextStyle(
                            color: p.danger,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Cancel'),
                ),
                TextButton.icon(
                  onPressed: () {
                    if (mode == 'refund') {
                      if (indexedSaleItems.isNotEmpty) {
                        final List pickedReturns = collectSelectedReturns();
                        if (pickedReturns.isEmpty) {
                          setDialogState(() {
                            validationError =
                                'Please select at least one item to return.';
                          });
                          return;
                        }
                        final Map<String, dynamic> previewSale =
                            _buildRefundedSale(
                              sale,
                              selectedReturnEntries: pickedReturns,
                              reason: adjReason,
                              reasonNote: adjNote,
                            );
                        Navigator.of(dialogCtx).pop();
                        _openReprintReceiptDialog(previewSale);
                        return;
                      }
                      final Map<String, dynamic> previewSale =
                          _buildRefundedSale(
                            sale,
                            reason: adjReason,
                            reasonNote: adjNote,
                          );
                      Navigator.of(dialogCtx).pop();
                      _openReprintReceiptDialog(previewSale);
                      return;
                    }

                    final List pickedEntries = collectSelectedReplacements();
                    if (pickedEntries.isEmpty) {
                      setDialogState(() {
                        validationError =
                            'Please select at least one item to replace.';
                      });
                      return;
                    }

                    final Map<String, dynamic> previewSale =
                        _buildReplacementSale(
                          sale: sale,
                          replacementEntries: pickedEntries,
                          owedByOverride: userSelectedOwer ? owedBy : null,
                          reason: adjReason,
                          reasonNote: adjNote,
                        );
                    Navigator.of(dialogCtx).pop();
                    _openReprintReceiptDialog(previewSale);
                  },
                  icon: const Icon(Icons.print, size: 18),
                  label: Text(compact ? 'Print' : 'Print Receipt'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: p.danger),
                  onPressed: () {
                    if (mode == 'refund') {
                      if (indexedSaleItems.isNotEmpty) {
                        final List pickedReturns = collectSelectedReturns();
                        if (pickedReturns.isEmpty) {
                          setDialogState(() {
                            validationError =
                                'Please select at least one item to return.';
                          });
                          return;
                        }
                        Navigator.of(dialogCtx).pop();
                        _applyRefund(
                          sale,
                          selectedReturnEntries: pickedReturns,
                          reason: adjReason,
                          reasonNote: adjNote,
                          toStoreCredit: toCredit,
                        );
                        return;
                      }
                      Navigator.of(dialogCtx).pop();
                      _applyRefund(
                        sale,
                        reason: adjReason,
                        reasonNote: adjNote,
                        toStoreCredit: toCredit,
                      );
                      return;
                    }

                    final List pickedEntries = collectSelectedReplacements();

                    if (pickedEntries.isEmpty) {
                      setDialogState(() {
                        validationError =
                            'Please select at least one item to replace.';
                      });
                      return;
                    }

                    final String? problem = _validateReplacement(
                      sale,
                      pickedEntries,
                    );
                    if (problem != null) {
                      setDialogState(() => validationError = problem);
                      return;
                    }

                    Navigator.of(dialogCtx).pop();
                    _applyReplacement(
                      sale: sale,
                      replacementEntries: pickedEntries,
                      owedByOverride: userSelectedOwer ? owedBy : null,
                      reason: adjReason,
                      reasonNote: adjNote,
                    );
                  },
                  child: Text(
                    compact
                        ? (mode == 'refund' ? 'Refund' : 'Replace')
                        : (mode == 'refund'
                              ? 'Confirm Refund'
                              : 'Confirm Replace'),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
