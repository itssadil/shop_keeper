import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The Google "G" mark, painted (no image asset), for "Sign in with Google"
/// buttons.
class GoogleMark extends StatelessWidget {
  const GoogleMark({super.key, this.size = 20});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Google',
      child: SizedBox.square(
        dimension: size,
        child: const CustomPaint(painter: _GoogleMarkPainter()),
      ),
    );
  }
}

class _GoogleMarkPainter extends CustomPainter {
  const _GoogleMarkPainter();

  static const Color _blue = Color(0xFF4285F4);
  static const Color _green = Color(0xFF34A853);
  static const Color _yellow = Color(0xFFFBBC05);
  static const Color _red = Color(0xFFEA4335);

  @override
  void paint(Canvas canvas, Size size) {
    final double s = size.shortestSide;
    final double stroke = s * 0.2;
    final Offset c = Offset(size.width / 2, size.height / 2);
    final double r = (s - stroke) / 2;
    final Rect ring = Rect.fromCircle(center: c, radius: r);
    Paint arc(Color color) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;

    double deg(double d) => d * math.pi / 180;
    // Angles clockwise from 3 o'clock; the gap on the right is the G's mouth.
    canvas.drawArc(ring, deg(-40), deg(-95), false, arc(_red)); // top
    canvas.drawArc(ring, deg(-135), deg(-90), false, arc(_yellow)); // left
    canvas.drawArc(ring, deg(135), deg(-90), false, arc(_green)); // bottom
    canvas.drawArc(ring, deg(45), deg(-45), false, arc(_blue)); // lower right

    // The crossbar.
    canvas.drawRect(
      Rect.fromLTWH(c.dx, c.dy - stroke / 2, r + stroke / 2, stroke),
      Paint()..color = _blue,
    );
  }

  @override
  bool shouldRepaint(_GoogleMarkPainter oldDelegate) => false;
}

/// A "Sign in with Google" button with the Google mark.
class GoogleSignInButton extends StatelessWidget {
  const GoogleSignInButton({
    super.key,
    required this.onPressed,
    this.label = 'Sign in with Google',
    this.busy = false,
  });

  final VoidCallback? onPressed;
  final String label;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return ElevatedButton.icon(
      onPressed: busy ? null : onPressed,
      icon: busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Container(
              padding: const EdgeInsets.all(2),
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
              child: const GoogleMark(size: 16),
            ),
      label: Text(label),
    );
  }
}
