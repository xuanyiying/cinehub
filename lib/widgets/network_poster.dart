import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class NetworkPoster extends StatelessWidget {
  const NetworkPoster({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.borderRadius = BorderRadius.zero,
  });

  final String? url;
  final BoxFit fit;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    final imageUrl = url?.trim();
    Widget child;
    if (imageUrl == null || imageUrl.isEmpty) {
      child = _placeholder();
    } else {
      child = CachedNetworkImage(
        imageUrl: imageUrl,
        httpHeaders: _headersFor(imageUrl),
        memCacheWidth: 600,
        fit: fit,
        fadeInDuration: const Duration(milliseconds: 180),
        placeholder: (_, __) => _placeholder(),
        errorWidget: (_, __, ___) => _placeholder(),
      );
    }
    return ClipRRect(borderRadius: borderRadius, child: child);
  }

  Widget _placeholder({IconData icon = Icons.movie_creation_outlined}) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.surfaceHigh, AppColors.surface],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      alignment: Alignment.center,
      child: Icon(icon, color: AppColors.textTertiary, size: 34),
    );
  }

  static Map<String, String> _headersFor(String url) {
    final headers = <String, String>{
      'User-Agent':
          'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
    };
    final uri = Uri.tryParse(url);
    if (uri != null && uri.hasAuthority) {
      headers['Referer'] = '${uri.scheme}://${uri.authority}/';
    }
    return headers;
  }
}
