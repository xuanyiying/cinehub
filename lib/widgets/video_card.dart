import 'package:flutter/material.dart';

import '../models/video.dart';
import '../theme/app_theme.dart';
import 'network_poster.dart';

const SliverGridDelegateWithMaxCrossAxisExtent kVideoGridDelegate =
    SliverGridDelegateWithMaxCrossAxisExtent(
  maxCrossAxisExtent: 150,
  mainAxisSpacing: 14,
  crossAxisSpacing: 10,
  childAspectRatio: 0.52,
);

class VideoCard extends StatelessWidget {
  const VideoCard({
    super.key,
    required this.item,
    this.onTap,
    this.showSource = false,
    this.onRemove,
  });

  final VideoItem item;
  final VoidCallback? onTap;
  final bool showSource;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final subtitleParts = <String>[
      if (showSource && item.sourceName.isNotEmpty) item.sourceName,
      if (item.year != null && item.year!.isNotEmpty) item.year!,
      if (item.typeName != null && item.typeName!.isNotEmpty) item.typeName!,
    ];
    final subtitle = subtitleParts.isEmpty ? '视频' : subtitleParts.join(' · ');

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child:         Stack(
              fit: StackFit.expand,
              children: [
                NetworkPoster(
                  url: item.poster,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                if (item.score != null && item.score!.isNotEmpty)
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.68),
                        borderRadius: BorderRadius.circular(AppRadius.xs),
                      ),
                      child: Text(
                        item.score!,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.accent,
                        ),
                      ),
                    ),
                  ),
                if (item.remarks != null && item.remarks!.isNotEmpty)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.68),
                        borderRadius: BorderRadius.circular(AppRadius.xs),
                      ),
                      child: Text(
                        item.remarks!,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                if (onRemove != null)
                  Positioned(
                    top: 4,
                    left: 4,
                    child: Tooltip(
                      message: '移除收藏',
                      child: Material(
                        color: Colors.black.withValues(alpha: 0.62),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: onRemove,
                          child: const Padding(
                            padding: EdgeInsets.all(7),
                            child: Icon(
                              Icons.close,
                              size: 17,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              height: 1.25,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11.5,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
