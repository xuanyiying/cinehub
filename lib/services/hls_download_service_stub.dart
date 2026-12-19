import 'dart:async';

import 'package:http/http.dart' as http;

import 'hls_download_types.dart';

const bool hlsDownloadSupported = false;

const String _unsupportedMessage = '当前平台暂不支持视频下载，请使用桌面端或移动端';

Future<List<HlsTaskInfo>> loadHlsTasks() async => const [];

Stream<List<HlsTaskInfo>> get hlsTaskUpdates =>
    const Stream<List<HlsTaskInfo>>.empty();

Future<HlsTaskInfo> addHlsTask(String url, {required String title}) {
  throw UnsupportedError(_unsupportedMessage);
}

Future<void> pauseHlsTask(String id) async {}

Future<void> resumeHlsTask(String id) async {}

Future<void> removeHlsTask(String id, {bool deleteFiles = false}) async {}

Future<String> hlsPlaybackPath(String id) {
  throw UnsupportedError(_unsupportedMessage);
}

Future<String> getHlsSaveDir() async => '';

Future<void> setHlsSaveDir(String path) {
  throw UnsupportedError(_unsupportedMessage);
}

void configureHlsHttpClient(http.Client client) {}
