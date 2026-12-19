import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/video.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/empty_state.dart';
import '../widgets/video_card.dart';
import 'detail_screen.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  bool _searching = false;
  bool _searched = false;
  String? _error;
  List<VideoItem> _results = [];
  int _failedSources = 0;
  int _totalSources = 0;
  String _lastKeyword = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit([String? value]) async {
    final kw = (value ?? _controller.text).trim();
    if (kw.isEmpty) return;
    if (value != null) _controller.text = kw;
    FocusScope.of(context).unfocus();

    final app = context.read<AppState>();
    setState(() {
      _searching = true;
      _searched = true;
      _error = null;
      _results = [];
      _lastKeyword = kw;
    });
    app.recordSearchHistory(kw);
    try {
      final result = await app.search(kw);
      if (!mounted) return;
      setState(() {
        _searching = false;
        _results = result.items;
        _failedSources = result.failedSources;
        _totalSources = result.totalSources;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _error = e.toString();
      });
    }
  }

  void _openDetail(VideoItem item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => DetailScreen(initial: item)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: TextField(
            controller: _controller,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onSubmitted: _submit,
            style: const TextStyle(fontSize: 15, color: Colors.white),
            decoration: InputDecoration(
              hintText: '搜索电影、剧集、短片…',
              prefixIcon: const Icon(Icons.search, size: 20),
              border: const OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(12)),
                borderSide: BorderSide.none,
              ),
              suffixIcon: _controller.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空输入',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(() => _controller.clear()),
                    ),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed: _searching ? null : () => _submit(),
              child: const Text('搜索'),
            ),
          ),
        ],
      ),
      body: _buildBody(app),
    );
  }

  Widget _buildBody(AppState app) {
    if (_searching) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.accent),
      );
    }
    if (_error != null) {
      return EmptyState(
        icon: Icons.error_outline,
        title: '搜索失败',
        subtitle: _error,
        action: FilledButton(
          onPressed: () => _submit(_lastKeyword),
          child: const Text('重试'),
        ),
      );
    }
    if (!_searched) {
      return _buildHistory(app);
    }
    if (_results.isEmpty) {
      return EmptyState(
        icon: Icons.search_off,
        title: '未找到与「$_lastKeyword」相关的内容',
        subtitle: _failedSources > 0
            ? '有 $_failedSources 个片源请求失败，请检查网络或片源配置'
            : '换个关键词试试，支持按片名、类型、简介搜索',
      );
    }

    final summary = '在 $_totalSources 个片源中找到 ${_results.length} 个结果'
        '${_failedSources > 0 ? '（$_failedSources 个片源请求失败）' : ''}';
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Text(
              summary,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          sliver: SliverGrid(
            gridDelegate: kVideoGridDelegate,
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final item = _results[index];
                return VideoCard(
                  item: item,
                  showSource: true,
                  onTap: () => _openDetail(item),
                );
              },
              childCount: _results.length,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHistory(AppState app) {
    if (app.searchHistory.isEmpty) {
      return const EmptyState(
        icon: Icons.manage_search,
        title: '搜索全站片源',
        subtitle: '同时搜索所有已启用的片源，支持按片名、类型、简介查找',
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Row(
          children: [
            const Text(
              '搜索历史',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            const Spacer(),
            TextButton(
              onPressed: app.clearSearchHistory,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.textSecondary,
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: const Text('清空', style: TextStyle(fontSize: 12.5)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: app.searchHistory
              .map(
                (kw) => ActionChip(
                  label: Text(kw),
                  labelStyle: const TextStyle(
                    fontSize: 13,
                    color: Colors.white70,
                  ),
                  backgroundColor: AppColors.surfaceHigh,
                  side: BorderSide.none,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  onPressed: () => _submit(kw),
                ),
              )
              .toList(),
        ),
      ],
    );
  }
}
