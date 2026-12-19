import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/video.dart';
import '../services/hls_download_service.dart';
import '../services/torrent_stream_service.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/empty_state.dart';
import '../widgets/network_poster.dart';
import '../widgets/selectable_pill.dart';
import 'player_screen.dart';

class DetailScreen extends StatefulWidget {
  const DetailScreen({super.key, required this.initial});

  final VideoItem initial;

  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  VideoDetail? _detail;
  bool _loading = true;
  String? _error;
  int _playSourceIndex = 0;
  int _episodeIndex = 0;
  bool _descExpanded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    final source = app.sourceById(widget.initial.sourceId);
    if (source == null) {
      setState(() {
        _loading = false;
        _error = '片源不存在或已被删除';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await app.loadDetail(source, widget.initial.id);
      if (!mounted) return;
      var playSourceIndex = 0;
      var episodeIndex = 0;
      final history = app.historyFor(detail.item);
      if (history != null &&
          history.playSourceIndex >= 0 &&
          history.playSourceIndex < detail.playSources.length) {
        playSourceIndex = history.playSourceIndex;
        final episodes = detail.playSources[playSourceIndex].episodes;
        if (history.episodeIndex >= 0 &&
            history.episodeIndex < episodes.length) {
          episodeIndex = history.episodeIndex;
        }
      }
      setState(() {
        _loading = false;
        _detail = detail;
        _playSourceIndex = playSourceIndex;
        _episodeIndex = episodeIndex;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _toggleFavorite(AppState app, VideoItem item) async {
    final wasFavorite = app.isFavorite(item.sourceId, item.id);
    await app.toggleFavorite(item);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(wasFavorite ? '已取消收藏' : '已加入收藏'),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  void _play(AppState app) {
    final detail = _detail;
    if (detail == null) return;
    final source = app.sourceById(detail.item.sourceId);
    if (source == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => PlayerScreen(
          source: source,
          detail: detail,
          initialPlaySourceIndex: _playSourceIndex,
          initialEpisodeIndex: _episodeIndex,
        ),
      ),
    );
  }

  String _friendlyError(Object error) {
    return error
        .toString()
        .replaceFirst(RegExp(r'^[A-Za-z]+(Exception|Error):\s*'), '')
        .replaceFirst(RegExp(r'^Unsupported operation:\s*'), '')
        .trim();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 1)),
    );
  }

  Future<void> _downloadCurrentEpisode() async {
    final detail = _detail;
    if (detail == null) return;
    final playSources = detail.playSources;
    if (playSources.isEmpty) return;
    final ps = playSources[_playSourceIndex.clamp(0, playSources.length - 1)];
    final episodes = ps.episodes;
    if (episodes.isEmpty) return;
    final episode = episodes[_episodeIndex.clamp(0, episodes.length - 1)];
    final url = episode.url;
    try {
      if (TorrentStreamService.isTorrentSource(url)) {
        final info = await TorrentStreamService.instance.addTask(url);
        _toast(info.isComplete ? '资源已下载完成，可在下载管理中播放' : '已加入下载任务');
      } else if (HlsDownloadService.isOnlineVideoUrl(url) &&
          HlsDownloadService.instance.isSupported) {
        await HlsDownloadService.instance
            .addTask(url, title: '${detail.item.title} ${episode.name}');
        _toast('已加入下载任务');
      } else {
        _toast('该集暂不支持下载');
      }
    } catch (e) {
      _toast('添加下载失败：${_friendlyError(e)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final item = _detail?.item ?? widget.initial;
    final favorite = app.isFavorite(item.sourceId, item.id);

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            expandedHeight: 300,
            backgroundColor: AppColors.bg,
            surfaceTintColor: Colors.transparent,
            leading: Padding(
              padding: const EdgeInsets.all(8),
              child: Material(
                color: Colors.black.withValues(alpha: 0.42),
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: '返回',
                  icon: const Icon(Icons.arrow_back, size: 20),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
            flexibleSpace: FlexibleSpaceBar(
              collapseMode: CollapseMode.parallax,
              background: Stack(
                fit: StackFit.expand,
                children: [
                  NetworkPoster(url: item.poster),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x66000000),
                          Colors.transparent,
                          AppColors.bg,
                        ],
                        stops: [0, 0.4, 1],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: _buildContent(app, item, favorite),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(AppState app, VideoItem item, bool favorite) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 64),
        child: Center(child: CircularProgressIndicator(color: AppColors.accent)),
      );
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
        child: EmptyState(
          icon: Icons.error_outline,
          title: '详情加载失败',
          subtitle: _error,
          action: FilledButton(
            onPressed: _load,
            child: const Text('重试'),
          ),
        ),
      );
    }

    final detail = _detail;
    if (detail == null) return const SizedBox.shrink();
    final playSources = detail.playSources;
    if (playSources.isEmpty) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 40),
        child: EmptyState(
          icon: Icons.videocam_off_outlined,
          title: '暂无可播放线路',
        ),
      );
    }
    final safePlayIndex = _playSourceIndex.clamp(0, playSources.length - 1);
    final episodes = playSources[safePlayIndex].episodes;
    final safeEpIndex = _episodeIndex.clamp(0, episodes.length - 1);
    final desc = item.description;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    item.title,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      height: 1.25,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: favorite ? '取消收藏' : '收藏',
                onPressed: () => _toggleFavorite(app, item),
                icon: Icon(
                  favorite ? Icons.favorite : Icons.favorite_border,
                  color: favorite ? AppColors.danger : Colors.white70,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (item.score != null && item.score!.isNotEmpty)
                _InfoChip(label: '评分 ${item.score!}', highlighted: true),
              if (item.year != null && item.year!.isNotEmpty)
                _InfoChip(label: item.year!),
              if (item.area != null && item.area!.isNotEmpty)
                _InfoChip(label: item.area!),
              if (item.typeName != null && item.typeName!.isNotEmpty)
                _InfoChip(label: item.typeName!),
              if (item.remarks != null && item.remarks!.isNotEmpty)
                _InfoChip(label: item.remarks!),
              if (item.sourceName.isNotEmpty)
                _InfoChip(label: '片源：${item.sourceName}'),
            ],
          ),
          if (item.director != null && item.director!.isNotEmpty) ...[
            const SizedBox(height: 10),
            _CreditsLine(label: '导演', value: item.director!),
          ],
          if (item.actor != null && item.actor!.isNotEmpty) ...[
            const SizedBox(height: 4),
            _CreditsLine(label: '主演', value: item.actor!),
          ],
          if (desc != null && desc.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              desc,
              maxLines: _descExpanded ? null : 3,
              overflow: _descExpanded ? null : TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13.5,
                height: 1.55,
                color: AppColors.textSecondary,
              ),
            ),
            if (desc.length > 60)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _descExpanded = !_descExpanded),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _descExpanded ? '收起' : '展开全部',
                        style: const TextStyle(
                          color: AppColors.accent,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Icon(
                        _descExpanded ? Icons.expand_less : Icons.expand_more,
                        size: 16,
                        color: AppColors.accent,
                      ),
                    ],
                  ),
                ),
              ),
          ],
          const SizedBox(height: 12),
          if (playSources.length > 1) ...[
            const _BlockTitle('播放线路'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < playSources.length; i++)
                  SelectablePill(
                    label: playSources[i].name,
                    selected: i == safePlayIndex,
                    onTap: () => setState(() {
                      _playSourceIndex = i;
                      _episodeIndex = 0;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          _BlockTitle(
            episodes.length > 1 ? '选集（共 ${episodes.length} 集）' : '选集',
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < episodes.length; i++)
                SelectablePill(
                  label: episodes[i].name,
                  selected: i == safeEpIndex,
                  onTap: () => setState(() => _episodeIndex = i),
                ),
            ],
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _play(app),
                    icon: const Icon(Icons.play_arrow_rounded, size: 24),
                    label: Text(
                      '立即播放 · ${episodes[safeEpIndex].name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 50,
                  height: 50,
                  child: Tooltip(
                    message: '下载当前集',
                    child: OutlinedButton(
                      onPressed: _downloadCurrentEpisode,
                      child: const Icon(Icons.download_outlined, size: 22),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.label, this.highlighted = false});

  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: highlighted
            ? AppColors.accent.withValues(alpha: 0.16)
            : AppColors.surfaceHigh,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
          color: highlighted ? AppColors.accent : Colors.white70,
        ),
      ),
    );
  }
}

class _BlockTitle extends StatelessWidget {
  const _BlockTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: Colors.white,
      ),
    );
  }
}

class _CreditsLine extends StatelessWidget {
  const _CreditsLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Text(
      '$label：$value',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 12.5,
        height: 1.4,
        color: AppColors.textSecondary,
      ),
    );
  }
}
