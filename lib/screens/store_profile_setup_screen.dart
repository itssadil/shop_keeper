import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_colors.dart';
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
    return Scaffold(
      appBar: AppBar(
        title: Text("Store Profile Setup"),
        leading: Icon(Icons.store_mall_directory_outlined),
      ),
      body: Card(
        margin: EdgeInsets.all(15),
        elevation: 0,
        color: Colors.tealAccent,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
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
                InkWell(
                  onTap: () {},
                  child: Card(
                    elevation: 0,
                    child: Row(
                      children: [
                        Icon(Icons.image, size: 50, color: Colors.grey),
                        SizedBox(width: 10),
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
                      icon: _isVisiblePassword
                          ? Icon(Icons.visibility_off, color: Colors.teal)
                          : Icon(Icons.visibility, color: Colors.teal),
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
                              color: isSelected
                                  ? CustomColors.primaryColor
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isSelected
                                    ? CustomColors.primaryColor
                                    : Colors.grey.shade300,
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
                                    color: isSelected
                                        ? Colors.white
                                        : CustomColors.primaryColor,
                                  ),
                                ),
                                SizedBox(height: 2),

                                Text(
                                  currency['code']!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isSelected
                                        ? Colors.white70
                                        : Colors.grey.shade600,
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
                          suffixStyle: TextStyle(color: Colors.grey),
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
                          suffixStyle: TextStyle(color: Colors.grey),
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
