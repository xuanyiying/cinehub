import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 28});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'CineHub 标志',
      child: Image.asset(
        'assets/brand/cinehub_logo.png',
        width: size,
        height: size,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => Icon(
          Icons.play_circle_fill,
          size: size,
          color: AppColors.accent,
        ),
      ),
    );
  }
}
