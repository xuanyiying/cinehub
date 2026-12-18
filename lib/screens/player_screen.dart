import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';

import '../models/source_config.dart';
import '../models/video.dart';
import '../services/torrent_stream_service.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/selectable_pill.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.source,
    required this.detail,
    required this.initialPlaySourceIndex,
    required this.initialEpisodeIndex,
  });

  final SourceConfig source;
  final VideoDetail detail;
  final int initialPlaySourceIndex;
  final int initialEpisodeIndex;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player;
  late final VideoController _controller;
  late final AppState _app;

  late int _playSourceIndex;
  late int _episodeIndex;

  int _resumeMs = 0;
  int _openSeq = 0;
  int _lastSaveAt = 0;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  String? _error;
  bool _buffering = true;
  String? _statusText;

  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<String>? _errorSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;
  StreamSubscription<TorrentPlaybackStatus>? _torrentSub;

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    final playSources = widget.detail.playSources;
    _playSourceIndex = playSources.isEmpty
        ? 0
        : widget.initialPlaySourceIndex.clamp(0, playSources.length - 1);
    final episodes = playSources.isEmpty
        ? const <Episode>[]
        : playSources[_playSourceIndex].episodes;
    _episodeIndex = episodes.isEmpty
        ? 0
        : widget.initialEpisodeIndex.clamp(0, episodes.length - 1);

    final history = _app.historyFor(widget.detail.item);
    if (history != null && playSources.isNotEmpty) {
      final sameEpisode = history.playSourceIndex == _playSourceIndex &&
          history.episodeIndex == _episodeIndex;
      if (sameEpisode &&
          history.positionMs > 5000 &&
          (history.durationMs <= 0 ||
              history.positionMs < history.durationMs - 10000)) {
        _resumeMs = history.positionMs;
      }
    }

    _player = Player();
    _controller = VideoController(_player);

    _bufferingSub = _player.stream.buffering.listen((value) {
      if (mounted) setState(() => _buffering = value);
    });
    _errorSub = _player.stream.error.listen((message) {
      if (mounted) setState(() => _error = message);
    });
    _positionSub = _player.stream.position.listen((position) {
      _position = position;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastSaveAt > 5000) {
        _lastSaveAt = now;
        _saveProgress();
      }
    });
    _durationSub = _player.stream.duration.listen((duration) {
      _duration = duration;
    });
    _completedSub = _player.stream.completed.listen((completed) {
      if (completed && mounted) _onCompleted();
    });

    WidgetsBinding.instance.addPostFrameCallback((_) => _openCurrent());
  }

  PlaySource? get _currentPlaySource {
    final playSources = widget.detail.playSources;
    if (playSources.isEmpty) return null;
    return playSources[_playSourceIndex.clamp(0, playSources.length - 1)];
  }

  Episode? get _currentEpisode {
    final ps = _currentPlaySource;
    if (ps == null || ps.episodes.isEmpty) return null;
    return ps.episodes[_episodeIndex.clamp(0, ps.episodes.length - 1)];
  }

  bool get _hasNextEpisode {
    final ps = _currentPlaySource;
    if (ps == null) return false;
    return _episodeIndex + 1 < ps.episodes.length;
  }

  Future<void> _openCurrent() async {
    final episode = _currentEpisode;
    if (episode == null) {
      if (mounted) setState(() => _error = '该视频暂无可播放的剧集');
      return;
    }
    final seq = ++_openSeq;
    await _torrentSub?.cancel();
    _torrentSub = null;
    setState(() {
      _error = null;
      _buffering = true;
      _position = Duration.zero;
      _duration = Duration.zero;
      _statusText = null;
    });
    try {
      var url = episode.url;
      if (TorrentStreamService.isTorrentSource(url)) {
        setState(() => _statusText = '正在解析种子…');
        final handle = await TorrentStreamService.instance.resolve(
          url,
          onProgress: (status) {
            if (!mounted || seq != _openSeq) return;
            setState(() => _statusText = _describeTorrentStatus(status));
          },
        );
        if (!mounted || seq != _openSeq) return;
        url = handle.url;
        setState(() {
          _statusText = '种子资源缓冲中…';
        });
        _torrentSub = handle.updates.listen((status) {
          if (!mounted || seq != _openSeq) return;
          final done = status.isComplete || status.progress >= 0.999;
          setState(
            () => _statusText = done ? null : _describeTorrentStatus(status),
          );
        });
      }
      await _player.open(Media(url), play: true);
      if (_resumeMs > 0) {
        final seekTo = _resumeMs;
        _resumeMs = 0;
        await Future<void>.delayed(const Duration(milliseconds: 350));
        if (!mounted || seq != _openSeq) return;
        await _player.seek(Duration(milliseconds: seekTo));
      }
    } catch (e) {
      if (mounted && seq == _openSeq) {
        setState(() {
          _error = e.toString();
          _statusText = null;
        });
      }
    }
  }

  String _describeTorrentStatus(TorrentPlaybackStatus status) {
    if (!status.metadataReady) {
      final peers = status.peerCount > 0 ? ' · ${status.peerCount} 个节点' : '';
      return '正在获取种子信息…$peers';
    }
    final percent = (status.progress * 100).clamp(0, 100).toStringAsFixed(0);
    return '种子资源缓冲中 $percent% · ${status.peerCount} 个节点';
  }

  Future<void> _saveProgress() async {
    final episode = _currentEpisode;
    if (episode == null) return;
    if (_position <= Duration.zero && _duration <= Duration.zero) return;
    await _app.recordHistory(
      video: widget.detail.item,
      playSourceIndex: _playSourceIndex,
      episodeIndex: _episodeIndex,
      episodeName: episode.name,
      positionMs: _position.inMilliseconds,
      durationMs: _duration.inMilliseconds,
    );
  }

  Future<void> _switchTo(int playSourceIndex, int episodeIndex) async {
    await _saveProgress();
    if (!mounted) return;
    setState(() {
      _playSourceIndex = playSourceIndex;
      _episodeIndex = episodeIndex;
      _resumeMs = 0;
    });
    await _openCurrent();
  }

  void _onCompleted() {
    if (_hasNextEpisode) {
      final next = _episodeIndex + 1;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('即将播放下一集'),
          duration: Duration(seconds: 1),
        ),
      );
      _switchTo(_playSourceIndex, next);
    }
  }

  void _showEpisodesSheet() {
    final playSources = widget.detail.playSources;
    final ps = _currentPlaySource;
    if (ps == null) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final sheetHeight = MediaQuery.of(ctx).size.height * 0.58;
        return SafeArea(
          child: SizedBox(
            height: sheetHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Text(
                    '选集',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
                if (playSources.length > 1)
                  SizedBox(
                    height: 38,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      children: [
                        for (var i = 0; i < playSources.length; i++)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: SelectablePill(
                              label: playSources[i].name,
                              selected: i == _playSourceIndex,
                              height: 36,
                              onTap: () {
                                Navigator.of(ctx).pop();
                                _switchTo(i, 0);
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 112,
                      mainAxisExtent: 38,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                    ),
                    itemCount: ps.episodes.length,
                    itemBuilder: (context, index) {
                      return SelectablePill(
                        label: ps.episodes[index].name,
                        selected: index == _episodeIndex,
                        height: 38,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _switchTo(_playSourceIndex, index);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _saveProgress();
    _openSeq++;
    _bufferingSub?.cancel();
    _completedSub?.cancel();
    _errorSub?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _torrentSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.detail.item;
    final ps = _currentPlaySource;
    final episode = _currentEpisode;
    final multipleEpisodes = ps != null && ps.episodes.length > 1;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Video(controller: _controller, fit: BoxFit.contain),
          if (_buffering && _error == null)
            IgnorePointer(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 40,
                      height: 40,
                      child: CircularProgressIndicator(
                        color: Colors.white70,
                        strokeWidth: 2.6,
                      ),
                    ),
                    if (_statusText != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _statusText!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (_error != null)
            ColoredBox(
              color: Colors.black.withValues(alpha: 0.72),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.error_outline,
                        color: Colors.white54,
                        size: 48,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        '播放失败',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        onPressed: _openCurrent,
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.accent,
                          foregroundColor: const Color(0xFF1B1300),
                        ),
                        icon: const Icon(Icons.refresh),
                        label: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xB3000000), Colors.transparent],
                ),
              ),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '返回',
                        icon: const Icon(Icons.arrow_back, color: Colors.white),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                            if (episode != null)
                              Text(
                                '${episode.name} · ${ps?.name ?? ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.white70,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (multipleEpisodes)
                        TextButton.icon(
                          onPressed: _showEpisodesSheet,
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          icon: const Icon(Icons.playlist_play, size: 22),
                          label: const Text('选集'),
                        ),
                      if (_hasNextEpisode)
                        IconButton(
                          tooltip: '下一集',
                          icon: const Icon(
                            Icons.skip_next_rounded,
                            color: Colors.white,
                          ),
                          onPressed: () =>
                              _switchTo(_playSourceIndex, _episodeIndex + 1),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
