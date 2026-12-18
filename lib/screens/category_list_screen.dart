import 'package:flutter/material.dart';

import '../models/source_config.dart';
import '../models/video.dart';
import '../theme/app_theme.dart';
import '../widgets/paged_video_grid.dart';

class CategoryListScreen extends StatelessWidget {
  const CategoryListScreen({
    super.key,
    required this.source,
    required this.category,
  });

  final SourceConfig source;
  final VideoCategory category;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(category.name),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                source.name,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ),
        ],
      ),
      body: PagedVideoGrid(
        source: source,
        categoryId: category.id.isEmpty ? null : category.id,
      ),
    );
  }
}
