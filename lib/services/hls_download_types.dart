/// 在线视频（m3u8 / 直链）下载任务信息（下载管理页与持久化使用）。
class HlsTaskInfo {
  const HlsTaskInfo({
    required this.id,
    required this.url,
    required this.title,
    required this.state,
    required this.progress,
    required this.downloadedBytes,
    required this.totalBytes,
    required this.downloadSpeed,
    required this.segmentsTotal,
    required this.segmentsDone,
    required this.saveDir,
    required this.isHls,
    this.playbackPath,
    this.error,
  });

  final String id;
  final String url;
  final String title;

  /// downloading | paused | completed | error
  final String state;
  final double progress;
  final int downloadedBytes;
  final int? totalBytes;
  final double downloadSpeed;

  /// m3u8 任务的总分片数（直链任务为 0）。
  final int segmentsTotal;
  final int segmentsDone;
  final String saveDir;

  /// 下载完成后可交给播放器的本地文件路径。
  final String? playbackPath;
  final String? error;

  final bool isHls;

  bool get isComplete => state == 'completed';
  bool get isPaused => state == 'paused';
}

const Set<String> _videoFileExtensions = {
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

String _urlPathOf(String url) {
  final uri = Uri.tryParse(url.trim());
  return (uri?.path ?? url.trim()).toLowerCase();
}

/// 判断地址是否为 m3u8 播放列表。
bool isHlsPlaylistUrl(String url) {
  return _urlPathOf(url).contains('.m3u8');
}

/// 判断地址是否为可下载的视频直链文件。
bool isDirectVideoUrl(String url) {
  final path = _urlPathOf(url);
  return _videoFileExtensions.any(path.endsWith);
}

/// 判断地址是否为可手动下载的在线视频（m3u8 或直链）。
bool isOnlineVideoUrl(String url) {
  final trimmed = url.trim();
  if (!trimmed.toLowerCase().startsWith('http')) return false;
  return isHlsPlaylistUrl(trimmed) || isDirectVideoUrl(trimmed);
}

/// 判断 m3u8 文本是否为主播放列表（含多码率变体）。
bool isMasterPlaylistText(String text) {
  return text.contains('#EXT-X-STREAM-INF');
}
