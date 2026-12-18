import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/source_config.dart';
import '../models/video.dart';
import '../screens/detail_screen.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'empty_state.dart';
import 'video_card.dart';

class PagedVideoGrid extends StatefulWidget {
  const PagedVideoGrid({
    super.key,
    required this.source,
    this.categoryId,
    this.keyword,
    this.onTapItem,
    this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 8),
  });

  final SourceConfig source;
  final String? categoryId;
  final String? keyword;
  final ValueChanged<VideoItem>? onTapItem;
  final EdgeInsets padding;

  @override
  State<PagedVideoGrid> createState() => _PagedVideoGridState();
}

class _PagedVideoGridState extends State<PagedVideoGrid> {
  final ScrollController _scrollController = ScrollController();
  final List<VideoItem> _items = [];
  int _page = 0;
  int _pageCount = 1;
  bool _loading = false;
  bool _loadingMore = false;
  bool _loadMoreFailed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadFirst();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 320) {
      _loadMore();
    }
  }

  Future<void> _loadFirst() async {
    final app = context.read<AppState>();
    setState(() {
      _loading = true;
      _error = null;
      _loadMoreFailed = false;
    });
    try {
      final page = await app.loadList(
        widget.source,
        page: 1,
        categoryId: widget.categoryId,
        keyword: widget.keyword,
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _items
          ..clear()
          ..addAll(page.items);
        _page = 1;
        _pageCount = page.pageCount < 1 ? 1 : page.pageCount;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _page >= _pageCount) return;
    final app = context.read<AppState>();
    setState(() {
      _loadingMore = true;
      _loadMoreFailed = false;
    });
    try {
      final next = _page + 1;
      final page = await app.loadList(
        widget.source,
        page: next,
        categoryId: widget.categoryId,
        keyword: widget.keyword,
      );
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        _page = next;
        _pageCount = page.pageCount < 1 ? 1 : page.pageCount;
        final existing = _items.map((e) => e.key).toSet();
        _items.addAll(page.items.where((e) => existing.add(e.key)));
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        _loadMoreFailed = true;
      });
    }
  }

  void _openItem(VideoItem item) {
    if (widget.onTapItem != null) {
      widget.onTapItem!(item);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DetailScreen(initial: item),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _items.isEmpty) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.accent),
      );
    }
    if (_error != null && _items.isEmpty) {
      return EmptyState(
        icon: Icons.cloud_off_outlined,
        title: '加载失败',
        subtitle: _error,
        action: FilledButton(
          onPressed: _loadFirst,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.accent,
            foregroundColor: const Color(0xFF1B1300),
          ),
          child: const Text('重试'),
        ),
      );
    }
    if (_items.isEmpty) {
      return const EmptyState(
        icon: Icons.movie_outlined,
        title: '暂无内容',
        subtitle: '换个分类或片源试试',
      );
    }

    final hasMore = _page < _pageCount;
    return RefreshIndicator(
      onRefresh: _loadFirst,
      color: AppColors.accent,
      backgroundColor: AppColors.surfaceHigh,
      child: CustomScrollView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: widget.padding,
            sliver: SliverGrid(
              gridDelegate: kVideoGridDelegate,
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final item = _items[index];
                  return VideoCard(
                    item: item,
                    onTap: () => _openItem(item),
                  );
                },
                childCount: _items.length,
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 52,
              child: _loadMoreFailed
                  ? Center(
                      child: TextButton(
                        onPressed: _loadMore,
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.accent,
                        ),
                        child: const Text('加载更多失败，点击重试'),
                      ),
                    )
                  : _loadingMore
                      ? const Center(
                          child: SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: AppColors.accent,
                            ),
                          ),
                        )
                      : !hasMore
                          ? const Center(
                              child: Text(
                                '— 已经到底了 —',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.white38,
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }
}
