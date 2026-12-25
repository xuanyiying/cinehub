import 'torrent_playback_types.dart';
import 'torrent_stream_service_stub.dart'
    if (dart.library.io) 'torrent_stream_service_io.dart' as platform;

export 'torrent_playback_types.dart';

/// 种子资源播放与下载任务服务。
///
/// Web 端通过条件导入回退到 stub 实现（不支持本地种子引擎）。
class TorrentStreamService {
  TorrentStreamService._();

  static final TorrentStreamService instance = TorrentStreamService._();

  /// 当前平台是否支持本地种子引擎。
  bool get isSupported => platform.torrentSupported;

  static bool isTorrentSource(String url) => isTorrentSourceUrl(url);

  /// 解析种子资源并返回本地可播放的流地址（同时登记为下载任务）。
  Future<TorrentPlaybackHandle> resolve(
    String source, {
    void Function(TorrentPlaybackStatus status)? onProgress,
  }) {
    return platform.resolveTorrent(source, onProgress: onProgress);
  }

  // ---------- 下载任务管理 ----------

  Future<List<TorrentTaskInfo>> loadTasks() => platform.loadTorrentTasks();

  Stream<List<TorrentTaskInfo>> get taskUpdates => platform.torrentTaskUpdates;

  Future<TorrentTaskInfo> addTask(String source) =>
      platform.addTorrentTask(source);

  Future<void> pauseTask(String id) => platform.pauseTorrentTask(id);

  Future<void> resumeTask(String id) => platform.resumeTorrentTask(id);

  Future<void> removeTask(String id, {bool deleteFiles = false}) =>
      platform.removeTorrentTask(id, deleteFiles: deleteFiles);

  Future<void> retryTask(String id) => platform.retryTorrentTask(id);

  Future<TorrentPlaybackHandle> openTask(String id) =>
      platform.openTorrentTask(id);

  Future<String> getSaveDir() => platform.getTorrentSaveDir();

  Future<void> setSaveDir(String path) => platform.setTorrentSaveDir(path);
}
