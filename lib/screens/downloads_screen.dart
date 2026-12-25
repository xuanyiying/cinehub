import 'dart:async';

import 'package:flutter/material.dart';

import '../models/source_config.dart';
import '../models/video.dart';
import '../services/hls_download_service.dart';
import '../services/torrent_stream_service.dart';
import '../theme/app_theme.dart';
import '../widgets/empty_state.dart';
import 'player_screen.dart';

class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  final TorrentStreamService _service = TorrentStreamService.instance;
  final HlsDownloadService _hls = HlsDownloadService.instance;

  StreamSubscription<List<TorrentTaskInfo>>? _sub;
  StreamSubscription<List<HlsTaskInfo>>? _hlsSub;
  List<TorrentTaskInfo> _tasks = const [];
  List<HlsTaskInfo> _hlsTasks = const [];
  String _saveDir = '';
  String _hlsSaveDir = '';
  bool _loading = true;
  String? _loadError;
  bool _torrentSupported = true;
  bool _hlsSupported = true;

  bool get _supported => _torrentSupported || _hlsSupported;

  @override
  void initState() {
    super.initState();
    _torrentSupported = _service.isSupported;
    _hlsSupported = _hls.isSupported;
    if (!_supported) {
      _loading = false;
      return;
    }
    _sub = _service.taskUpdates.listen((tasks) {
      if (mounted) setState(() => _tasks = tasks);
    });
    _hlsSub = _hls.taskUpdates.listen((tasks) {
      if (mounted) setState(() => _hlsTasks = tasks);
    });
    _init();
  }

  Future<void> _init() async {
    try {
      final futures = <Future<void>>[
        if (_torrentSupported)
          _service.getSaveDir().then((dir) => _saveDir = dir),
        if (_torrentSupported)
          _service.loadTasks().then((tasks) => _tasks = tasks),
        if (_hlsSupported)
          _hls.getSaveDir().then((dir) => _hlsSaveDir = dir),
        if (_hlsSupported)
          _hls.loadTasks().then((tasks) => _hlsTasks = tasks),
      ];
      await futures.wait;
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = _friendlyError(e);
      });
    }
  }

  Future<void> _reload() async {
    try {
      final futures = <Future<void>>[
        if (_torrentSupported)
          _service.getSaveDir().then((dir) => _saveDir = dir),
        if (_torrentSupported)
          _service.loadTasks().then((tasks) => _tasks = tasks),
        if (_hlsSupported)
          _hls.getSaveDir().then((dir) => _hlsSaveDir = dir),
        if (_hlsSupported)
          _hls.loadTasks().then((tasks) => _hlsTasks = tasks),
      ];
      await futures.wait;
      if (mounted) setState(() {});
    } catch (_) {}
  }

  @override
  void dispose() {
    _sub?.cancel();
    _hlsSub?.cancel();
    super.dispose();
  }

  String _friendlyError(Object error) {
    return error
        .toString()
        .replaceFirst(RegExp(r'^[A-Za-z]+Exception:\s*'), '')
        .replaceFirst(RegExp(r'^Unsupported operation:\s*'), '')
        .trim();
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB', 'TB'];
    var value = bytes / 1024;
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    final digits = value >= 100 ? 0 : 1;
    return '${value.toStringAsFixed(digits)} ${units[unit]}';
  }

  // ---------- 添加任务 ----------

  Future<void> _showAddDialog() async {
    final ctrl = TextEditingController();
    String? error;
    var submitting = false;

    final added = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> submit() async {
              final source = ctrl.text.trim();
              if (source.isEmpty) {
                setDialogState(
                  () => error = '请输入磁力链接、.torrent 地址或视频链接',
                );
                return;
              }
              final isTorrent = TorrentStreamService.isTorrentSource(source);
              final isVideo =
                  _hlsSupported && HlsDownloadService.isOnlineVideoUrl(source);
              if (!isTorrent && !isVideo) {
                setDialogState(
                  () => error =
                      '仅支持 magnet: 磁力链接、.torrent 地址或 m3u8/视频文件直链',
                );
                return;
              }
              setDialogState(() {
                submitting = true;
                error = null;
              });
              try {
                if (isTorrent) {
                  await _service.addTask(source);
                } else {
                  await _hls.addTask(source, title: '');
                }
                if (ctx.mounted) Navigator.of(ctx).pop(true);
              } catch (e) {
                if (ctx.mounted) {
                  setDialogState(() {
                    submitting = false;
                    error = _friendlyError(e);
                  });
                }
              }
            }

            return AlertDialog(
              backgroundColor: AppColors.surface,
              title: const Text('添加下载任务', style: TextStyle(fontSize: 17)),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '支持 magnet: 磁力链接、.torrent 地址、m3u8 播放地址或视频文件直链',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: ctrl,
                      autofocus: true,
                      minLines: 1,
                      maxLines: 3,
                      style: const TextStyle(fontSize: 13.5),
                      decoration: InputDecoration(
                        hintText: 'magnet:?xt=urn:btih:... 或 https://.../index.m3u8',
                        hintStyle: const TextStyle(fontSize: 12.5),
                        errorText: error,
                        errorMaxLines: 2,
                      ),
                      onSubmitted: (_) {
                        if (!submitting) submit();
                      },
                    ),
                    if (submitting) ...[
                      const SizedBox(height: 12),
                      const Row(
                        children: [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.accent,
                            ),
                          ),
                          SizedBox(width: 8),
                          Text(
                            '正在创建任务…',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: submitting
                      ? null
                      : () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: submitting ? null : submit,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accentFill,
                    foregroundColor: AppColors.onAccent,
                  ),
                  child: const Text('添加'),
                ),
              ],
            );
          },
        );
      },
    );
    if (added == true) {
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已添加下载任务')),
      );
    }
  }

  // ---------- 保存目录 ----------

  Future<void> _showSaveDirDialog({
    required String title,
    required String current,
    required Future<void> Function(String path) onSave,
  }) async {
    final ctrl = TextEditingController(text: current);
    String? error;
    var saving = false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> save() async {
              setDialogState(() {
                saving = true;
                error = null;
              });
              try {
                await onSave(ctrl.text.trim());
                if (ctx.mounted) Navigator.of(ctx).pop(true);
              } catch (e) {
                if (ctx.mounted) {
                  setDialogState(() {
                    saving = false;
                    error = _friendlyError(e);
                  });
                }
              }
            }

            return AlertDialog(
              backgroundColor: AppColors.surface,
              title: Text(title, style: const TextStyle(fontSize: 17)),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '新添加的任务将保存到此目录，已有任务不受影响',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: ctrl,
                      style: const TextStyle(fontSize: 13.5),
                      decoration: InputDecoration(
                        hintText: '/path/to/downloads',
                        hintStyle: const TextStyle(fontSize: 12.5),
                        errorText: error,
                        errorMaxLines: 3,
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving
                      ? null
                      : () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: saving ? null : save,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accentFill,
                    foregroundColor: AppColors.onAccent,
                  ),
                  child: const Text('保存'),
                ),
              ],
            );
          },
        );
      },
    );
    if (saved == true) {
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('保存目录已更新')),
      );
    }
  }

  // ---------- 种子任务操作 ----------

  Future<void> _retryTorrentTask(TorrentTaskInfo task) async {
    try {
      await _service.retryTask(task.id);
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已重新连接种子任务')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('重试失败：${_friendlyError(e)}')),
      );
    }
  }

  Future<void> _togglePause(TorrentTaskInfo task) async {
    try {
      if (task.isPaused) {
        await _service.resumeTask(task.id);
      } else {
        await _service.pauseTask(task.id);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('操作失败：${_friendlyError(e)}')),
      );
    }
  }

  Future<void> _confirmDelete({
    required String title,
    required Future<void> Function(bool deleteFiles) onDelete,
  }) async {
    var deleteFiles = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: AppColors.surface,
              title: const Text('删除任务', style: TextStyle(fontSize: 17)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '确定删除「$title」吗？',
                    style: const TextStyle(fontSize: 13.5, height: 1.5),
                  ),
                  const SizedBox(height: 6),
                  CheckboxListTile(
                    value: deleteFiles,
                    onChanged: (value) {
                      setDialogState(() => deleteFiles = value ?? false);
                    },
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text(
                      '同时删除已下载的文件',
                      style: TextStyle(fontSize: 13),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.danger,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('删除'),
                ),
              ],
            );
          },
        );
      },
    );
    if (confirmed != true) return;
    try {
      await onDelete(deleteFiles);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('任务已删除')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('删除失败：${_friendlyError(e)}')),
      );
    }
  }

  // ---------- 视频任务操作 ----------

  Future<void> _toggleHlsPause(HlsTaskInfo task) async {
    try {
      if (task.isPaused) {
        await _hls.resumeTask(task.id);
      } else {
        await _hls.pauseTask(task.id);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('操作失败：${_friendlyError(e)}')),
      );
    }
  }

  // ---------- 播放 ----------

  Future<void> _pushPlayer(VideoDetail detail, String sourceId,
      String sourceName) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(
          source: SourceConfig(
            id: sourceId,
            name: sourceName,
            type: SourceType.cms,
            apiBase: '',
          ),
          detail: detail,
          initialPlaySourceIndex: 0,
          initialEpisodeIndex: 0,
        ),
      ),
    );
  }

  Future<void> _playTorrentTask(TorrentTaskInfo task) async {
    var dialogOpen = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        backgroundColor: AppColors.surface,
        content: Row(
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: AppColors.accent,
              ),
            ),
            SizedBox(width: 14),
            Expanded(
              child: Text('正在准备播放…', style: TextStyle(fontSize: 14)),
            ),
          ],
        ),
      ),
    );

    void dismissLoading() {
      if (dialogOpen && mounted) {
        dialogOpen = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
    }

    try {
      final handle = await _service.openTask(task.id);
      dismissLoading();
      if (!mounted) return;
      final detail = VideoDetail(
        item: VideoItem(
          id: 'torrent:${task.id}',
          sourceId: 'torrent',
          sourceName: '种子下载',
          title: handle.title,
        ),
        playSources: [
          PlaySource(
            name: '本地种子流',
            episodes: [
              Episode(name: '在线播放', url: handle.url),
            ],
          ),
        ],
      );
      await _pushPlayer(detail, 'torrent', '本地种子流');
    } catch (e) {
      dismissLoading();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法播放：${_friendlyError(e)}')),
      );
    }
  }

  Future<void> _playHlsTask(HlsTaskInfo task) async {
    var dialogOpen = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        backgroundColor: AppColors.surface,
        content: Row(
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: AppColors.accent,
              ),
            ),
            SizedBox(width: 14),
            Expanded(
              child: Text('正在准备播放…', style: TextStyle(fontSize: 14)),
            ),
          ],
        ),
      ),
    );

    void dismissLoading() {
      if (dialogOpen && mounted) {
        dialogOpen = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
    }

    try {
      final path = await _hls.playbackPath(task.id);
      dismissLoading();
      if (!mounted) return;
      final detail = VideoDetail(
        item: VideoItem(
          id: 'hls:${task.id}',
          sourceId: 'video-download',
          sourceName: '视频下载',
          title: task.title,
        ),
        playSources: [
          PlaySource(
            name: '本地文件',
            episodes: [
              Episode(name: '本地播放', url: path),
            ],
          ),
        ],
      );
      await _pushPlayer(detail, 'video-download', '视频下载');
    } catch (e) {
      dismissLoading();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法播放：${_friendlyError(e)}')),
      );
    }
  }

  // ---------- 卡片构建 ----------

  Widget _buildSaveDirCard({
    required String label,
    required String dir,
    required VoidCallback onChange,
  }) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(Icons.folder_outlined, color: AppColors.accent, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  dir,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, color: Colors.white),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onChange,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              foregroundColor: AppColors.accent,
            ),
            child: const Text('更改', style: TextStyle(fontSize: 12.5)),
          ),
        ],
      ),
    );
  }

  Widget _buildTaskCard({
    required String title,
    required String stateLabel,
    required bool hasError,
    required bool isComplete,
    required double progress,
    required String detailLine,
    required VoidCallback onPlay,
    required VoidCallback onDelete,
    VoidCallback? onPauseToggle,
    VoidCallback? onRetry,
    bool isPaused = false,
    IconData stateIcon = Icons.video_file_outlined,
  }) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 4),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    isComplete
                        ? Icons.check_circle_outline
                        : stateIcon,
                    color: AppColors.accent,
                    size: 23,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        stateLabel,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: hasError
                              ? AppColors.danger
                              : AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: isComplete ? 1 : (progress > 0 ? progress : null),
                minHeight: 5,
                backgroundColor: Colors.white12,
                color: isComplete ? Colors.greenAccent : AppColors.accent,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Text(
              detailLine,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          Row(
            children: [
              FilledButton.icon(
                onPressed: onPlay,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.accentFill,
                  foregroundColor: AppColors.onAccent,
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('播放'),
              ),
              const Spacer(),
              if (onRetry != null)
                IconButton(
                  tooltip: '重新连接',
                  onPressed: onRetry,
                  icon: const Icon(
                    Icons.refresh,
                    size: 21,
                    color: Colors.white70,
                  ),
                ),
              if (onPauseToggle != null)
                IconButton(
                  tooltip: isPaused ? '继续' : '暂停',
                  onPressed: onPauseToggle,
                  icon: Icon(
                    isPaused
                        ? Icons.play_circle_outline
                        : Icons.pause_circle_outline,
                    size: 22,
                    color: isPaused ? AppColors.accent : Colors.white70,
                  ),
                ),
              IconButton(
                tooltip: '删除任务',
                onPressed: onDelete,
                icon: const Icon(
                  Icons.delete_outline,
                  size: 22,
                  color: Colors.white60,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTorrentCard(TorrentTaskInfo task) {
    final hasError = task.state == 'error' && task.error != null;
    final percent = (task.progress * 100).clamp(0, 100).toStringAsFixed(0);
    final pausable = !task.isPaused && !task.isComplete;

    String stateLabel;
    if (hasError) {
      stateLabel = '出错：${task.error}';
    } else if (task.isComplete) {
      stateLabel = task.isPaused ? '已完成 · 已暂停' : '已完成';
    } else if (task.isPaused) {
      stateLabel = '已暂停';
    } else {
      switch (task.state) {
        case 'fetchingMetadata':
          stateLabel = '正在获取种子信息…';
          break;
        case 'downloading':
          stateLabel = '下载中';
          break;
        case 'completed':
          stateLabel = '已完成';
          break;
        case 'paused':
          stateLabel = '已暂停';
          break;
        case 'closed':
          stateLabel = '已关闭';
          break;
        case 'error':
          stateLabel = '出错';
          break;
        default:
          stateLabel = task.state;
      }
    }

    String detailLine;
    if (hasError) {
      detailLine = task.error!;
    } else if (!task.metadataReady) {
      detailLine = task.peerCount > 0
          ? '正在连接节点并获取种子信息 · ${task.peerCount} 个节点'
          : '正在连接节点并获取种子信息…';
    } else {
      final parts = <String>[
        '$percent%',
        '${_formatBytes(task.downloadedBytes)} / ${_formatBytes(task.totalBytes)}',
      ];
      if (!task.isPaused && task.downloadSpeed > 0) {
        parts.add('↓ ${_formatBytes(task.downloadSpeed.round())}/s');
      }
      if (task.isComplete) {
        if (task.fileCount != null) parts.add('${task.fileCount} 个文件');
      } else {
        parts.add('${task.peerCount} 个节点');
      }
      detailLine = parts.join(' · ');
    }

    return _buildTaskCard(
      title: task.title,
      stateLabel: stateLabel,
      hasError: hasError,
      isComplete: task.isComplete,
      progress: task.metadataReady ? task.progress : 0,
      detailLine: detailLine,
      onPlay: () => _playTorrentTask(task),
      onDelete: () => _confirmDelete(
        title: task.title,
        onDelete: (deleteFiles) =>
            _service.removeTask(task.id, deleteFiles: deleteFiles),
      ),
      onPauseToggle: (pausable || task.isPaused)
          ? () => _togglePause(task)
          : null,
      onRetry: () => _retryTorrentTask(task),
      isPaused: task.isPaused,
      stateIcon: Icons.movie_outlined,
    );
  }

  Widget _buildHlsCard(HlsTaskInfo task) {
    final hasError = task.state == 'error' && task.error != null;
    final percent = (task.progress * 100).clamp(0, 100).toStringAsFixed(0);

    String stateLabel;
    if (hasError) {
      stateLabel = '出错：${task.error}';
    } else if (task.isComplete) {
      stateLabel = '已完成';
    } else if (task.isPaused) {
      stateLabel = '已暂停';
    } else if (task.isHls && task.segmentsTotal == 0) {
      stateLabel = '正在解析视频地址…';
    } else {
      stateLabel = '下载中';
    }

    String detailLine;
    if (hasError) {
      detailLine = task.error!;
    } else if (task.isComplete) {
      detailLine = task.isHls && task.segmentsTotal > 0
          ? '共 ${task.segmentsTotal} 个分片 · ${_formatBytes(task.downloadedBytes)}'
          : _formatBytes(task.downloadedBytes);
    } else if (task.isHls) {
      detailLine = task.segmentsTotal > 0
          ? '$percent% · ${task.segmentsDone}/${task.segmentsTotal} 个分片 · ${_formatBytes(task.downloadedBytes)}'
          : '正在解析视频地址…';
    } else {
      final parts = <String>['$percent%'];
      if (task.totalBytes != null && task.totalBytes! > 0) {
        parts.add(
          '${_formatBytes(task.downloadedBytes)} / ${_formatBytes(task.totalBytes!)}',
        );
      } else {
        parts.add(_formatBytes(task.downloadedBytes));
      }
      if (task.downloadSpeed > 0) {
        parts.add('↓ ${_formatBytes(task.downloadSpeed.round())}/s');
      }
      detailLine = parts.join(' · ');
    }

    return _buildTaskCard(
      title: task.title,
      stateLabel: stateLabel,
      hasError: hasError,
      isComplete: task.isComplete,
      progress: task.progress,
      detailLine: detailLine,
      onPlay: () => _playHlsTask(task),
      onDelete: () => _confirmDelete(
        title: task.title,
        onDelete: (deleteFiles) =>
            _hls.removeTask(task.id, deleteFiles: deleteFiles),
      ),
      onPauseToggle: (!task.isPaused && !task.isComplete) || task.isPaused
          ? () => _toggleHlsPause(task)
          : null,
      isPaused: task.isPaused,
      stateIcon: Icons.cloud_download_outlined,
    );
  }

  Widget _buildSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }

  Widget _buildUnsupported() {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      children: const [
        EmptyState(
          icon: Icons.cloud_off_outlined,
          title: '当前平台不支持下载',
          subtitle: '浏览器无法运行本地下载引擎，请使用桌面端或移动端（Android / iOS / Windows / macOS / Linux）',
        ),
      ],
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.white54, size: 44),
              const SizedBox(height: 12),
              Text(
                _loadError!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _init,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.accentFill,
                  foregroundColor: AppColors.onAccent,
                ),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          if (_torrentSupported)
            _buildSaveDirCard(
              label: '种子保存目录',
              dir: _saveDir,
              onChange: () => _showSaveDirDialog(
                title: '种子保存目录',
                current: _saveDir,
                onSave: (path) => _service.setSaveDir(path),
              ),
            ),
          if (_hlsSupported)
            _buildSaveDirCard(
              label: '视频保存目录',
              dir: _hlsSaveDir,
              onChange: () => _showSaveDirDialog(
                title: '视频保存目录',
                current: _hlsSaveDir,
                onSave: (path) => _hls.setSaveDir(path),
              ),
            ),
          if (_torrentSupported) ...[
            _buildSectionTitle('种子任务'),
            if (_tasks.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: EmptyState(
                  icon: Icons.download_outlined,
                  title: '还没有种子任务',
                  subtitle: '点击右上角 + 添加磁力链接或 .torrent 地址\n播放磁力资源时也会自动登记到这里',
                ),
              )
            else
              ..._tasks.map(_buildTorrentCard),
          ],
          if (_hlsSupported) ...[
            _buildSectionTitle('视频任务'),
            if (_hlsTasks.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: EmptyState(
                  icon: Icons.download_outlined,
                  title: '还没有视频任务',
                  subtitle: '在详情页点击下载按钮，或点击右上角 +\n添加 m3u8 播放地址 / 视频文件直链',
                ),
              )
            else
              ..._hlsTasks.map(_buildHlsCard),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('下载管理'),
        actions: [
          if (_supported)
            IconButton(
              tooltip: '添加下载',
              onPressed: _showAddDialog,
              icon: const Icon(Icons.add),
            ),
        ],
      ),
      body: _supported ? _buildBody() : _buildUnsupported(),
    );
  }
}
