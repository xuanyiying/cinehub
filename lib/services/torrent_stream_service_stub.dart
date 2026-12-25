import 'dart:async';

import 'torrent_playback_types.dart';

const bool torrentSupported = false;

const String _unsupportedMessage = '当前平台暂不支持种子解析与下载，请使用桌面端或移动端';

Future<List<TorrentTaskInfo>> loadTorrentTasks() async => const [];

Stream<List<TorrentTaskInfo>> get torrentTaskUpdates =>
    const Stream<List<TorrentTaskInfo>>.empty();

Future<TorrentTaskInfo> addTorrentTask(String source) {
  throw UnsupportedError(_unsupportedMessage);
}

Future<void> pauseTorrentTask(String id) async {}

Future<void> resumeTorrentTask(String id) async {}

Future<void> removeTorrentTask(String id, {bool deleteFiles = false}) async {}

Future<void> retryTorrentTask(String id) async {}

Future<TorrentPlaybackHandle> openTorrentTask(String id) {
  throw UnsupportedError(_unsupportedMessage);
}

Future<String> getTorrentSaveDir() async => '';

Future<void> setTorrentSaveDir(String path) {
  throw UnsupportedError(_unsupportedMessage);
}

/// Web 等无 dart:io 的平台不支持本地种子引擎。
Future<TorrentPlaybackHandle> resolveTorrent(
  String source, {
  void Function(TorrentPlaybackStatus status)? onProgress,
}) {
  throw UnsupportedError(_unsupportedMessage);
}
