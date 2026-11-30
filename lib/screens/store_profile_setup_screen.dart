import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/widgets/clearable_text_field.dart';
import 'package:shopkeeper/utils/custom_texts.dart';

class StoreProfileSetupScreen extends StatefulWidget {
  const StoreProfileSetupScreen({super.key});

  @override
  State<StoreProfileSetupScreen> createState() =>
      _StoreProfileSetupScreenState();
}

class _StoreProfileSetupScreenState extends State<StoreProfileSetupScreen> {
  final TextEditingController _shopNameTEController = TextEditingController();
  final TextEditingController _shopAddressTEController =
      TextEditingController();
  final TextEditingController _emailTEController = TextEditingController();
  final TextEditingController _passwordTEController = TextEditingController();
  String _selectedCurrency = 'BDT';
  bool _isVisiblePassword = false;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Scaffold(
      appBar: AppBar(
        title: const Text("Store Profile Setup"),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: SurfaceCard(
          padding: const EdgeInsets.all(20),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClearableTextField(
                  controller: _shopNameTEController,
                  labelText: "Enter store name",
                ),
                SizedBox(height: 15),
                ClearableTextField(
                  controller: _shopAddressTEController,
                  labelText: "Enter store address",
                ),
                SizedBox(height: 15),
                CustomTexts.titleText(title: "Store Logo"),
                SizedBox(height: 8),
                SurfaceCard(
                  onTap: () {},
                  color: p.surfaceAlt,
                  radius: 14,
                  child: Row(
                      children: [
                        IconBadge(Icons.image_outlined, size: 48, color: p.textMuted),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CustomTexts.titleText(
                              title: 'Tap to Upload or change logo',
                              isLightColor: false,
                            ),
                            SizedBox(height: 2),
                            CustomTexts.subTitleText(
                              title: 'PNG [Coming soon...]',
                            ),
                          ],
                        ),
                      ],
                    ),
                ),
                SizedBox(height: 15),
                ClearableTextField(
                  controller: _emailTEController,
                  keyboardType: TextInputType.emailAddress,
                  labelText: "E-mail",
                ),
                SizedBox(height: 15),
                TextFormField(
                  controller: _passwordTEController,
                  obscureText: _isVisiblePassword ? false : true,
                  decoration: InputDecoration(
                    labelText: "Password",
                    suffixIcon: IconButton(
                      onPressed: () {
                        setState(() {
                          _isVisiblePassword = !_isVisiblePassword;
                        });
                      },
                      icon: Icon(
                        _isVisiblePassword
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 15),
                CustomTexts.titleText(title: "Currency"),
                SizedBox(height: 8),
                Row(
                  children: Currencies.currencies.map((currency) {
                    final isSelected = _selectedCurrency == currency['code'];
                    return Expanded(
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: 4),
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _selectedCurrency = currency['code']!;
                            });
                          },
                          child: Container(
                            height: 65,
                            decoration: BoxDecoration(
                              color: isSelected ? p.primary : p.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isSelected ? p.primary : p.border,
                                width: 1.5,
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  currency['symbol']!,
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: isSelected ? p.onPrimary : p.primary,
                                  ),
                                ),
                                SizedBox(height: 2),

                                Text(
                                  currency['code']!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isSelected
                                        ? p.onPrimary.withValues(alpha: 0.8)
                                        : p.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                SizedBox(height: 15),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        decoration: InputDecoration(
                          labelText: "Default Tax %",
                          hintText: "eg: 8.5",
                          suffixText: "%",
                          suffixStyle: TextStyle(color: p.textMuted),
                        ),
                      ),
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: TextFormField(
                        decoration: InputDecoration(
                          labelText: "Default Discount %",
                          hintText: "eg: 5.0",
                          suffixText: "%",
                          suffixStyle: TextStyle(color: p.textMuted),
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 15),
                ElevatedButton(onPressed: () {}, child: Text("Setup")),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text("Back to sign in page"),
                ),
              ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _shopNameTEController.dispose();
    _shopAddressTEController.dispose();
    _emailTEController.dispose();
    _passwordTEController.dispose();
    super.dispose();
  }
}
