import 'dart:async';

import 'package:http/http.dart' as http;

import 'hls_download_types.dart' as types;
import 'hls_download_types.dart';
import 'hls_download_service_stub.dart'
    if (dart.library.io) 'hls_download_service_io.dart' as platform;

export 'hls_download_types.dart';

/// 在线视频（m3u8 / 文件直链）下载任务服务。
///
/// Web 端通过条件导入回退到 stub 实现（不支持本地文件下载）。
class HlsDownloadService {
  HlsDownloadService._();

  static final HlsDownloadService instance = HlsDownloadService._();

  /// 当前平台是否支持本地下载。
  bool get isSupported => platform.hlsDownloadSupported;

  /// 判断地址是否为可手动下载的在线视频（m3u8 或直链）。
  static bool isOnlineVideoUrl(String url) => types.isOnlineVideoUrl(url);

  Future<List<HlsTaskInfo>> loadTasks() => platform.loadHlsTasks();

  Stream<List<HlsTaskInfo>> get taskUpdates => platform.hlsTaskUpdates;

  Future<HlsTaskInfo> addTask(String url, {required String title}) =>
      platform.addHlsTask(url, title: title);

  Future<void> pauseTask(String id) => platform.pauseHlsTask(id);

  Future<void> resumeTask(String id) => platform.resumeHlsTask(id);

  Future<void> removeTask(String id, {bool deleteFiles = false}) =>
      platform.removeHlsTask(id, deleteFiles: deleteFiles);

  /// 下载完成后可交给播放器的本地文件路径。
  Future<String> playbackPath(String id) => platform.hlsPlaybackPath(id);

  Future<String> getSaveDir() => platform.getHlsSaveDir();

  Future<void> setSaveDir(String path) => platform.setHlsSaveDir(path);
}

/// 测试时注入假 HTTP client（仅 IO 实现生效）。
void configureHlsHttpClient(http.Client client) {
  platform.configureHlsHttpClient(client);
}
