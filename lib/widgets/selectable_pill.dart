import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class SelectablePill extends StatelessWidget {
  const SelectablePill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.height = 36,
    this.padding = const EdgeInsets.symmetric(horizontal: 14),
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double height;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.accent : AppColors.surfaceHigh,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          height: height,
          padding: padding,
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: selected ? const Color(0xFF1B1300) : Colors.white70,
            ),
          ),
        ),
      ),
    );
  }
}
