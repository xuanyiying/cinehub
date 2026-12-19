import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'hls_download_types.dart';

const bool hlsDownloadSupported = true;

const String _kTasks = 'cinehub.hls_tasks.v1';
const String _kSaveDir = 'cinehub.hls_save_dir.v1';
const int _segmentConcurrency = 3;
const int _maxRetriesPerSegment = 3;

http.Client _client = http.Client();

/// 测试时注入假 HTTP client。
void configureHlsHttpClient(http.Client client) {
  _client = client;
}

class _HlsTask {
  _HlsTask({
    required this.id,
    required this.url,
    required this.title,
    required this.isHls,
    required this.saveDir,
    required this.addedAt,
  });

  final String id;
  final String url;
  final String title;
  final bool isHls;
  final String saveDir;
  final int addedAt;

  String state = 'downloading';
  String? error;
  int segmentsTotal = 0;
  int segmentsDone = 0;
  int downloadedBytes = 0;
  int? totalBytes;
  double downloadSpeed = 0;
  String? playbackPath;
  bool paused = false;

  bool get isPaused => paused;

  /// 当前正在执行的下载 runner（用于避免重复并发跑批）。
  Future<void>? runnerFuture;

  int _speedAnchorBytes = 0;
  DateTime _speedAnchorAt = DateTime.now();
  DateTime _lastEmitAt = DateTime.now();
}

final Map<String, _HlsTask> _tasks = {};
final StreamController<List<HlsTaskInfo>> _taskUpdates =
    StreamController<List<HlsTaskInfo>>.broadcast();
String? _saveDirCache;
Future<void>? _initFuture;

Future<SharedPreferences> _prefs() => SharedPreferences.getInstance();

Future<String> _defaultSaveDir() async {
  try {
    final dir = await getApplicationSupportDirectory();
    return '${dir.path}${Platform.pathSeparator}cinehub_videos';
  } catch (_) {
    return '${Directory.systemTemp.path}${Platform.pathSeparator}cinehub_videos';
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
    for (final record in records) {
      final id = record['id']?.toString() ?? '';
      final url = record['url']?.toString() ?? '';
      if (id.isEmpty || url.isEmpty) continue;
      final task = _HlsTask(
        id: id,
        url: url,
        title: record['title']?.toString() ?? '在线视频',
        isHls: (record['isHls'] as bool?) ?? isHlsPlaylistUrl(url),
        saveDir: (record['saveDir']?.toString().isNotEmpty ?? false)
            ? record['saveDir'].toString()
            : _saveDirCache!,
        addedAt: (record['addedAt'] as num?)?.toInt() ?? 0,
      );
      task.playbackPath = record['playbackPath']?.toString();
      final savedState = record['state']?.toString() ?? 'downloading';
      if (savedState == 'completed') {
        final path = task.playbackPath;
        if (path != null && File(path).existsSync()) {
          task.state = 'completed';
        } else {
          unawaited(_runTask(task));
        }
      } else if (savedState == 'paused') {
        task.paused = true;
        task.state = 'paused';
      } else {
        unawaited(_runTask(task));
      }
      _tasks[id] = task;
    }
    _emit();
  } catch (_) {}
}

Future<void> _persistTasks() async {
  try {
    final prefs = await _prefs();
    final records = _tasks.values
        .map(
          (t) => {
            'id': t.id,
            'url': t.url,
            'title': t.title,
            'isHls': t.isHls,
            'saveDir': t.saveDir,
            'addedAt': t.addedAt,
            'state': t.state,
            'playbackPath': t.playbackPath,
          },
        )
        .toList();
    await prefs.setString(_kTasks, jsonEncode(records));
  } catch (_) {}
}

List<HlsTaskInfo> _listInfos() {
  final list = _tasks.values.toList()
    ..sort((a, b) => b.addedAt.compareTo(a.addedAt));
  return list.map(_infoOf).toList(growable: false);
}

void _emit() {
  if (!_taskUpdates.isClosed) {
    _taskUpdates.add(_listInfos());
  }
}

void _emitThrottled(_HlsTask task) {
  final now = DateTime.now();
  if (now.difference(task._lastEmitAt).inMilliseconds < 400) return;
  task._lastEmitAt = now;
  _updateSpeed(task);
  _emit();
}

void _updateSpeed(_HlsTask task) {
  final now = DateTime.now();
  final elapsedMs = now.difference(task._speedAnchorAt).inMilliseconds;
  if (elapsedMs <= 0) return;
  final delta = task.downloadedBytes - task._speedAnchorBytes;
  task.downloadSpeed = delta * 1000 / elapsedMs;
  task._speedAnchorBytes = task.downloadedBytes;
  task._speedAnchorAt = now;
}

HlsTaskInfo _infoOf(_HlsTask task) {
  double progress;
  if (task.state == 'completed') {
    progress = 1;
  } else if (task.isHls) {
    progress = task.segmentsTotal > 0
        ? (task.segmentsDone / task.segmentsTotal).clamp(0.0, 1.0)
        : 0;
  } else {
    progress = (task.totalBytes != null && task.totalBytes! > 0)
        ? (task.downloadedBytes / task.totalBytes!).clamp(0.0, 1.0)
        : 0;
  }
  return HlsTaskInfo(
    id: task.id,
    url: task.url,
    title: task.title,
    state: task.state,
    progress: progress,
    downloadedBytes: task.downloadedBytes,
    totalBytes: task.totalBytes,
    downloadSpeed: task.downloadSpeed,
    segmentsTotal: task.segmentsTotal,
    segmentsDone: task.segmentsDone,
    saveDir: task.saveDir,
    isHls: task.isHls,
    playbackPath: task.playbackPath,
    error: task.error,
  );
}

String _hashUrl(String url) {
  var h = 0xcbf29ce484222325;
  for (final c in url.codeUnits) {
    h ^= c & 0xff;
    h = (h * 0x100000001b3) & 0x7FFFFFFFFFFFFFFF;
  }
  return h.toRadixString(16).padLeft(16, '0');
}

String _deriveTitle(String url) {
  final uri = Uri.tryParse(url);
  final segments = uri?.pathSegments ?? const <String>[];
  for (final seg in segments.reversed) {
    if (seg.isNotEmpty) {
      final dot = seg.lastIndexOf('.');
      return dot > 0 ? seg.substring(0, dot) : seg;
    }
  }
  return '在线视频';
}

String _taskDirectory(String saveDir, String id) {
  final root = saveDir.replaceAll(RegExp(r'[\\/]+$'), '');
  return '$root${Platform.pathSeparator}cinehub_videos'
      '${Platform.pathSeparator}$id';
}

String _friendlyError(Object error) {
  return error
      .toString()
      .replaceFirst(RegExp(r'^[A-Za-z]+(Exception|Error):\s*'), '')
      .trim();
}

// ---------- 下载执行 ----------

Future<void> _runTask(_HlsTask task) async {
  if (task.state == 'completed') return;
  // 等待上一次 runner 结束后再开始，避免并发跑批重复计数
  final prev = task.runnerFuture;
  if (prev != null) {
    try {
      await prev;
    } catch (_) {}
    if (task.paused) {
      task.state = 'paused';
      _emit();
      return;
    }
  }
  final current = _executeTask(task);
  task.runnerFuture = current;
  try {
    await current;
  } finally {
    if (identical(task.runnerFuture, current)) {
      task.runnerFuture = null;
    }
  }
}

Future<void> _executeTask(_HlsTask task) async {
  if (task.state == 'completed') return;
  task.state = 'downloading';
  task.error = null;
  _emit();
  try {
    final dir = Directory(_taskDirectory(task.saveDir, task.id));
    await dir.create(recursive: true);
    if (task.isHls) {
      await _downloadHls(task, dir);
    } else {
      await _downloadFile(task, dir);
    }
    if (!task.paused && task.state == 'downloading') {
      task.state = 'completed';
    }
  } catch (e) {
    if (!task.paused) {
      task.state = 'error';
      task.error = _friendlyError(e);
    } else {
      task.state = 'paused';
    }
  }
  _updateSpeed(task);
  _emit();
  if (task.state == 'completed' || task.state == 'error') {
    await _persistTasks();
  }
}

class _ParsedPlaylist {
  _ParsedPlaylist({
    required this.segments,
    required this.durations,
    required this.targetDuration,
  });

  final List<Uri> segments;
  final List<double> durations;
  final int targetDuration;
}

Future<http.Response> _getPlaylist(String url) async {
  try {
    return await _client
        .get(Uri.parse(url))
        .timeout(const Duration(seconds: 30));
  } catch (e) {
    throw Exception('获取播放列表失败：${_friendlyError(e)}');
  }
}

Future<_ParsedPlaylist> _resolvePlaylist(String url) async {
  var current = url;
  for (var hop = 0; hop < 3; hop++) {
    final resp = await _getPlaylist(current);
    if (resp.statusCode != 200) {
      throw Exception('获取播放列表失败（HTTP ${resp.statusCode}）');
    }
    final body = utf8.decode(resp.bodyBytes, allowMalformed: true);
    if (!isMasterPlaylistText(body)) {
      return _parseMediaPlaylist(body, current);
    }
    final variant = _pickMasterVariant(body, current);
    if (variant == null) {
      throw Exception('播放列表中未找到可用的视频流');
    }
    current = variant;
  }
  throw Exception('播放列表重定向层数过多');
}

String? _pickMasterVariant(String body, String baseUrl) {
  final regex = RegExp(r'BANDWIDTH=(\d+)');
  String? best;
  var bestBandwidth = -1;
  final lines = body.split(RegExp(r'\r?\n'));
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
    final match = regex.firstMatch(line);
    final bandwidth = match != null ? int.tryParse(match.group(1)!) ?? 0 : 0;
    for (var j = i + 1; j < lines.length; j++) {
      final uriLine = lines[j].trim();
      if (uriLine.isEmpty) continue;
      if (uriLine.startsWith('#')) break;
      if (bandwidth > bestBandwidth) {
        bestBandwidth = bandwidth;
        best = Uri.parse(baseUrl).resolve(uriLine).toString();
      }
      break;
    }
  }
  return best;
}

_ParsedPlaylist _parseMediaPlaylist(String body, String baseUrl) {
  final segments = <Uri>[];
  final durations = <double>[];
  final lines = body.split(RegExp(r'\r?\n'));
  var pendingDuration = 0.0;
  var maxDuration = 0.0;
  for (final rawLine in lines) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXT-X-KEY')) {
      final match =
          RegExp(r'METHOD=([A-Za-z0-9-]+)').firstMatch(line);
      final method = match?.group(1)?.toUpperCase() ?? 'NONE';
      if (method != 'NONE') {
        throw Exception('该视频为加密流（$method），暂不支持下载');
      }
      continue;
    }
    if (line.startsWith('#EXTINF')) {
      final value = line
          .substring(line.indexOf(':') + 1)
          .split(',')[0]
          .trim();
      pendingDuration = double.tryParse(value) ?? 0;
      continue;
    }
    if (line.startsWith('#')) continue;
    segments.add(Uri.parse(baseUrl).resolve(line));
    durations.add(pendingDuration);
    if (pendingDuration > maxDuration) maxDuration = pendingDuration;
    pendingDuration = 0;
  }
  if (segments.isEmpty) {
    throw Exception('播放列表中未找到视频分片');
  }
  return _ParsedPlaylist(
    segments: segments,
    durations: durations,
    targetDuration: maxDuration > 0 ? maxDuration.ceil() : 10,
  );
}

String _segmentExtension(Uri segment) {
  final path = segment.path.toLowerCase();
  final dot = path.lastIndexOf('.');
  if (dot >= 0) {
    final ext = path.substring(dot);
    if (ext == '.ts' || ext == '.m4s' || ext == '.mp4') return ext;
  }
  return '.ts';
}

Future<void> _downloadHls(_HlsTask task, Directory dir) async {
  // 续传时从磁盘统计已完成分片，避免计数重复累加
  task.segmentsDone = 0;
  task.downloadedBytes = 0;
  await for (final entity in dir.list()) {
    if (entity is File &&
        entity.uri.pathSegments.last.startsWith('_seg')) {
      task.downloadedBytes += await entity.length();
    }
  }
  final parsed = await _resolvePlaylist(task.url);
  if (task.paused) {
    task.state = 'paused';
    return;
  }
  task.segmentsTotal = parsed.segments.length;
  _emit();

  final ext = _segmentExtension(parsed.segments.first);
  var nextIndex = 0;

  Future<void> worker() async {
    while (true) {
      if (task.paused) return;
      final index = nextIndex++;
      if (index >= parsed.segments.length) return;
      final file = File(
        '${dir.path}${Platform.pathSeparator}_seg${index + 1}$ext',
      );
      if (await file.exists() && await file.length() > 0) {
        task.segmentsDone++;
        continue;
      }
      Object? lastError;
      for (var attempt = 0; attempt < _maxRetriesPerSegment; attempt++) {
        if (task.paused) return;
        try {
          final request = http.Request('GET', parsed.segments[index]);
          final response = await _client.send(request).timeout(
                const Duration(seconds: 60),
                onTimeout: () => throw Exception('分片下载超时'),
              );
          if (response.statusCode != 200) {
            throw Exception('分片下载失败（HTTP ${response.statusCode}）');
          }
          final sink = file.openWrite();
          try {
            await response.stream.forEach(sink.add);
            await sink.flush();
          } finally {
            await sink.close();
          }
          task.segmentsDone++;
          task.downloadedBytes += await file.length();
          _emitThrottled(task);
          lastError = null;
          break;
        } catch (e) {
          lastError = e;
          await Future<void>.delayed(Duration(milliseconds: 500 * attempt));
        }
      }
      if (lastError != null) {
        throw Exception('分片 ${index + 1} 下载失败：${_friendlyError(lastError)}');
      }
    }
  }

  await Future.wait([
    for (var i = 0; i < _segmentConcurrency; i++) worker(),
  ]);
  if (task.paused) {
    task.state = 'paused';
    return;
  }

  final buffer = StringBuffer('#EXTM3U\n#EXT-X-VERSION:3\n');
  buffer.writeln('#EXT-X-TARGETDURATION:${parsed.targetDuration}');
  buffer.writeln('#EXT-X-MEDIA-SEQUENCE:0');
  for (var i = 0; i < parsed.segments.length; i++) {
    buffer
      ..writeln('#EXTINF:${parsed.durations[i].toStringAsFixed(3)},')
      ..writeln('_seg${i + 1}$ext');
  }
  buffer.write('#EXT-X-ENDLIST');
  final playlistFile = File(
    '${dir.path}${Platform.pathSeparator}playlist.m3u8',
  );
  await playlistFile.writeAsString(buffer.toString(), flush: true);
  task.playbackPath = playlistFile.path;
}

String _fileExtensionOf(String url) {
  final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
  final dot = path.lastIndexOf('.');
  if (dot >= 0) {
    final ext = path.substring(dot);
    if (ext.length <= 6 && RegExp(r'^\.[a-z0-9]+$').hasMatch(ext)) return ext;
  }
  return '.mp4';
}

Future<void> _downloadFile(_HlsTask task, Directory dir) async {
  final file = File(
    '${dir.path}${Platform.pathSeparator}video${_fileExtensionOf(task.url)}',
  );
  var startOffset = 0;
  if (await file.exists()) {
    startOffset = await file.length();
    if (task.totalBytes != null &&
        task.totalBytes! > 0 &&
        startOffset >= task.totalBytes!) {
      task.playbackPath = file.path;
      return;
    }
  }

  final request = http.Request('GET', Uri.parse(task.url));
  if (startOffset > 0) {
    request.headers['range'] = 'bytes=$startOffset-';
  }
  final response = await _client.send(request).timeout(
        const Duration(seconds: 30),
        onTimeout: () => throw Exception('连接超时'),
      );
  var resumed = false;
  if (response.statusCode == 206) {
    resumed = true;
    final range = response.headers['content-range'];
    final match =
        range != null ? RegExp(r'/(\d+)$').firstMatch(range) : null;
    if (match != null) task.totalBytes = int.tryParse(match.group(1)!);
  } else if (response.statusCode == 200) {
    if (startOffset > 0) {
      startOffset = 0;
      await file.writeAsBytes(const <int>[], flush: true);
    }
    task.totalBytes = response.contentLength;
  } else {
    throw Exception('视频下载失败（HTTP ${response.statusCode}）');
  }
  if (resumed) {
    task.downloadedBytes = startOffset;
  } else {
    task.downloadedBytes = 0;
  }

  final sink = file.openWrite(mode: FileMode.append);
  try {
    await response.stream.forEach((chunk) async {
      sink.add(chunk);
      task.downloadedBytes += chunk.length;
      _emitThrottled(task);
      if (task.paused) {
        throw const _PausedSignal();
      }
    });
    await sink.flush();
  } finally {
    await sink.close();
  }
  task.playbackPath = file.path;
}

class _PausedSignal implements Exception {
  const _PausedSignal();
}

// ---------- 任务管理 API ----------

Future<List<HlsTaskInfo>> loadHlsTasks() async {
  await _ensureInitialized();
  return _listInfos();
}

Stream<List<HlsTaskInfo>> get hlsTaskUpdates => _taskUpdates.stream;

Future<HlsTaskInfo> addHlsTask(String url, {required String title}) async {
  await _ensureInitialized();
  final trimmed = url.trim();
  if (!isOnlineVideoUrl(trimmed)) {
    throw Exception('仅支持 m3u8 播放地址或视频文件直链');
  }
  final id = _hashUrl(trimmed);
  final existing = _tasks[id];
  if (existing != null) return _infoOf(existing);
  final saveDir = await getHlsSaveDir();
  final task = _HlsTask(
    id: id,
    url: trimmed,
    title: title.trim().isNotEmpty ? title.trim() : _deriveTitle(trimmed),
    isHls: isHlsPlaylistUrl(trimmed),
    saveDir: saveDir,
    addedAt: DateTime.now().millisecondsSinceEpoch,
  );
  _tasks[id] = task;
  await _persistTasks();
  _emit();
  unawaited(_runTask(task));
  return _infoOf(task);
}

Future<void> pauseHlsTask(String id) async {
  final task = _tasks[id];
  if (task == null) return;
  task.paused = true;
  if (task.state == 'downloading') {
    task.state = 'paused';
  }
  _emit();
  await _persistTasks();
}

Future<void> resumeHlsTask(String id) async {
  final task = _tasks[id];
  if (task == null || !task.isPaused) return;
  task.paused = false;
  task.state = 'downloading';
  task._speedAnchorBytes = task.downloadedBytes;
  task._speedAnchorAt = DateTime.now();
  _emit();
  unawaited(_runTask(task));
}

Future<void> removeHlsTask(String id, {bool deleteFiles = false}) async {
  final task = _tasks.remove(id);
  if (task == null) return;
  task.paused = true;
  await _persistTasks();
  if (deleteFiles) {
    try {
      final dir = Directory(_taskDirectory(task.saveDir, id));
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }
  _emit();
}

Future<String> hlsPlaybackPath(String id) async {
  await _ensureInitialized();
  final task = _tasks[id];
  if (task == null) {
    throw StateError('下载任务不存在或已被删除');
  }
  if (task.state != 'completed' || task.playbackPath == null) {
    throw StateError('任务尚未下载完成');
  }
  return task.playbackPath!;
}

Future<String> getHlsSaveDir() async {
  await _ensureInitialized();
  return _saveDirCache ?? await _defaultSaveDir();
}

Future<void> setHlsSaveDir(String path) async {
  await _ensureInitialized();
  final trimmed = path.trim();
  if (trimmed.isEmpty) {
    throw Exception('保存目录不能为空');
  }
  try {
    final dir = Directory(trimmed);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final probe = File('${dir.path}${Platform.pathSeparator}.cinehub_write_test');
    probe.writeAsStringSync('ok', flush: true);
    probe.deleteSync();
  } catch (e) {
    throw Exception('保存目录不可用：$e');
  }
  _saveDirCache = trimmed;
  try {
    final prefs = await _prefs();
    await prefs.setString(_kSaveDir, trimmed);
  } catch (_) {}
}
