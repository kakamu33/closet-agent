import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Fixed labels never animate into or overlap the editable area.
class AppField extends StatelessWidget {
  const AppField({super.key, required this.label, required this.child});
  final String label;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: AppTheme.ink,
          height: 1.5,
        ),
      ),
      const SizedBox(height: 8),
      child,
    ],
  );
}
