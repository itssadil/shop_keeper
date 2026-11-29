import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/amounts.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_colors.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/utils/lists.dart';
import 'package:shopkeeper/widgets/total_sales_filter_card.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  void _selectCurrency(int selectedIndex) {
    setState(() {
      for (int i = 0; i < Currencies.currencies.length; i++) {
        Currencies.currencies[i]['isSelected'] = i == selectedIndex;
      }
    });

    final Map<dynamic, dynamic> chosen = Currencies.currencies[selectedIndex];
    final String code = chosen['code']?.toString() ?? '';
    final String symbol = chosen['symbol']?.toString() ?? '';

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Currency switched to $code ($symbol)'),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  String _formatTaxRate(double rate) {
    final double percent = rate * 100;
    return percent == percent.roundToDouble()
        ? '${percent.round()}%'
        : '${percent.toStringAsFixed(1)}%';
  }

  Widget _buildStoreInfoRow({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 17,
            color: CustomColors.primaryColor,
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 86,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.grey.shade600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetaChip({required String label, required String value}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: Colors.grey.shade600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: CustomColors.primaryColor,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final String activeCurrency = Currencies.selectedSymbol;
    final String taxLabel = _formatTaxRate(Amounts.defaultTax);
    final String paymentSummary = PaymentMethods.methods.isNotEmpty
        ? PaymentMethods.methods.join(' • ')
        : 'Cash';

    return ListView(
      padding: const EdgeInsets.all(15),
      children: [
        CustomTexts.titleText(title: 'Store Profile & Settings', fontSize: 18),
        const SizedBox(height: 10),
        Card(
          elevation: 1,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: CustomColors.primaryColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        CustomTexts.storeNamePrefix,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: CustomColors.primaryColor,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CustomTexts.titleText(
                            title: CustomTexts.storeName,
                            fontSize: 16,
                            isLightColor: false,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Point of Sale Register',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const Divider(height: 20),
                _buildStoreInfoRow(
                  icon: Icons.location_on_outlined,
                  label: 'Address',
                  value: CustomTexts.storeAddress,
                ),
                _buildStoreInfoRow(
                  icon: Icons.phone_outlined,
                  label: 'Phone',
                  value: CustomTexts.storePhoneNumber,
                ),
                _buildStoreInfoRow(
                  icon: Icons.receipt_long_outlined,
                  label: 'VAT No',
                  value: CustomTexts.storeVatNo,
                ),
                _buildStoreInfoRow(
                  icon: Icons.assignment_return_outlined,
                  label: 'Returns',
                  value: '${CustomTexts.returnedDateBeforeDays} days with receipt',
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _buildMetaChip(label: 'Active Currency', value: activeCurrency),
                    _buildMetaChip(label: 'Default VAT', value: taxLabel),
                    _buildMetaChip(
                      label: 'Receipt Prefix',
                      value: CustomTexts.storeNamePrefix,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'Payment Methods: $paymentSummary',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey.shade600,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        CustomTexts.titleText(title: 'Sales Overview', fontSize: 16),
        const SizedBox(height: 8),
        const TotalSalesFilterCard(),
        const SizedBox(height: 16),
        CustomTexts.titleText(title: 'Display Currency', fontSize: 16),
        const SizedBox(height: 4),
        Text(
          'Updates prices, discounts, order totals, and receipts across the app.',
          style: TextStyle(
            fontSize: 12,
            color: Colors.grey.shade600,
          ),
        ),
        const SizedBox(height: 10),
        ...List.generate(Currencies.currencies.length, (i) {
          final Map<dynamic, dynamic> entry = Currencies.currencies[i];
          final String symbol = entry['symbol']?.toString() ?? '';
          final String code = entry['code']?.toString() ?? '';
          final String name = entry['name']?.toString() ?? code;
          final bool isSelected = entry['isSelected'] == true;

          return Card(
            margin: const EdgeInsets.only(bottom: 8),
            elevation: isSelected ? 1.5 : 0.5,
            color: isSelected
                ? CustomColors.primaryColor.withValues(alpha: 0.05)
                : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: isSelected
                    ? CustomColors.primaryColor
                    : Colors.grey.shade300,
                width: isSelected ? 1.5 : 1,
              ),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _selectCurrency(i),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: isSelected
                            ? CustomColors.primaryColor
                            : Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        symbol,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: isSelected ? Colors.white : Colors.black87,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$code — $name',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: Colors.black87,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isSelected
                                ? 'Active currency'
                                : 'Tap to switch currency',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: isSelected
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                              color: isSelected
                                  ? CustomColors.primaryColor
                                  : Colors.grey.shade600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      isSelected
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      color: isSelected
                          ? CustomColors.primaryColor
                          : Colors.grey.shade400,
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ],
    );
  }
}