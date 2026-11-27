import 'package:flutter/material.dart';
import 'package:shopkeeper/utils/currencies.dart';
import 'package:shopkeeper/utils/custom_colors.dart';
import 'package:shopkeeper/widgets/clearable_text_field.dart';
import 'package:shopkeeper/utils/custom_texts.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() =>
      _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _signInEmailTEController = TextEditingController();
  final TextEditingController _signInPasswordTEController = TextEditingController();
  bool _isVisiblePassword = false;


  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Card(
          margin: EdgeInsets.all(15),
          elevation: 0,
          color: Colors.tealAccent,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                ClearableTextField(
                  controller: _signInEmailTEController,
                  keyboardType: TextInputType.emailAddress,
                  labelText: "E-mail",
                ),
                SizedBox(height: 15),
                TextFormField(
                  controller: _signInPasswordTEController,
                  obscureText: _isVisiblePassword? false:true,
                  decoration: InputDecoration(
                    labelText: "Password",
                    suffixIcon: IconButton(
                      onPressed: () {
                        setState(() {
                          _isVisiblePassword = !_isVisiblePassword;
                        });
                      },
                      icon: _isVisiblePassword? Icon(Icons.visibility_off, color: Colors.teal) : Icon(Icons.visibility, color: Colors.teal),
                    ),
                  ),
                ),
                SizedBox(height: 15),
                ElevatedButton(onPressed: () {}, child: Text("Sign In")),
                TextButton(onPressed: () => Navigator.pushNamed(context, '/register'), child: Text("Setup your store")),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _signInEmailTEController.dispose();
    _signInPasswordTEController.dispose();
    super.dispose();
  }
}
