import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:torrent_engine/torrent_engine.dart';

import 'torrent_playback_types.dart';

const Set<String> _videoExtensions = {
  '.mp4',
  '.mkv',
  '.webm',
  '.avi',
  '.mov',
  '.m4v',
  '.ts',
  '.flv',
  '.wmv',
  '.mpg',
  '.mpeg',
  '.m2ts',
  '.rmvb',
};

const String _kTasks = 'cinehub.torrent_tasks.v1';
const String _kSaveDir = 'cinehub.torrent_save_dir.v1';

const bool torrentSupported = true;

class _TorrentTask {
  _TorrentTask({
    required this.source,
    required this.saveDir,
    required this.session,
    required this.addedAt,
    required this.title,
  });

  final String source;
  final String saveDir;
  final TorrentSession session;
  final int addedAt;
  String title;
  bool metadataHandled = false;
  int? fileIndex;
  TorrentSnapshot? lastSnapshot;
  StreamSubscription<TorrentSnapshot>? subscription;

  String get id => session.infoHashHex;
}

TorrentEngine? _engine;
String? _saveDirCache;
Future<void>? _initFuture;
final Map<String, _TorrentTask> _tasks = {};
final Map<String, Future<_TorrentTask>> _opening = {};
final Map<String, Map<String, dynamic>> _unrestored = {};
final StreamController<List<TorrentTaskInfo>> _taskUpdates =
    StreamController<List<TorrentTaskInfo>>.broadcast();

Future<SharedPreferences> _prefs() => SharedPreferences.getInstance();

TorrentEngine _getEngine() => _engine ??= TorrentEngine();

Future<String> _defaultSaveDir() async {
  try {
    final dir = await getApplicationSupportDirectory();
    return '${dir.path}${Platform.pathSeparator}downloads';
  } catch (_) {
    return '${Directory.systemTemp.path}${Platform.pathSeparator}cinehub_downloads';
  }
}

Future<String> _resolveSaveDir() async {
  if (_saveDirCache != null) return _saveDirCache!;
  try {
    final prefs = await _prefs();
    final saved = prefs.getString(_kSaveDir);
    if (saved != null && saved.trim().isNotEmpty) {
      _saveDirCache = saved.trim();
      return _saveDirCache!;
    }
  } catch (_) {}
  _saveDirCache = await _defaultSaveDir();
  return _saveDirCache!;
}

Future<void> _ensureInitialized() => _initFuture ??= _doInit();

Future<void> _doInit() async {
  await _resolveSaveDir();
  try {
    final prefs = await _prefs();
    final raw = prefs.getString(_kTasks);
    if (raw == null) return;
    final decoded = jsonDecode(raw);
    if (decoded is! List) return;
    final records = decoded
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    records.sort(
      (a, b) => ((b['addedAt'] as num?) ?? 0)
          .compareTo(((a['addedAt'] as num?) ?? 0)),
    );
    for (final record in records) {
      final source = record['source']?.toString().trim() ?? '';
      if (source.isEmpty) continue;
      _unrestored[source] = record;
      final saveDir = record['saveDir']?.toString().trim();
      final title = record['title']?.toString();
      final addedAt = (record['addedAt'] as num?)?.toInt();
      unawaited(
        _restoreTask(
          source,
          (saveDir != null && saveDir.isNotEmpty) ? saveDir : null,
          title,
          addedAt,
        ),
      );
    }
  } catch (_) {}
}

Future<void> _restoreTask(
  String source,
  String? saveDir,
  String? title,
  int? addedAt,
) async {
  try {
    final dir = saveDir ?? _saveDirCache ?? await _defaultSaveDir();
    for (final task in _tasks.values) {
      if (task.source == source) {
        _unrestored.remove(source);
        return;
      }
    }
    await _ensureTask(
      source,
      saveDir: dir,
      addedAt: addedAt,
      savedTitle: title,
      persist: false,
    );
    _unrestored.remove(source);
  } catch (_) {
    // 恢复失败（如网络不可用）时保留记录，下次启动重试
  }
}

Future<void> _persistTasks() async {
  try {
    final prefs = await _prefs();
    final records = <Map<String, dynamic>>[
      ..._tasks.values.map(
        (t) => {
          'source': t.source,
          'saveDir': t.saveDir,
          'title': t.title,
          'addedAt': t.addedAt,
        },
      ),
      ..._unrestored.values,
    ];
    await prefs.setString(_kTasks, jsonEncode(records));
  } catch (_) {}
}

List<TorrentTaskInfo> _listInfos() {
  final list = _tasks.values.toList()
    ..sort((a, b) => b.addedAt.compareTo(a.addedAt));
  return list.map(_infoOf).toList(growable: false);
}

void _emitTasks() {
  if (!_taskUpdates.isClosed) {
    _taskUpdates.add(_listInfos());
  }
}

String _deriveInitialTitle(String source, TorrentSession session) {
  final snapshotName = session.snapshot.name;
  if (snapshotName != null && snapshotName.trim().isNotEmpty) {
    return snapshotName.trim();
  }
  if (source.toLowerCase().startsWith('magnet:')) {
    return '磁力任务 ${session.infoHashHex.substring(0, 8)}';
  }
  final uri = Uri.tryParse(source);
  if (uri != null && uri.pathSegments.isNotEmpty) {
    final base = uri.pathSegments.last;
    if (base.isNotEmpty) {
      return base.toLowerCase().endsWith('.torrent')
          ? base.substring(0, base.length - 8)
          : base;
    }
  }
  final name = source.split(RegExp(r'[\\/]')).last;
  return name.isNotEmpty ? name : '种子任务';
}

void _handleMetadata(_TorrentTask task) {
  final meta = task.session.metadata;
  if (meta == null) return;
  if (meta.name.isNotEmpty) task.title = meta.name;
  if (task.metadataHandled) return;
  task.metadataHandled = true;
  try {
    final index = _pickPrimaryFileIndex(meta);
    task.fileIndex = index;
    task.session.prioritizeFile(index);
  } catch (_) {
    // 元数据异常时保持任务展示，不做流式优先
  }
}

Future<_TorrentTask> _ensureTask(
  String source, {
  required String saveDir,
  required bool persist,
  int? addedAt,
  String? savedTitle,
}) async {
  final key = source.trim();
  for (final task in _tasks.values) {
    if (!task.session.isClosed && task.source == key) return task;
  }
  final pending = _opening[key];
  if (pending != null) return pending;
  final future = _openTask(
    key,
    saveDir: saveDir,
    persist: persist,
    addedAt: addedAt,
    savedTitle: savedTitle,
  );
  _opening[key] = future;
  try {
    return await future;
  } finally {
    _opening.remove(key);
  }
}

Future<_TorrentTask> _openTask(
  String source, {
  required String saveDir,
  required bool persist,
  int? addedAt,
  String? savedTitle,
}) async {
  final session = await _getEngine().open(source, downloadRoot: saveDir);
  final id = session.infoHashHex;
  final existing = _tasks[id];
  if (existing != null && !existing.session.isClosed) {
    await session.close();
    return existing;
  }
  final title = (savedTitle != null && savedTitle.trim().isNotEmpty)
      ? savedTitle.trim()
      : _deriveInitialTitle(source, session);
  final task = _TorrentTask(
    source: source,
    saveDir: saveDir,
    session: session,
    addedAt: addedAt ?? DateTime.now().millisecondsSinceEpoch,
    title: title,
  );
  _tasks[id] = task;
  task.lastSnapshot = session.snapshot;
  _handleMetadata(task);
  task.subscription = session.updates.listen((snapshot) {
    task.lastSnapshot = snapshot;
    _handleMetadata(task);
    _emitTasks();
  });
  if (persist) await _persistTasks();
  _emitTasks();
  return task;
}

TorrentPlaybackStatus _statusOf(TorrentSnapshot snapshot) {
  return TorrentPlaybackStatus(
    state: snapshot.state.name,
    metadataReady: snapshot.metadataReady,
    progress: snapshot.progress,
    peerCount: snapshot.peerCount,
    isComplete: snapshot.isComplete,
    name: snapshot.name,
  );
}

TorrentTaskInfo _infoOf(_TorrentTask task) {
  final snapshot = task.lastSnapshot ?? task.session.snapshot;
  final meta = task.session.metadata;
  return TorrentTaskInfo(
    id: task.id,
    source: task.source,
    title: task.title,
    state: snapshot.state.name,
    metadataReady: snapshot.metadataReady,
    progress: snapshot.progress,
    downloadedBytes: snapshot.downloadedBytes,
    totalBytes: snapshot.totalBytes,
    downloadSpeed: snapshot.downloadSpeed,
    uploadSpeed: snapshot.uploadSpeed,
    peerCount: snapshot.peerCount,
    isComplete: snapshot.isComplete,
    isPaused: task.session.isPaused,
    saveDir: task.saveDir,
    fileCount: meta?.files.length,
    error: snapshot.error,
  );
}

int _pickPrimaryFileIndex(TorrentMetadata meta) {
  if (meta.files.isEmpty) {
    throw const TorrentException('种子中不包含任何文件');
  }
  int? bestVideo;
  for (var i = 0; i < meta.files.length; i++) {
    final file = meta.files[i];
    if (file.length <= 0) continue;
    if (_videoExtensions.contains(file.extension)) {
      if (bestVideo == null || file.length > meta.files[bestVideo].length) {
        bestVideo = i;
      }
    }
  }
  if (bestVideo != null) return bestVideo;
  var best = 0;
  for (var i = 1; i < meta.files.length; i++) {
    if (meta.files[i].length > meta.files[best].length) best = i;
  }
  return best;
}

String _taskDirectory(String saveDir, String hash) {
  final root = saveDir.replaceAll(RegExp(r'[\\/]+$'), '');
  return '$root${Platform.pathSeparator}cinehub_torrents'
      '${Platform.pathSeparator}$hash';
}

// ---------- 任务管理 API ----------

Future<List<TorrentTaskInfo>> loadTorrentTasks() async {
  await _ensureInitialized();
  return _listInfos();
}

Stream<List<TorrentTaskInfo>> get torrentTaskUpdates => _taskUpdates.stream;

Future<TorrentTaskInfo> addTorrentTask(String source) async {
  await _ensureInitialized();
  final trimmed = source.trim();
  if (trimmed.isEmpty) {
    throw const TorrentException('请输入磁力链接或 .torrent 地址');
  }
  if (!isTorrentSourceUrl(trimmed)) {
    throw const TorrentException(
      '仅支持 magnet: 磁力链接、.torrent 下载地址或本地 .torrent 文件路径',
    );
  }
  final saveDir = await getTorrentSaveDir();
  final task = await _ensureTask(trimmed, saveDir: saveDir, persist: true);
  return _infoOf(task);
}

Future<void> pauseTorrentTask(String id) async {
  await _ensureInitialized();
  final task = _tasks[id];
  if (task == null || task.session.isClosed) return;
  await task.session.pause();
  task.lastSnapshot = task.session.snapshot;
  _emitTasks();
}

Future<void> resumeTorrentTask(String id) async {
  await _ensureInitialized();
  final task = _tasks[id];
  if (task == null || task.session.isClosed) return;
  await task.session.resume();
  task.lastSnapshot = task.session.snapshot;
  _emitTasks();
}

Future<void> removeTorrentTask(String id, {bool deleteFiles = false}) async {
  await _ensureInitialized();
  final task = _tasks.remove(id);
  if (task == null) return;
  await task.subscription?.cancel();
  final saveDir = task.saveDir;
  await task.session.close();
  if (deleteFiles) {
    try {
      final dir = Directory(_taskDirectory(saveDir, id));
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }
  await _persistTasks();
  _emitTasks();
}

Future<void> retryTorrentTask(String id) async {
  await _ensureInitialized();
  final task = _tasks.remove(id);
  if (task == null) return;
  await task.subscription?.cancel();
  await task.session.close();
  try {
    await _ensureTask(
      task.source,
      saveDir: task.saveDir,
      addedAt: task.addedAt,
      savedTitle: task.title,
      persist: false,
    );
  } catch (e) {
    _unrestored[task.source] = {
      'source': task.source,
      'saveDir': task.saveDir,
      'title': task.title,
      'addedAt': task.addedAt,
    };
    await _persistTasks();
    throw TorrentException('重试失败：$e');
  }
  _emitTasks();
}

Future<TorrentPlaybackHandle> openTorrentTask(String id) async {
  await _ensureInitialized();
  final task = _tasks[id];
  if (task == null) throw const TorrentException('下载任务不存在或已被删除');
  final session = task.session;
  if (session.isClosed) throw const TorrentException('下载任务已关闭');
  final snapshot = session.snapshot;
  if (snapshot.state == TorrentState.error && snapshot.error != null) {
    throw TorrentException(snapshot.error!);
  }
  if (session.isPaused) await session.resume();
  if (session.metadata == null) {
    await session.waitForMetadata(const Duration(seconds: 45));
  }
  final meta = session.metadata;
  if (meta == null) {
    throw const TorrentException('尚未获取到种子信息，请稍后重试');
  }
  final index = task.fileIndex ?? _pickPrimaryFileIndex(meta);
  task.fileIndex = index;
  session.prioritizeFile(index);
  final uri = await session.streamUrl(index);
  return TorrentPlaybackHandle(
    url: uri.toString(),
    title: task.title,
    fileIndex: index,
    updates: session.updates.map(_statusOf),
  );
}

Future<String> getTorrentSaveDir() async {
  await _ensureInitialized();
  return _saveDirCache ?? await _defaultSaveDir();
}

Future<void> setTorrentSaveDir(String path) async {
  await _ensureInitialized();
  final trimmed = path.trim();
  if (trimmed.isEmpty) throw const TorrentException('保存目录不能为空');
  try {
    final dir = Directory(trimmed);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final probe = File('${dir.path}${Platform.pathSeparator}.cinehub_write_test');
    probe.writeAsStringSync('ok', flush: true);
    probe.deleteSync();
  } catch (e) {
    throw TorrentException('保存目录不可用：$e');
  }
  _saveDirCache = trimmed;
  try {
    final prefs = await _prefs();
    await prefs.setString(_kSaveDir, trimmed);
  } catch (_) {}
}

// ---------- 播放解析 API ----------

/// 解析种子资源并返回本地可播放的流地址（同时登记为下载任务）。
///
/// [source]：磁力链接、`.torrent` 文件路径或下载地址。
Future<TorrentPlaybackHandle> resolveTorrent(
  String source, {
  void Function(TorrentPlaybackStatus status)? onProgress,
}) async {
  await _ensureInitialized();
  final key = source.trim();
  if (key.isEmpty) throw const TorrentException('种子来源为空');
  final saveDir = await getTorrentSaveDir();
  final task = await _ensureTask(key, saveDir: saveDir, persist: true);
  final session = task.session;
  if (session.metadata == null) {
    final deadline = DateTime.now().add(const Duration(seconds: 120));
    while (session.metadata == null) {
      if (session.isClosed) {
        throw const TorrentException('种子会话已关闭');
      }
      final snapshot = session.snapshot;
      if (snapshot.state == TorrentState.error && snapshot.error != null) {
        throw TorrentException(snapshot.error!);
      }
      if (DateTime.now().isAfter(deadline)) {
        throw const TorrentException(
          '获取种子信息超时，请检查网络连接或该种子是否仍有做种节点；可在下载管理中点重试',
        );
      }
      onProgress?.call(_statusOf(snapshot));
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  }
  if (session.isPaused) await session.resume();
  final meta = session.metadata!;
  final index = task.fileIndex ?? _pickPrimaryFileIndex(meta);
  task.fileIndex = index;
  session.prioritizeFile(index);
  onProgress?.call(_statusOf(session.snapshot));
  final uri = await session.streamUrl(index);
  return TorrentPlaybackHandle(
    url: uri.toString(),
    title: task.title,
    fileIndex: index,
    updates: session.updates.map(_statusOf),
  );
}
