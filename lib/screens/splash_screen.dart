import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shopkeeper/customer_display/customer_display_service.dart';
import 'package:shopkeeper/services/app_flow.dart';
import 'package:shopkeeper/services/store_profile.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// First screen of the app.
///
/// Shows the brand while [AppFlow] loads local data, starts Firebase, checks
/// the signed-in user and whether the store is set up, then replaces itself
/// with the right screen (login, store setup or home).
///
/// No Timer is used: the minimum display time is a Future that is simply
/// ignored if the screen has gone, and every navigation and setState checks
/// [mounted] first.
class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    this.minimumDisplay = const Duration(milliseconds: 1100),
    this.continueTo,
  });

  /// Keeps the splash on screen long enough to avoid a flash on fast devices.
  final Duration minimumDisplay;

  /// Where to go instead of home once the store is loaded (a deep link such
  /// as `/customer-view?tillId=…` opened in a new tab). Sign-in and setup
  /// still come first when they are needed.
  final String? continueTo;

  /// Where to go once the store is loaded and [route] (from [AppFlow]) says
  /// where the app would open: a deep link wins; otherwise a device paired
  /// as a customer display opens the Customer View of its till instead of
  /// the Sell screen (after a restart, a reload, or opening the site's
  /// address). Sign-in and setup steps are never skipped.
  static String routeAfterStart(String route, String? continueTo) {
    if (route != AppRoutes.home) return route;
    if (continueTo != null) return continueTo;
    return CustomerDisplay.instance.displayStartRoute() ?? route;
  }

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  static const Duration _bootTimeout = Duration(seconds: 25);

  late final AnimationController _controller;
  late final Animation<double> _logoScale;
  late final Animation<double> _logoFade;
  late final Animation<double> _textFade;
  late final Animation<Offset> _textSlide;

  String? _error;
  bool _navigating = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _logoScale = Tween<double>(begin: 0.82, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.7, curve: Curves.easeOutBack),
      ),
    );
    _logoFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.5, curve: Curves.easeOut),
    );
    _textFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.35, 1.0, curve: Curves.easeOut),
    );
    _textSlide = Tween<Offset>(begin: const Offset(0, 0.25), end: Offset.zero)
        .animate(
          CurvedAnimation(
            parent: _controller,
            curve: const Interval(0.35, 1.0, curve: Curves.easeOutCubic),
          ),
        );
    _controller.forward();
    _boot();
  }

  Future<void> _boot() async {
    if (_error != null) setState(() => _error = null);
    try {
      final List<Object?> results = await Future.wait<Object?>([
        AppFlow.instance.resolveStartRoute().timeout(_bootTimeout),
        Future<void>.delayed(widget.minimumDisplay),
      ]);
      _goTo(results.first! as String);
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _error =
            'Starting up is taking longer than usual. '
            'Check your connection and try again.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Could not start the app: $e');
    }
  }

  void _goTo(String route) {
    if (!mounted || _navigating) return;
    _navigating = true;
    Navigator.of(context).pushNamedAndRemoveUntil(
      SplashScreen.routeAfterStart(route, widget.continueTo),
      (_) => false,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final StoreProfile profile = StoreProfileState.current;
    final String title = profile.setupComplete ? profile.name : 'Shopkeeper';

    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [p.heroTop, p.heroBottom],
          ),
        ),
        child: Stack(
          children: [
            // Soft decorative circles, like the profile header.
            Positioned(top: -70, right: -50, child: _circle(220, 0.08)),
            Positioned(bottom: -90, left: -60, child: _circle(260, 0.06)),
            Positioned(top: 140, left: -30, child: _circle(90, 0.05)),
            SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FadeTransition(
                        opacity: _logoFade,
                        child: ScaleTransition(
                          scale: _logoScale,
                          child: Container(
                            width: 96,
                            height: 96,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(28),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.18),
                                  blurRadius: 24,
                                  offset: const Offset(0, 10),
                                ),
                              ],
                            ),
                            child: Icon(
                              Icons.point_of_sale_rounded,
                              size: 50,
                              color: p.heroTop,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      FadeTransition(
                        opacity: _textFade,
                        child: SlideTransition(
                          position: _textSlide,
                          child: Column(
                            children: [
                              Text(
                                title,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 26,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'POS & Cashbook',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.82),
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  letterSpacing: 1.2,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 40),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 250),
                        child: _error == null
                            ? const SizedBox(
                                key: ValueKey('loading'),
                                width: 26,
                                height: 26,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.6,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    Colors.white,
                                  ),
                                ),
                              )
                            : _ErrorPanel(
                                key: const ValueKey('error'),
                                message: _error!,
                                onRetry: _boot,
                                onSignIn: () => _goTo(AppRoutes.login),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _circle(double size, double alpha) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: Colors.white.withValues(alpha: alpha),
    ),
  );
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({
    super.key,
    required this.message,
    required this.onRetry,
    required this.onSignIn,
  });

  final String message;
  final VoidCallback onRetry;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.92),
            fontSize: 13,
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          alignment: WrapAlignment.center,
          children: [
            FilledButton.tonal(
              onPressed: onRetry,
              child: const Text('Try again'),
            ),
            TextButton(
              onPressed: onSignIn,
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              child: const Text('Go to sign in'),
            ),
          ],
        ),
      ],
    );
  }
}
