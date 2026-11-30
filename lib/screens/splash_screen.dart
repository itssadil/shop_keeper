// import 'dart:async';
//
// import 'package:flutter/material.dart';
// import 'package:shopkeeper/utils/custom_colors.dart';
// import 'package:shopkeeper/utils/custom_texts.dart';
//
// class SplashScreen extends StatefulWidget {
//   final String nextRoute;
//   final Duration duration;
//
//   const SplashScreen({
//     super.key,
//     this.nextRoute = '/home',
//     this.duration = const Duration(seconds: 2),
//   });
//
//   @override
//   State<SplashScreen> createState() => _SplashScreenState();
// }
//
// class _SplashScreenState extends State<SplashScreen>
//     with SingleTickerProviderStateMixin {
//   late final AnimationController _controller;
//   late final Animation<double> _fadeAnimation;
//   late final Animation<double> _scaleAnimation;
//   Timer? _navTimer;
//
//   @override
//   void initState() {
//     super.initState();
//
//     _controller = AnimationController(
//       vsync: this,
//       duration: const Duration(milliseconds: 750),
//     );
//
//     _fadeAnimation = CurvedAnimation(
//       parent: _controller,
//       curve: Curves.easeOut,
//     );
//
//     _scaleAnimation = Tween<double>(begin: 0.9, end: 1.0).animate(
//       CurvedAnimation(
//         parent: _controller,
//         curve: Curves.easeOutBack,
//       ),
//     );
//
//     _controller.forward();
//
//     _navTimer = Timer(widget.duration, () {
//       if (!mounted) return;
//       Navigator.of(context).pushReplacementNamed(widget.nextRoute);
//     });
//   }
//
//   @override
//   void dispose() {
//     _navTimer?.cancel();
//     _controller.dispose();
//     super.dispose();
//   }
//
//   @override
//   Widget build(BuildContext context) {
//     final Color primary = CustomColors.primaryColor;
//
//     return Scaffold(
//       backgroundColor: primary,
//       body: SafeArea(
//         child: Center(
//           child: FadeTransition(
//             opacity: _fadeAnimation,
//             child: ScaleTransition(
//               scale: _scaleAnimation,
//               child: Column(
//                 mainAxisSize: MainAxisSize.min,
//                 children: [
//                   Container(
//                     width: 88,
//                     height: 88,
//                     decoration: BoxDecoration(
//                       color: Colors.white,
//                       borderRadius: BorderRadius.circular(20),
//                       boxShadow: [
//                         BoxShadow(
//                           color: Colors.black.withValues(alpha: 0.16),
//                           blurRadius: 16,
//                           offset: const Offset(0, 6),
//                         ),
//                       ],
//                     ),
//                     child: Icon(
//                       Icons.point_of_sale_rounded,
//                       size: 46,
//                       color: primary,
//                     ),
//                   ),
//                   const SizedBox(height: 18),
//                   Text(
//                     CustomTexts.storeName,
//                     textAlign: TextAlign.center,
//                     style: const TextStyle(
//                       color: Colors.white,
//                       fontSize: 22,
//                       fontWeight: FontWeight.w800,
//                       letterSpacing: 0.6,
//                     ),
//                   ),
//                   const SizedBox(height: 6),
//                   Text(
//                     'POS & Cashbook',
//                     style: TextStyle(
//                       color: Colors.white.withValues(alpha: 0.85),
//                       fontSize: 13,
//                       fontWeight: FontWeight.w500,
//                       letterSpacing: 0.4,
//                     ),
//                   ),
//                   const SizedBox(height: 28),
//                   const SizedBox(
//                     width: 24,
//                     height: 24,
//                     child: CircularProgressIndicator(
//                       strokeWidth: 2.4,
//                       valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
//                     ),
//                   ),
//                 ],
//               ),
//             ),
//           ),
//         ),
//       ),
//     );
//   }
// }