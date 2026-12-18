import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/source_config.dart';
import '../models/video.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/empty_state.dart';
import '../widgets/paged_video_grid.dart';
import '../widgets/selectable_pill.dart';
import 'sources_screen.dart';

class CategoryScreen extends StatefulWidget {
  const CategoryScreen({super.key});

  @override
  State<CategoryScreen> createState() => _CategoryScreenState();
}

class _CategoryScreenState extends State<CategoryScreen>
    with AutomaticKeepAliveClientMixin {
  String? _loadedSourceId;
  List<VideoCategory> _categories = [];
  String? _selectedCategoryId;
  bool _loadingCategories = false;
  String? _categoryError;

  @override
  bool get wantKeepAlive => true;

  Future<void> _loadCategories(SourceConfig source) async {
    final app = context.read<AppState>();
    setState(() {
      _loadedSourceId = source.id;
      _loadingCategories = true;
      _categoryError = null;
      _categories = [];
      _selectedCategoryId = null;
    });
    try {
      final cats = await app.loadCategories(source);
      if (!mounted) return;
      setState(() {
        _loadingCategories = false;
        _categories = cats;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingCategories = false;
        _categoryError = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final app = context.watch<AppState>();
    final source = app.currentSource;

    if (source == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('分类')),
        body: EmptyState(
          icon: Icons.dns_outlined,
          title: '尚未启用任何片源',
          subtitle: '前往片源管理启用内置片源，或添加自定义 CMS 接口片源',
          action: FilledButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SourcesScreen()),
            ),
            child: const Text('管理片源'),
          ),
        ),
      );
    }

    if (_loadedSourceId != source.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadCategories(source);
      });
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('分类'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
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
      body: Column(
        children: [
          SizedBox(
            height: 46,
            child: _loadingCategories
                ? const Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.accent,
                      ),
                    ),
                  )
                : ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      SelectablePill(
                        label: '全部',
                        selected: _selectedCategoryId == null,
                        onTap: () =>
                            setState(() => _selectedCategoryId = null),
                      ),
                      ..._categories.map(
                        (c) => Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: SelectablePill(
                            label: c.name,
                            selected: _selectedCategoryId == c.id,
                            onTap: () =>
                                setState(() => _selectedCategoryId = c.id),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
          if (_categoryError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '分类加载失败：$_categoryError（仍可浏览全部内容）',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _loadCategories(source),
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: PagedVideoGrid(
              key: ValueKey('${source.id}:${_selectedCategoryId ?? 'all'}'),
              source: source,
              categoryId: _selectedCategoryId,
            ),
          ),
        ],
      ),
    );
  }
}
