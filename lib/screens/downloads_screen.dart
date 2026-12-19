import 'dart:async';

import 'package:flutter/material.dart';

import '../models/source_config.dart';
import '../models/video.dart';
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

  StreamSubscription<List<TorrentTaskInfo>>? _sub;
  List<TorrentTaskInfo> _tasks = const [];
  String _saveDir = '';
  bool _loading = true;
  String? _loadError;
  bool _supported = true;

  @override
  void initState() {
    super.initState();
    _supported = _service.isSupported;
    if (!_supported) {
      _loading = false;
      return;
    }
    _sub = _service.taskUpdates.listen((tasks) {
      if (mounted) setState(() => _tasks = tasks);
    });
    _init();
  }

  Future<void> _init() async {
    try {
      final dir = await _service.getSaveDir();
      final tasks = await _service.loadTasks();
      if (!mounted) return;
      setState(() {
        _saveDir = dir;
        _tasks = tasks;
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
      final dir = await _service.getSaveDir();
      final tasks = await _service.loadTasks();
      if (!mounted) return;
      setState(() {
        _saveDir = dir;
        _tasks = tasks;
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _sub?.cancel();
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

  String _stateLabel(TorrentTaskInfo task) {
    if (task.error != null && task.state == 'error') {
      return '出错：${task.error}';
    }
    if (task.isComplete) return task.isPaused ? '已完成 · 已暂停' : '已完成';
    if (task.isPaused) return '已暂停';
    switch (task.state) {
      case 'fetchingMetadata':
        return '正在获取种子信息…';
      case 'downloading':
        return '下载中';
      case 'completed':
        return '已完成';
      case 'paused':
        return '已暂停';
      case 'closed':
        return '已关闭';
      case 'error':
        return '出错';
    }
    return task.state;
  }

  String _detailLine(TorrentTaskInfo task, String percent) {
    if (task.state == 'error' && task.error != null) return task.error!;
    if (!task.metadataReady) {
      return task.peerCount > 0
          ? '正在连接节点并获取种子信息 · ${task.peerCount} 个节点'
          : '正在连接节点并获取种子信息…';
    }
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
    return parts.join(' · ');
  }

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
                setDialogState(() => error = '请输入磁力链接或 .torrent 地址');
                return;
              }
              if (!TorrentStreamService.isTorrentSource(source)) {
                setDialogState(
                  () => error = '仅支持 magnet: 磁力链接、.torrent 地址或本地 .torrent 文件路径',
                );
                return;
              }
              setDialogState(() {
                submitting = true;
                error = null;
              });
              try {
                await _service.addTask(source);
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
              title: const Text('添加种子任务', style: TextStyle(fontSize: 17)),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '支持 magnet: 磁力链接、http(s) .torrent 下载地址或本地 .torrent 文件路径',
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
                        hintText: 'magnet:?xt=urn:btih:... 或 https://.../a.torrent',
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
                  onPressed: submitting ? null : () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: submitting ? null : submit,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: const Color(0xFF1B1300),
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

  Future<void> _showSaveDirDialog() async {
    final ctrl = TextEditingController(text: _saveDir);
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
                await _service.setSaveDir(ctrl.text.trim());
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
              title: const Text('保存目录', style: TextStyle(fontSize: 17)),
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
                  onPressed: saving ? null : () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: saving ? null : save,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: const Color(0xFF1B1300),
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

  Future<void> _confirmDelete(TorrentTaskInfo task) async {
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
                    '确定删除「${task.title}」吗？',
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
                    backgroundColor: Colors.redAccent,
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
      await _service.removeTask(task.id, deleteFiles: deleteFiles);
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

  Future<void> _playTask(TorrentTaskInfo task) async {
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
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PlayerScreen(
            source: const SourceConfig(
              id: 'torrent',
              name: '本地种子流',
              type: SourceType.cms,
              apiBase: '',
            ),
            detail: detail,
            initialPlaySourceIndex: 0,
            initialEpisodeIndex: 0,
          ),
        ),
      );
    } catch (e) {
      dismissLoading();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法播放：${_friendlyError(e)}')),
      );
    }
  }

  Widget _buildSaveDirCard() {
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
                const Text(
                  '保存目录',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _saveDir,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, color: Colors.white),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: _showSaveDirDialog,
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

  Widget _buildTaskCard(TorrentTaskInfo task) {
    final hasError = task.state == 'error' && task.error != null;
    final percent = (task.progress * 100).clamp(0, 100).toStringAsFixed(0);
    final pausable = !task.isPaused && !task.isComplete;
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
                    task.isComplete
                        ? Icons.check_circle_outline
                        : Icons.video_file_outlined,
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
                        task.title,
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
                        _stateLabel(task),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: hasError
                              ? Colors.redAccent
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
                value: task.isComplete
                    ? 1
                    : (task.metadataReady ? task.progress : null),
                minHeight: 5,
                backgroundColor: Colors.white12,
                color: task.isComplete ? Colors.greenAccent : AppColors.accent,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Text(
              _detailLine(task, percent),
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
                onPressed: () => _playTask(task),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: const Color(0xFF1B1300),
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
              IconButton(
                tooltip: task.isPaused ? '继续' : '暂停',
                onPressed: (pausable || task.isPaused)
                    ? () => _togglePause(task)
                    : null,
                icon: Icon(
                  task.isPaused
                      ? Icons.play_circle_outline
                      : Icons.pause_circle_outline,
                  size: 22,
                  color: task.isPaused ? AppColors.accent : Colors.white70,
                ),
              ),
              IconButton(
                tooltip: '删除任务',
                onPressed: () => _confirmDelete(task),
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

  Widget _buildUnsupported() {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      children: const [
        EmptyState(
          icon: Icons.cloud_off_outlined,
          title: '当前平台不支持种子下载',
          subtitle: '浏览器无法运行本地种子引擎，请使用桌面端或移动端（Android / iOS / Windows / macOS / Linux）',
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
                  backgroundColor: AppColors.accent,
                  foregroundColor: const Color(0xFF1B1300),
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
          _buildSaveDirCard(),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 10, 16, 2),
            child: Text(
              '下载任务',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
          if (_tasks.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: EmptyState(
                icon: Icons.download_outlined,
                title: '还没有种子任务',
                subtitle: '点击右上角 + 添加磁力链接或 .torrent 地址\n播放种子资源时也会自动登记到这里',
              ),
            )
          else
            ..._tasks.map(_buildTaskCard),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('种子下载'),
        actions: [
          if (_supported)
            IconButton(
              tooltip: '保存目录',
              onPressed: _showSaveDirDialog,
              icon: const Icon(Icons.folder_outlined),
            ),
          if (_supported)
            IconButton(
              tooltip: '添加种子',
              onPressed: _showAddDialog,
              icon: const Icon(Icons.add),
            ),
        ],
      ),
      body: _supported ? _buildBody() : _buildUnsupported(),
    );
  }
}
