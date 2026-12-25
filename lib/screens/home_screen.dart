import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/source_config.dart';
import '../models/video.dart';
import '../services/source_exception.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/brand_logo.dart';
import '../widgets/empty_state.dart';
import '../widgets/network_poster.dart';
import '../widgets/section_header.dart';
import '../widgets/video_card.dart';
import 'category_list_screen.dart';
import 'detail_screen.dart';
import 'search_screen.dart';
import 'sources_screen.dart';

class _HomeSection {
  const _HomeSection({required this.category, required this.items});

  final VideoCategory category;
  final List<VideoItem> items;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with AutomaticKeepAliveClientMixin {
  final PageController _bannerController =
      PageController(viewportFraction: 0.9);

  String? _loadedSourceId;
  bool _loading = false;
  String? _error;
  List<_HomeSection> _sections = [];
  List<VideoItem> _featured = [];
  int _bannerIndex = 0;
  Timer? _bannerTimer;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _stopBannerTimer();
    _bannerController.dispose();
    super.dispose();
  }

  void _stopBannerTimer() {
    _bannerTimer?.cancel();
    _bannerTimer = null;
  }

  void _startBannerTimer() {
    _stopBannerTimer();
    if (_featured.length < 2) return;
    _bannerTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!mounted || !_bannerController.hasClients) return;
      final next = (_bannerIndex + 1) % _featured.length;
      _bannerController.animateToPage(
        next,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Future<VideoPage> _safeList(
    AppState app,
    SourceConfig source,
    String categoryId,
  ) async {
    try {
      return await app.loadList(source, page: 1, categoryId: categoryId);
    } catch (_) {
      return const VideoPage(items: [], page: 1, pageCount: 0, total: 0);
    }
  }

  Future<void> _load(SourceConfig source) async {
    final app = context.read<AppState>();
    _stopBannerTimer();
    setState(() {
      _loadedSourceId = source.id;
      _loading = true;
      _error = null;
      _sections = [];
      _featured = [];
      _bannerIndex = 0;
    });
    try {
      final cats = await app.loadCategories(source);
      final sections = <_HomeSection>[];
      if (cats.isEmpty) {
        final page = await app.loadList(source, page: 1);
        if (page.items.isNotEmpty) {
          sections.add(
            _HomeSection(
              category: VideoCategory(id: '', name: '最新推荐', sourceId: source.id),
              items: page.items,
            ),
          );
        }
      } else {
        final picked = cats.take(5).toList();
        final pages = await Future.wait(
          picked.map((c) => _safeList(app, source, c.id)),
        );
        for (var i = 0; i < picked.length; i++) {
          if (pages[i].items.isNotEmpty) {
            sections.add(
              _HomeSection(category: picked[i], items: pages[i].items),
            );
          }
        }
      }
      if (sections.isEmpty) {
        throw const SourceException('该片源未返回任何内容，请检查片源配置');
      }
      final featured = <VideoItem>[];
      for (final section in sections) {
        for (final item in section.items) {
          if (featured.length >= 5) break;
          if (!featured.any((e) => e.key == item.key)) featured.add(item);
        }
        if (featured.length >= 5) break;
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        _sections = sections;
        _featured = featured;
      });
      _startBannerTimer();
      unawaited(_fillPosters(source, sections, featured));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  /// 列表页通常不含海报，首屏先展示文字，随后异步从详情页补全并局部刷新。
  Future<void> _fillPosters(
    SourceConfig source,
    List<_HomeSection> sections,
    List<VideoItem> featured,
  ) async {
    final app = context.read<AppState>();
    final candidates = <VideoItem>[
      for (final section in sections) ...section.items,
    ];
    final posters = await app.loadPosters(source, candidates);
    if (posters.isEmpty || !mounted || _loadedSourceId != source.id) return;
    VideoItem applyPoster(VideoItem item) {
      final url = posters[item.id];
      if (url == null || url.isEmpty) return item;
      return item.copyWith(poster: url);
    }

    setState(() {
      _sections = [
        for (final section in sections)
          _HomeSection(
            category: section.category,
            items: [for (final item in section.items) applyPoster(item)],
          ),
      ];
      _featured = [for (final item in featured) applyPoster(item)];
    });
  }

  void _openSources() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SourcesScreen()),
    );
  }

  void _openSearch() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SearchScreen()),
    );
  }

  void _openDetail(VideoItem item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => DetailScreen(initial: item)),
    );
  }

  void _openSection(_HomeSection section) {
    final source = context.read<AppState>().currentSource;
    if (source == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CategoryListScreen(
          source: source,
          category: section.category,
        ),
      ),
    );
  }

  void _showSourcePicker() {
    final app = context.read<AppState>();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      builder: (ctx) {
        final current = app.currentSource;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    '选择片源',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
                ...app.sources.map(
                  (s) => ListTile(
                    enabled: s.enabled,
                    leading: Icon(
                      Icons.rss_feed,
                      color: s.enabled ? AppColors.accent : Colors.white24,
                    ),
                    title: Text(
                      s.name,
                      style: TextStyle(
                        color: s.enabled ? Colors.white : Colors.white38,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      s.apiBase,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    trailing: s.id == current?.id
                        ? const Icon(Icons.check_circle, color: AppColors.accent)
                        : (!s.enabled
                            ? const Text(
                                '已停用',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.white38,
                                ),
                              )
                            : null),
                    onTap: s.enabled
                        ? () {
                            app.setPreferredSource(s.id);
                            Navigator.of(ctx).pop();
                          }
                        : null,
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.tune, color: Colors.white70),
                  title: const Text(
                    '管理片源',
                    style: TextStyle(color: Colors.white, fontSize: 15),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right,
                    color: AppColors.textSecondary,
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _openSources();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final app = context.watch<AppState>();
    final source = app.currentSource;

    if (source == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('CineHub')),
        body: EmptyState(
          icon: Icons.dns_outlined,
          title: '尚未启用任何片源',
          subtitle: '前往片源管理启用内置片源，或添加自定义 CMS 接口片源',
          action: FilledButton(
            onPressed: _openSources,
            child: const Text('管理片源'),
          ),
        ),
      );
    }

    if (_loadedSourceId != source.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load(source);
      });
    }

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            BrandLogo(size: 26),
            SizedBox(width: 9),
            Text('CineHub', style: AppTextStyles.titleLarge),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '搜索',
            icon: const Icon(Icons.search),
            onPressed: _openSearch,
          ),
        ],
      ),
      body: _buildBody(source),
    );
  }

  Widget _buildBody(SourceConfig source) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.accent),
      );
    }
    if (_error != null) {
      return EmptyState(
        icon: Icons.cloud_off_outlined,
        title: '内容加载失败',
        subtitle: _error,
        action: FilledButton(
          onPressed: () => _load(source),
          child: const Text('重试'),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _load(source),
      color: AppColors.accent,
      backgroundColor: AppColors.surfaceHigh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(child: _buildSourceBar(source)),
          if (_featured.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(left: 16),
                child: SizedBox(
                  height: 208,
                  child: PageView.builder(
                    controller: _bannerController,
                    itemCount: _featured.length,
                    onPageChanged: (i) => setState(() => _bannerIndex = i),
                    itemBuilder: (context, index) {
                      final item = _featured[index];
                      return Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: _FeaturedBanner(
                          item: item,
                          onTap: () => _openDetail(item),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            if (_featured.length > 1)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < _featured.length; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          width: i == _bannerIndex ? 16 : 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: i == _bannerIndex
                                ? AppColors.accent
                                : Colors.white24,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
          for (final section in _sections)
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 8, 10),
                    child: SectionHeader(
                      title: section.category.name,
                      onMore: () => _openSection(section),
                    ),
                  ),
                  SizedBox(
                    height: 228,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      scrollDirection: Axis.horizontal,
                      itemCount: section.items.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      itemBuilder: (context, index) {
                        final item = section.items[index];
                        return SizedBox(
                          width: 128,
                          child: VideoCard(
                            item: item,
                            onTap: () => _openDetail(item),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 28)),
        ],
      ),
    );
  }

  Widget _buildSourceBar(SourceConfig source) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 8, 10),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Material(
                color: AppColors.surfaceHigh,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _showSourcePicker,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.rss_feed,
                          size: 16,
                          color: AppColors.accent,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            source.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        const Icon(
                          Icons.expand_more,
                          size: 16,
                          color: AppColors.textSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: '管理片源',
            icon: const Icon(
              Icons.tune,
              size: 20,
              color: AppColors.textSecondary,
            ),
            onPressed: _openSources,
          ),
        ],
      ),
    );
  }
}

class _FeaturedBanner extends StatelessWidget {
  const _FeaturedBanner({required this.item, required this.onTap});

  final VideoItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Material(
        color: AppColors.surface,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              NetworkPoster(url: item.poster),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Color(0xCC000000),
                      Color(0xF2000000),
                    ],
                    stops: [0.2, 0.7, 1.0],
                  ),
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 14,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        if (item.score != null && item.score!.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.accentFill,
                              borderRadius: BorderRadius.circular(AppRadius.xs),
                            ),
                            child: Text(
                              '评分 ${item.score!}',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.onAccent,
                              ),
                            ),
                          ),
                        if (item.score != null &&
                            item.score!.isNotEmpty &&
                            item.remarks != null &&
                            item.remarks!.isNotEmpty)
                          const SizedBox(width: 6),
                        if (item.remarks != null && item.remarks!.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(6),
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
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    if (item.metaLine.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        item.metaLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Positioned(
                right: 14,
                top: 14,
                child: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.45),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 26,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
