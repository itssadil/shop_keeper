import 'package:flutter/material.dart';
import 'package:shopkeeper/products/product_categories.dart';
import 'package:shopkeeper/services/app_data.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/utils/lists.dart';

/// Add / Edit Product: the product's categories (optional; zero, one or
/// more). Tapping opens a checklist, where a new category can be made too.
class ProductCategoryPicker extends StatelessWidget {
  const ProductCategoryPicker({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final List<String> selected;
  final ValueChanged<List<String>> onChanged;

  Future<void> _choose(BuildContext context) async {
    final List<String>? picked = await showDialog<List<String>>(
      context: context,
      builder: (_) => _CategoryChecklist(initial: selected),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    return InkWell(
      key: const ValueKey('product-categories-field'),
      borderRadius: BorderRadius.circular(12),
      onTap: () => _choose(context),
      child: InputDecorator(
        decoration: const InputDecoration(
          labelText: 'Categories (Optional)',
          suffixIcon: Icon(Icons.arrow_drop_down),
        ),
        child: selected.isEmpty
            ? Text('None', style: TextStyle(color: p.textMuted))
            : Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final String c in selected)
                    Chip(
                      key: ValueKey('product-category-chip-$c'),
                      label: Text(c),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onDeleted: () => onChanged([
                        for (final String x in selected)
                          if (x != c) x,
                      ]),
                    ),
                ],
              ),
      ),
    );
  }
}

class _CategoryChecklist extends StatefulWidget {
  const _CategoryChecklist({required this.initial});

  final List<String> initial;

  @override
  State<_CategoryChecklist> createState() => _CategoryChecklistState();
}

class _CategoryChecklistState extends State<_CategoryChecklist> {
  late final List<String> _chosen = List.of(widget.initial);
  final TextEditingController _newName = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _newName.dispose();
    super.dispose();
  }

  Future<void> _addNew() async {
    final String name = _newName.text.trim();
    final String? problem = await ProductCategories.add(name);
    if (!mounted) return;
    setState(() {
      _error = problem;
      if (problem == null) {
        _chosen.add(name);
        _newName.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    // The store's list, plus any of this product's not (or no longer) in
    // it; A–Z.
    final List<String> options = ProductCategories.sorted([
      ...ProductCategories.all,
      for (final String c in widget.initial)
        if (!ProductCategories.all.contains(c)) c,
    ]);
    return AlertDialog(
      key: const ValueKey('category-picker-dialog'),
      title: const Text('Categories'),
      contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: options.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        'No categories yet. Add one below.',
                        style: TextStyle(color: p.textMuted),
                      ),
                    )
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final String c in options)
                          CheckboxListTile(
                            key: ValueKey('category-option-$c'),
                            dense: true,
                            value: _chosen.contains(c),
                            title: Text(c),
                            onChanged: (v) => setState(() {
                              if (v == true) {
                                _chosen.add(c);
                              } else {
                                _chosen.remove(c);
                              }
                            }),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('category-picker-new'),
                    controller: _newName,
                    maxLength: ProductCategories.maxLength,
                    textCapitalization: TextCapitalization.sentences,
                    onSubmitted: (_) => _addNew(),
                    decoration: InputDecoration(
                      labelText: 'New category',
                      counterText: '',
                      errorText: _error,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('category-picker-add'),
                  tooltip: 'Add category',
                  onPressed: _addNew,
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const ValueKey('category-picker-clear'),
          onPressed: () => Navigator.pop(context, <String>[]),
          child: const Text('None'),
        ),
        FilledButton(
          key: const ValueKey('category-picker-done'),
          onPressed: () => Navigator.pop(context, [
            // A–Z, like everywhere else.
            for (final String c in options)
              if (_chosen.contains(c)) c,
          ]),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

/// Products → Categories: make, rename and delete categories, and choose
/// which products are in each.
class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key});

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  final TextEditingController _newName = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _newName.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final String? problem = await ProductCategories.add(_newName.text);
    if (!mounted) return;
    setState(() {
      _error = problem;
      if (problem == null) _newName.clear();
    });
  }

  Future<void> _rename(String name) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _RenameCategoryDialog(name: name),
    );
    if (mounted) setState(() {});
  }

  Future<void> _delete(String name) async {
    final int count = ProductCategories.countOf(name);
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete "$name"?'),
        content: Text(
          count == 0
              ? 'No products are in this category.'
              : 'Its $count product${count == 1 ? '' : 's'} stay, just '
                    'without this category.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('category-delete-confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await ProductCategories.delete(name);
    if (mounted) setState(() {});
  }

  Future<void> _assign(String name) async {
    final List<Map> products =
        [
          for (final dynamic p in Products.products)
            if (p is Map) p,
        ]..sort(
          (a, b) => (a['name']?.toString() ?? '').toLowerCase().compareTo(
            (b['name']?.toString() ?? '').toLowerCase(),
          ),
        );
    final Set<Map> chosen = {
      for (final Map p in products)
        if (ProductCategories.matches(p, name)) p,
    };
    final bool? save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialog) => AlertDialog(
          key: const ValueKey('category-assign-dialog'),
          title: Text('Products in "$name"'),
          contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
          content: SizedBox(
            width: 380,
            child: products.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('No products yet.'),
                  )
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final Map p in products)
                        CheckboxListTile(
                          key: ValueKey('category-assign-${p['barcode']}'),
                          dense: true,
                          value: chosen.contains(p),
                          title: Text(p['name']?.toString() ?? ''),
                          subtitle: Text(p['barcode']?.toString() ?? ''),
                          onChanged: (v) => setDialog(() {
                            if (v == true) {
                              chosen.add(p);
                            } else {
                              chosen.remove(p);
                            }
                          }),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('category-assign-save'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (save != true) return;
    ProductCategories.assign(name, chosen);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    return Scaffold(
      appBar: AppBar(title: const Text('Categories')),
      // Also when another device changes the categories or products.
      body: ListenableBuilder(
        listenable: Listenable.merge([
          ProductCategories.changed,
          AppData.instance.remoteChanges,
        ]),
        builder: (context, _) {
          final List<String> cats = ProductCategories.all;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('category-new-field'),
                      controller: _newName,
                      maxLength: ProductCategories.maxLength,
                      textCapitalization: TextCapitalization.sentences,
                      onSubmitted: (_) => _add(),
                      decoration: InputDecoration(
                        labelText: 'New category',
                        hintText: 'e.g. Drinks',
                        counterText: '',
                        errorText: _error,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: FilledButton.icon(
                      key: const ValueKey('category-add'),
                      onPressed: _add,
                      icon: const Icon(Icons.add),
                      label: const Text('Add'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (cats.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    'No categories yet. Add one above, then choose its '
                    'products.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.textMuted),
                  ),
                ),
              for (final String c in cats)
                Card(
                  key: ValueKey('category-tile-$c'),
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: Icon(Icons.label_outline, color: p.primary),
                    title: Text(
                      c,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(_count(ProductCategories.countOf(c))),
                    onTap: () => _assign(c),
                    trailing: PopupMenuButton<String>(
                      key: ValueKey('category-menu-$c'),
                      onSelected: (action) {
                        switch (action) {
                          case 'assign':
                            _assign(c);
                          case 'rename':
                            _rename(c);
                          case 'delete':
                            _delete(c);
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'assign',
                          child: Text('Choose products'),
                        ),
                        PopupMenuItem(value: 'rename', child: Text('Rename')),
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  static String _count(int n) => '$n product${n == 1 ? '' : 's'}';
}

/// Products screen: "All" and the store's categories, to filter the list.
/// A column on the left on wide screens; a scrolling row of chips on narrow
/// ones.
class CategoryFilter extends StatelessWidget {
  const CategoryFilter({
    super.key,
    required this.selected,
    required this.onSelected,
    this.vertical = true,
  });

  /// The chosen category; null is "All".
  final String? selected;
  final ValueChanged<String?> onSelected;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final AppPalette p = context.pal;
    final List<String?> options = [null, ...ProductCategories.all];
    Widget option(String? c) {
      final bool on = c == selected;
      final String label = c ?? 'All';
      final int count = c == null
          ? Products.products.length
          : ProductCategories.countOf(c);
      if (!vertical) {
        return Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ChoiceChip(
            key: ValueKey('category-filter-$label'),
            label: Text('$label ($count)'),
            selected: on,
            onSelected: (_) => onSelected(c),
          ),
        );
      }
      return Material(
        color: on ? p.primarySoft : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          key: ValueKey('category-filter-$label'),
          borderRadius: BorderRadius.circular(10),
          onTap: () => onSelected(c),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                      color: on ? p.primary : p.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  '$count',
                  style: TextStyle(fontSize: 12, color: p.textMuted),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (!vertical) {
      return SingleChildScrollView(
        key: const ValueKey('category-filter'),
        scrollDirection: Axis.horizontal,
        child: Row(children: [for (final String? c in options) option(c)]),
      );
    }
    return Container(
      key: const ValueKey('category-filter'),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
            child: Text(
              'Categories',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: p.textMuted,
              ),
            ),
          ),
          for (final String? c in options) option(c),
        ],
      ),
    );
  }
}

/// Renames a category (and every product in it).
class _RenameCategoryDialog extends StatefulWidget {
  const _RenameCategoryDialog({required this.name});

  final String name;

  @override
  State<_RenameCategoryDialog> createState() => _RenameCategoryDialogState();
}

class _RenameCategoryDialogState extends State<_RenameCategoryDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.name,
  );
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final String? problem = await ProductCategories.rename(
      widget.name,
      _name.text,
    );
    if (!mounted) return;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey('category-rename-dialog'),
      title: const Text('Rename category'),
      content: TextField(
        key: const ValueKey('category-rename-field'),
        controller: _name,
        autofocus: true,
        maxLength: ProductCategories.maxLength,
        onSubmitted: (_) => _save(),
        decoration: InputDecoration(
          labelText: 'Name',
          counterText: '',
          errorText: _error,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('category-rename-save'),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
