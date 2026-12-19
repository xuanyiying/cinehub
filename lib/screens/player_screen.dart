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
  static const List<double> _speedOptions = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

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
  Timer? _errorDebounce;
  Duration _positionAtError = Duration.zero;

  double _rate = 1.0;
  bool _playing = false;
  bool _seeking = false;
  Duration _seekPreview = Duration.zero;

  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<bool>? _playingSub;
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
    _playingSub = _player.stream.playing.listen((value) {
      if (mounted) setState(() => _playing = value);
    });
    _errorSub = _player.stream.error.listen((message) {
      _scheduleError(message);
    });
    _positionSub = _player.stream.position.listen((position) {
      _position = position;
      if (_error != null && position > _positionAtError) {
        // 播放位置重新前进，说明 mpv 已自动恢复，清除误报的错误遮罩
        setState(() => _error = null);
      }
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

  // mpv 会把可自动恢复的网络抖动（如 tcp 超时后重连）也以 error 级日志发出，
  // 这里延迟确认：2 秒后若播放位置仍在前进则视为瞬时错误，不展示"播放失败"
  void _scheduleError(String message) {
    final seq = _openSeq;
    _positionAtError = _position;
    _errorDebounce?.cancel();
    _errorDebounce = Timer(const Duration(seconds: 2), () {
      if (!mounted || seq != _openSeq) return;
      if (_position > _positionAtError) return;
      setState(() => _error = message);
    });
  }

  Future<void> _openCurrent() async {
    final episode = _currentEpisode;
    if (episode == null) {
      if (mounted) setState(() => _error = '该视频暂无可播放的剧集');
      return;
    }
    final seq = ++_openSeq;
    _errorDebounce?.cancel();
    _positionAtError = Duration.zero;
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
        final streamUrl = await _prepareTorrent(url, seq);
        if (streamUrl == null || !mounted || seq != _openSeq) return;
        url = streamUrl;
      }
      await _player.open(Media(url), play: true);
      await _player.setRate(_rate);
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

  /// 磁力资源准备：已完成的任务直接本地播放；否则让用户选择
  /// 「边下边播」或「先下载后播放」。返回本地可播放地址；返回 null
  /// 表示用户取消（此时会关闭播放页）或已切换播放目标。
  Future<String?> _prepareTorrent(String url, int seq) async {
    final service = TorrentStreamService.instance;
    final source = url.trim();
    try {
      final tasks = await service.loadTasks();
      final completed = tasks
          .where((t) => t.source == source && t.isComplete)
          .toList();
      if (completed.isNotEmpty) {
        return await _finishTorrentPrepare(service, completed.first.id, seq);
      }
    } catch (_) {}

    final mode = await _showTorrentModeDialog();
    if (!mounted || seq != _openSeq) return null;
    if (mode == null) {
      Navigator.of(context).maybePop();
      return null;
    }
    if (mode == 'stream') {
      setState(() => _statusText = '正在解析种子…');
      final handle = await service.resolve(
        source,
        onProgress: (status) {
          if (!mounted || seq != _openSeq) return;
          setState(() => _statusText = _describeTorrentStatus(status));
        },
      );
      if (!mounted || seq != _openSeq) return null;
      _attachTorrentUpdates(handle, seq);
      return handle.url;
    }

    // 先下载后播放：加入任务并等待完成，避免流式播放卡顿
    final info = await service.addTask(source);
    if (info.isComplete) {
      return await _finishTorrentPrepare(service, info.id, seq);
    }
    while (true) {
      if (!mounted || seq != _openSeq) return null;
      await Future<void>.delayed(const Duration(milliseconds: 800));
      final tasks = await service.loadTasks();
      final current = tasks.where((t) => t.id == info.id).toList();
      if (current.isEmpty) {
        throw Exception('下载任务已被删除');
      }
      final task = current.first;
      if (task.state == 'error' && task.error != null) {
        throw Exception(task.error!);
      }
      if (task.isComplete) break;
      final percent = (task.progress * 100).clamp(0, 100).toStringAsFixed(0);
      if (mounted && seq == _openSeq) {
        setState(
          () => _statusText = '正在下载（$percent%）…完成后自动播放',
        );
      }
    }
    return await _finishTorrentPrepare(service, info.id, seq);
  }

  Future<String> _finishTorrentPrepare(
    TorrentStreamService service,
    String taskId,
    int seq,
  ) async {
    if (mounted && seq == _openSeq) {
      setState(() => _statusText = '正在准备播放…');
    }
    final handle = await service.openTask(taskId);
    if (!mounted || seq != _openSeq) return handle.url;
    _attachTorrentUpdates(handle, seq);
    return handle.url;
  }

  void _attachTorrentUpdates(TorrentPlaybackHandle handle, int seq) {
    _torrentSub = handle.updates.listen((status) {
      if (!mounted || seq != _openSeq) return;
      final done = status.isComplete || status.progress >= 0.999;
      setState(
        () => _statusText = done ? null : _describeTorrentStatus(status),
      );
    });
  }

  Future<String?> _showTorrentModeDialog() {
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text('选择播放方式', style: TextStyle(fontSize: 17)),
          content: const Text(
            '磁力资源支持边下边播，也可以先下载完成后再播放，避免播放卡顿。',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.5,
              color: AppColors.textSecondary,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(null),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop('download'),
              child: const Text('先下载后播放'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop('stream'),
              child: const Text('边下边播'),
            ),
          ],
        );
      },
    );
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

  Future<void> _seekTo(Duration position) async {
    var target = position;
    if (target < Duration.zero) target = Duration.zero;
    if (_duration > Duration.zero && target > _duration) target = _duration;
    if (!mounted) return;
    setState(() {
      _seeking = false;
      _position = target;
    });
    await _player.seek(target);
  }

  Future<void> _seekRelative(double seconds) {
    return _seekTo(
      _position + Duration(milliseconds: (seconds * 1000).round()),
    );
  }

  Future<void> _setRate(double rate) async {
    if (!mounted) return;
    setState(() => _rate = rate);
    await _player.setRate(rate);
  }

  void _showSpeedSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: Text(
                    '倍速播放',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final rate in _speedOptions)
                      SelectablePill(
                        label: '${rate}x',
                        selected: rate == _rate,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _setRate(rate);
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _formatDuration(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours;
    final m = two(d.inMinutes % 60);
    final s = two(d.inSeconds % 60);
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  double get _sliderMax {
    return _duration.inMilliseconds > 0
        ? _duration.inMilliseconds.toDouble()
        : 1.0;
  }

  double get _sliderValue {
    final pos = _seeking ? _seekPreview : _position;
    return pos.inMilliseconds.toDouble().clamp(0.0, _sliderMax);
  }

  @override
  void dispose() {
    _saveProgress();
    _openSeq++;
    _errorDebounce?.cancel();
    _bufferingSub?.cancel();
    _playingSub?.cancel();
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
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Color(0xB3000000), Colors.transparent],
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 16, 8, 2),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Text(
                            _formatDuration(_seeking ? _seekPreview : _position),
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Colors.white70,
                            ),
                          ),
                          Expanded(
                            child: Slider(
                              value: _sliderValue,
                              max: _sliderMax,
                              activeColor: AppColors.accent,
                              inactiveColor: Colors.white24,
                              onChanged: _duration > Duration.zero
                                  ? (v) => setState(() {
                                      _seeking = true;
                                      _seekPreview =
                                          Duration(milliseconds: v.round());
                                    })
                                  : null,
                              onChangeEnd: _duration > Duration.zero
                                  ? (v) => _seekTo(
                                      Duration(milliseconds: v.round()))
                                  : null,
                            ),
                          ),
                          Text(
                            _formatDuration(_duration),
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Colors.white70,
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          IconButton(
                            tooltip: _playing ? '暂停' : '播放',
                            iconSize: 30,
                            icon: Icon(
                              _playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: Colors.white,
                            ),
                            onPressed: () {
                              if (_playing) {
                                _player.pause();
                              } else {
                                _player.play();
                              }
                            },
                          ),
                          IconButton(
                            tooltip: '后退 30 秒',
                            icon: const Icon(
                              Icons.replay_30,
                              color: Colors.white,
                            ),
                            onPressed:
                                _duration > Duration.zero || _position > Duration.zero
                                    ? () => _seekRelative(-30)
                                    : null,
                          ),
                          IconButton(
                            tooltip: '快进 30 秒',
                            icon: const Icon(
                              Icons.forward_30,
                              color: Colors.white,
                            ),
                            onPressed:
                                _duration > Duration.zero || _position > Duration.zero
                                    ? () => _seekRelative(30)
                                    : null,
                          ),
                          const Spacer(),
                          TextButton.icon(
                            onPressed: _showSpeedSheet,
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            icon: const Icon(Icons.speed_rounded, size: 20),
                            label: Text(
                              '${_rate}x',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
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
