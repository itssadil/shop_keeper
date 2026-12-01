import 'package:flutter/material.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// "Step 2 of 3" indicator shown on each new-store setup screen:
/// Store details → Firebase → Google sign-in.
class SetupSteps extends StatelessWidget {
  const SetupSteps({super.key, required this.current});

  /// 1, 2 or 3.
  final int current;

  static const List<String> labels = ['Store details', 'Firebase', 'Sign in'];

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Step $current of ${labels.length}',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: p.primary,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (int i = 0; i < labels.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(child: _step(context, i + 1, labels[i])),
            ],
          ],
        ),
      ],
    );
  }

  Widget _step(BuildContext context, int number, String label) {
    final p = context.pal;
    final bool done = number < current;
    final bool active = number == current;
    final Color color = done
        ? p.success
        : active
        ? p.primary
        : p.border;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          height: 4,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            if (done) ...[
              Icon(Icons.check_rounded, size: 13, color: p.success),
              const SizedBox(width: 2),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active || done ? p.textPrimary : p.textMuted,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
