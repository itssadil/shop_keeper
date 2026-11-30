import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/app_theme.dart';
import 'package:shopkeeper/theme/app_widgets.dart';
import 'package:shopkeeper/utils/custom_texts.dart';
import 'package:shopkeeper/widgets/clearable_text_field.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _signInEmailTEController = TextEditingController();
  final TextEditingController _signInPasswordTEController = TextEditingController();
  bool _isVisiblePassword = false;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: const IconBadge(
                      Icons.storefront_rounded,
                      size: 64,
                      selected: true,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Welcome back',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Sign in to ${CustomTexts.storeName}',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: p.textMuted),
                  ),
                  const SizedBox(height: 24),
                  SurfaceCard(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ClearableTextField(
                          controller: _signInEmailTEController,
                          keyboardType: TextInputType.emailAddress,
                          labelText: 'E-mail',
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _signInPasswordTEController,
                          obscureText: !_isVisiblePassword,
                          decoration: InputDecoration(
                            labelText: 'Password',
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
                        const SizedBox(height: 18),
                        ElevatedButton(
                          onPressed: () {},
                          child: const Text('Sign In'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => Navigator.pushNamed(context, '/register'),
                    child: const Text('Setup your store'),
                  ),
                ],
              ),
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
