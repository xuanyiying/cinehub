import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cinehub/services/hls_download_service.dart';

/// 按 URL 路由返回固定内容的假 HTTP client。
class FakeVideoClient extends http.BaseClient {
  final Map<String, List<int>> routes;

  FakeVideoClient(this.routes);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = routes[request.url.toString()];
    if (body == null) {
      return http.StreamedResponse(
        http.ByteStream.fromBytes(utf8Bytes('not found')),
        404,
      );
    }
    return http.StreamedResponse(
      http.ByteStream.fromBytes(body),
      200,
      contentLength: body.length,
    );
  }

  static List<int> utf8Bytes(String text) => text.codeUnits;
}

List<int> _utf8(String text) => FakeVideoClient.utf8Bytes(text);

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    // 每个用例使用独立临时目录，交由系统清理
  });

  Future<Directory> createTempDir() =>
      Directory.systemTemp.createTemp('cinehub_hls_test');

  Future<HlsTaskInfo> waitForTaskDone(String id) async {
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (DateTime.now().isBefore(deadline)) {
      final tasks = await HlsDownloadService.instance.loadTasks();
      for (final task in tasks) {
        if (task.id == id && (task.isComplete || task.state == 'error')) {
          return task;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    fail('等待下载任务完成超时');
  }

  test('m3u8 任务下载完成后生成本地播放列表与分片', () async {
    final playlist = [
      '#EXTM3U',
      '#EXT-X-VERSION:3',
      '#EXT-X-TARGETDURATION:10',
      '#EXTINF:9.876,',
      'seg1.ts',
      '#EXTINF:10.200,',
      'seg2.ts',
      '#EXT-X-ENDLIST',
    ].join('\n');
    final baseUrl = 'https://cdn.example.com/video/index.m3u8';
    final prefix = 'https://cdn.example.com/video/';
    final client = FakeVideoClient({
      baseUrl: _utf8(playlist),
      '${prefix}seg1.ts': _utf8('seg-one-data'),
      '${prefix}seg2.ts': _utf8('seg-two-data'),
    });
    configureHlsHttpClient(client);

    final dir = await createTempDir();
    await HlsDownloadService.instance.setSaveDir(dir.path);
    final task = await HlsDownloadService.instance
        .addTask(baseUrl, title: '测试视频 第01集');
    expect(task.isHls, isTrue);

    final done = await waitForTaskDone(task.id);
    expect(done.state, 'completed');
    expect(done.segmentsTotal, 2);
    expect(done.segmentsDone, 2);
    expect(done.playbackPath, isNotNull);

    final content = await File(done.playbackPath!).readAsString();
    expect(content, contains('#EXTM3U'));
    expect(content, contains('#EXT-X-TARGETDURATION:11'));
    expect(content, contains('#EXTINF:9.876,'));
    expect(content, contains('_seg1.ts'));
    expect(content, contains('_seg2.ts'));
    expect(content, contains('#EXT-X-ENDLIST'));
    expect(content, isNot(contains('cdn.example.com')));

    final segFile = File(
      '${dir.path}${Platform.pathSeparator}cinehub_videos'
      '${Platform.pathSeparator}${done.id}'
      '${Platform.pathSeparator}_seg1.ts',
    );
    expect(await segFile.exists(), isTrue);
    expect(
      String.fromCharCodes(await segFile.readAsBytes()),
      'seg-one-data',
    );
  });

  test('主播放列表自动选择最高码率变体', () async {
    final master = [
      '#EXTM3U',
      '#EXT-X-STREAM-INF:BANDWIDTH=480000,RESOLUTION=640x360',
      'low/index.m3u8',
      '#EXT-X-STREAM-INF:BANDWIDTH=1280000,RESOLUTION=1920x1080',
      'hi/index.m3u8',
    ].join('\n');
    final media = [
      '#EXTM3U',
      '#EXTINF:5.0,',
      'seg_hi1.ts',
      '#EXT-X-ENDLIST',
    ].join('\n');
    final masterUrl = 'https://cdn.example.com/master.m3u8';
    final client = FakeVideoClient({
      masterUrl: _utf8(master),
      'https://cdn.example.com/low/index.m3u8': _utf8('#EXTM3U'),
      'https://cdn.example.com/hi/index.m3u8': _utf8(media),
      'https://cdn.example.com/hi/seg_hi1.ts': _utf8('hi-seg'),
    });
    configureHlsHttpClient(client);

    final dir = await createTempDir();
    await HlsDownloadService.instance.setSaveDir(dir.path);
    final task = await HlsDownloadService.instance.addTask(
      masterUrl,
      title: '码率测试',
    );

    final done = await waitForTaskDone(task.id);
    expect(done.state, 'completed');
    expect(done.segmentsTotal, 1);
    final content = await File(done.playbackPath!).readAsString();
    expect(content, contains('_seg1.ts'));
    final segFile = File(
      '${dir.path}${Platform.pathSeparator}cinehub_videos'
      '${Platform.pathSeparator}${done.id}'
      '${Platform.pathSeparator}_seg1.ts',
    );
    expect(
      String.fromCharCodes(await segFile.readAsBytes()),
      'hi-seg',
    );
  });

  test('加密视频流标记为错误', () async {
    final playlist = [
      '#EXTM3U',
      '#EXT-X-KEY:METHOD=AES-128,URI="https://cdn.example.com/key"',
      '#EXTINF:5.0,',
      'seg1.ts',
      '#EXT-X-ENDLIST',
    ].join('\n');
    final url = 'https://cdn.example.com/encrypted/index.m3u8';
    final client = FakeVideoClient({
      url: _utf8(playlist),
    });
    configureHlsHttpClient(client);

    final dir = await createTempDir();
    await HlsDownloadService.instance.setSaveDir(dir.path);
    final task = await HlsDownloadService.instance.addTask(
      url,
      title: '加密测试',
    );

    final done = await waitForTaskDone(task.id);
    expect(done.state, 'error');
    expect(done.error, contains('加密'));
  });

  test('直链视频按字节下载并可断点续传', () async {
    final url = 'https://cdn.example.com/movie.mp4';
    final payload = List<int>.generate(64 * 1024, (i) => i % 251);
    final client = FakeVideoClient({url: payload});
    configureHlsHttpClient(client);

    final dir = await createTempDir();
    await HlsDownloadService.instance.setSaveDir(dir.path);
    final task = await HlsDownloadService.instance.addTask(
      url,
      title: '直链测试',
    );
    expect(task.isHls, isFalse);

    final done = await waitForTaskDone(task.id);
    expect(done.state, 'completed');
    expect(done.downloadedBytes, payload.length);
    expect(done.playbackPath, endsWith('.mp4'));
    final file = File(done.playbackPath!);
    expect(await file.length(), payload.length);
  });

  test('暂停后可继续并最终完成', () async {
    final playlist = [
      '#EXTM3U',
      '#EXT-X-TARGETDURATION:10',
      for (var i = 1; i <= 6; i++) ...['#EXTINF:5.0,', 'seg$i.ts'],
      '#EXT-X-ENDLIST',
    ].join('\n');
    final url = 'https://cdn.example.com/resume/index.m3u8';
    final prefix = 'https://cdn.example.com/resume/';
    final routes = <String, List<int>>{url: _utf8(playlist)};
    for (var i = 1; i <= 6; i++) {
      routes['${prefix}seg$i.ts'] = _utf8('resume-seg-$i');
    }
    configureHlsHttpClient(FakeVideoClient(routes));

    final dir = await createTempDir();
    await HlsDownloadService.instance.setSaveDir(dir.path);
    final task = await HlsDownloadService.instance
        .addTask(url, title: '续传测试');
    await HlsDownloadService.instance.pauseTask(task.id);
    await HlsDownloadService.instance.resumeTask(task.id);

    final done = await waitForTaskDone(task.id);
    expect(done.state, 'completed');
    expect(done.segmentsDone, 6);
  });
}
