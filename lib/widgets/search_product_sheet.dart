import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/widgets/show_products.dart';

class SearchProductSheet extends StatefulWidget {
  final List products;
  final VoidCallback onProductUpdated;

  const SearchProductSheet({
    super.key,
    required this.products,
    required this.onProductUpdated,
  });

  @override
  State<SearchProductSheet> createState() => _SearchProductSheetState();
}

class _SearchProductSheetState extends State<SearchProductSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _matchesQuery(dynamic product) {
    final String q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;

    final String name = (product['name']?.toString() ?? '').toLowerCase();
    final String barcode = (product['barcode']?.toString() ?? '').toLowerCase();
    return name.contains(q) || barcode.contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final double bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(15, 15, 15, bottomInset + 15),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CustomTexts.titleText(title: 'Search Product', fontSize: 18),
            const SizedBox(height: 10),
            TextField(
              controller: _searchController,
              autofocus: true,
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                labelText: 'Search by name or barcode',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                        icon: const Icon(Icons.clear),
                      )
                    : null,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: SingleChildScrollView(
                child: ShowProducts(
                  title: 'Results',
                  isForCart: false,
                  subTitle: 'Tap to Edit',
                  filteredCondition: _matchesQuery,
                  resetKey: _query.trim().toLowerCase(),
                  products: widget.products,
                  onTotalsChanged: (_) => widget.onProductUpdated(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
