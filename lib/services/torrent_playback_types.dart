/// 种子播放状态（与平台无关的视图模型）。
class TorrentPlaybackStatus {
  const TorrentPlaybackStatus({
    required this.state,
    required this.metadataReady,
    required this.progress,
    required this.peerCount,
    required this.isComplete,
    this.name,
  });

  final String state;
  final bool metadataReady;
  final double progress;
  final int peerCount;
  final bool isComplete;
  final String? name;
}

/// 已解析完成、可直接交给播放器的种子流句柄。
class TorrentPlaybackHandle {
  const TorrentPlaybackHandle({
    required this.url,
    required this.title,
    required this.fileIndex,
    required this.updates,
  });

  /// 本地 HTTP 流媒体地址（127.0.0.1），支持 Range 请求。
  final String url;
  final String title;
  final int fileIndex;
  final Stream<TorrentPlaybackStatus> updates;
}

/// 种子下载任务信息（下载管理页与持久化使用）。
class TorrentTaskInfo {
  const TorrentTaskInfo({
    required this.id,
    required this.source,
    required this.title,
    required this.state,
    required this.metadataReady,
    required this.progress,
    required this.downloadedBytes,
    required this.totalBytes,
    required this.downloadSpeed,
    required this.uploadSpeed,
    required this.peerCount,
    required this.isComplete,
    required this.isPaused,
    required this.saveDir,
    this.fileCount,
    this.error,
  });

  final String id;
  final String source;
  final String title;
  final String state;
  final bool metadataReady;
  final double progress;
  final int downloadedBytes;
  final int totalBytes;
  final double downloadSpeed;
  final double uploadSpeed;
  final int peerCount;
  final bool isComplete;
  final bool isPaused;
  final String saveDir;
  final int? fileCount;
  final String? error;
}

/// 判断资源地址是否为种子资源（磁力链接或 .torrent 文件）。
bool isTorrentSourceUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return false;
  final lower = trimmed.toLowerCase();
  if (lower.startsWith('magnet:')) return true;
  final uri = Uri.tryParse(trimmed);
  if (uri != null) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'http' || scheme == 'https' || scheme == 'file') {
      return uri.path.toLowerCase().endsWith('.torrent');
    }
  }
  return lower.endsWith('.torrent');
}
