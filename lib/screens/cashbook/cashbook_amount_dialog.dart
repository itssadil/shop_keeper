part of '../cashbook_screen.dart';

extension _CashbookAmountDialog on _CashbookScreenState {
  /// Asks for an amount (and note / category). Returns null when cancelled.
  Future<({double amount, String note, String category})?> _askAmount({
    required String title,
    required String confirmLabel,
    String? help,
    double? initial,
    bool withCategory = false,
    bool allowZero = false,
    Widget Function(double amount)? extraBelow,
  }) {
    final TextEditingController amountCtrl = TextEditingController(
      text: initial == null ? '' : initial.toStringAsFixed(2),
    );
    final TextEditingController noteCtrl = TextEditingController();
    String category = CashBook.expenseCategories.first;
    String? error;

    return showDialog<({double amount, String note, String category})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final double typed = double.tryParse(amountCtrl.text.trim()) ?? 0;
          return AlertDialog(
            title: Text(title),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (help != null) ...[
                    Text(help, style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    controller: amountCtrl,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    ],
                    decoration: InputDecoration(
                      labelText: 'Amount',
                      prefixText: Currencies.selectedSymbol,
                      errorText: error,
                    ),
                    onChanged: (_) => setLocal(() => error = null),
                  ),
                  if (withCategory) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: category,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Category'),
                      items: [
                        for (final c in CashBook.expenseCategories)
                          DropdownMenuItem(value: c, child: Text(c)),
                      ],
                      onChanged: (v) => category = v ?? category,
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    maxLength: 120,
                    decoration: const InputDecoration(
                      labelText: 'Note (optional)',
                    ),
                  ),
                  ?extraBelow?.call(typed),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () {
                  final double? value = double.tryParse(amountCtrl.text.trim());
                  if (value == null ||
                      value < 0 ||
                      (!allowZero && value == 0)) {
                    setLocal(() => error = 'Enter an amount');
                    return;
                  }
                  Navigator.pop(ctx, (
                    amount: double.parse(value.toStringAsFixed(2)),
                    note: noteCtrl.text,
                    category: withCategory ? category : '',
                  ));
                },
                child: Text(confirmLabel),
              ),
            ],
          );
        },
      ),
    );
  }
}
