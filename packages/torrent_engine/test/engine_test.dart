import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:test/test.dart';
import 'package:torrent_engine/torrent_engine.dart';

import 'test_helpers.dart';

void main() {
  late FakeTracker tracker;

  setUp(() async {
    tracker = FakeTracker();
    await tracker.start();
  });

  tearDown(() async {
    await tracker.close();
  });

  test('downloads a torrent from HTTP tracker + peer and serves stream ranges', () async {
    final data = makeTestData(length: 40000, pieceLength: 16384);
    final torrentBytes = torrentBytesFor(data, trackers: [tracker.url]);
    final parsed = TorrentFileMetadata.parse(torrentBytes);
    final seeder = FakeSeeder(
      infoHash: parsed.info.infoHash,
      content: data.content,
      pieceLength: data.pieceLength,
    );
    await seeder.start();
    tracker.peers.add(PeerAddress('127.0.0.1', seeder.port));

    final storage = MemoryTorrentStorage();
    final engine = TorrentEngine(peerIdPrefix: '-TEST01-', includeDefaultTrackers: false);
    final session = await engine.openBytes(
      torrentBytes,
      storageBuilder: (_) => storage,
    );

    try {
      await waitUntil(() => session.snapshot.isComplete, reason: '下载完成');
      expect(storage.bytes, equals(data.content));
      expect(session.state, TorrentState.completed);
      expect(session.metadata!.name, 'movie.mp4');

      // Range 请求
      final url = await session.streamUrl(0);
      final client = HttpClient();
      try {
        final request = await client.getUrl(url);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=100-1999');
        final response = await request.close();
        expect(response.statusCode, HttpStatus.partialContent);
        expect(response.headers.value(HttpHeaders.contentRangeHeader), 'bytes 100-1999/40000');
        expect(response.headers.contentType?.mimeType, 'video/mp4');
        final body = await readResponse(response);
        expect(body, equals(data.content.sublist(100, 2000)));

        // 开放 Range（从某偏移到结尾）
        final openReq = await client.getUrl(url);
        openReq.headers.set(HttpHeaders.rangeHeader, 'bytes=35000-');
        final openResp = await openReq.close();
        expect(openResp.statusCode, HttpStatus.partialContent);
        expect(openResp.headers.value(HttpHeaders.contentRangeHeader), 'bytes 35000-39999/40000');
        expect(await readResponse(openResp), equals(data.content.sublist(35000)));

        // 全量 GET
        final fullReq = await client.getUrl(url);
        final fullResp = await fullReq.close();
        expect(fullResp.statusCode, HttpStatus.ok);
        expect(fullResp.headers.value(HttpHeaders.contentLengthHeader), '40000');
        expect(await readResponse(fullResp), equals(data.content));

        // HEAD 请求
        final headReq = await client.headUrl(url);
        final headResp = await headReq.close();
        expect(headResp.statusCode, HttpStatus.ok);
        expect(headResp.headers.value(HttpHeaders.contentLengthHeader), '40000');
        await headResp.drain<void>();

        // 非法范围
        final badReq = await client.getUrl(url);
        badReq.headers.set(HttpHeaders.rangeHeader, 'bytes=50000-60000');
        final badResp = await badReq.close();
        // 起始超出文件大小时按整文件返回
        expect(badResp.statusCode, HttpStatus.ok);
        await badResp.drain<void>();
      } finally {
        client.close(force: true);
      }
    } finally {
      await session.close();
      await seeder.close();
    }
  });

  test('streams while still downloading (waitForRange + sequential priority)', () async {
    final data = makeTestData(length: 120000, pieceLength: 16384);
    final torrentBytes = torrentBytesFor(data, trackers: [tracker.url]);
    final parsed = TorrentFileMetadata.parse(torrentBytes);
    final seeder = FakeSeeder(
      infoHash: parsed.info.infoHash,
      content: data.content,
      pieceLength: data.pieceLength,
    );
    await seeder.start();
    tracker.peers.add(PeerAddress('127.0.0.1', seeder.port));

    final storage = MemoryTorrentStorage();
    final engine = TorrentEngine(peerIdPrefix: '-TEST02-', includeDefaultTrackers: false);
    final session = await engine.openBytes(torrentBytes, storageBuilder: (_) => storage);
    try {
      final url = await session.streamUrl(0);
      final client = HttpClient();
      try {
        final request = await client.getUrl(url);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-49999');
        final response = await request.close();
        expect(response.statusCode, HttpStatus.partialContent);
        final body = await readResponse(response);
        expect(body, equals(data.content.sublist(0, 50000)));
      } finally {
        client.close(force: true);
      }
      await waitUntil(() => session.snapshot.isComplete, reason: '后续分片完成');
      expect(storage.bytes, equals(data.content));
    } finally {
      await session.close();
      await seeder.close();
    }
  });

  test('magnet link: fetches metadata via BEP 9 then downloads', () async {
    final data = makeTestData(length: 30000, pieceLength: 16384);
    final infoBytes = infoBytesFor(data, name: 'magnet.mp4');
    final infoHash = Uint8List.fromList(crypto.sha1.convert(infoBytes).bytes);
    final magnet = MagnetLink(
      infoHash: infoHash,
      displayName: 'Magnet Movie',
      trackers: [tracker.url],
    ).toUri();

    final seeder = FakeSeeder(
      infoHash: infoHash,
      content: data.content,
      pieceLength: data.pieceLength,
      metadataInfoBytes: infoBytes,
    );
    await seeder.start();
    tracker.peers.add(PeerAddress('127.0.0.1', seeder.port));

    final storage = MemoryTorrentStorage();
    final engine = TorrentEngine(peerIdPrefix: '-TEST03-', includeDefaultTrackers: false);
    final session = await engine.openMagnet(
      MagnetLink.tryParse(magnet)!,
      storageBuilder: (_) => storage,
    );
    try {
      expect(session.metadata, isNull);
      expect(session.state, TorrentState.fetchingMetadata);
      await session.waitForMetadata(const Duration(seconds: 8));
      expect(session.metadata, isNotNull);
      expect(session.metadata!.name, 'magnet.mp4');
      expect(session.metadata!.totalLength, data.content.length);
      await waitUntil(() => session.snapshot.isComplete, reason: '磁力下载完成');
      expect(storage.bytes, equals(data.content));
    } finally {
      await session.close();
      await seeder.close();
    }
  });

  test('opens .torrent from local file and http URL', () async {
    final data = makeTestData(length: 20000, pieceLength: 16384);
    final torrentBytes = torrentBytesFor(data, trackers: [tracker.url]);
    final parsed = TorrentFileMetadata.parse(torrentBytes);
    final seeder = FakeSeeder(
      infoHash: parsed.info.infoHash,
      content: data.content,
      pieceLength: data.pieceLength,
    );
    await seeder.start();
    tracker.peers.add(PeerAddress('127.0.0.1', seeder.port));

    final tempDir = await Directory.systemTemp.createTemp('torrent_file_test_');
    final file = File('${tempDir.path}/movie.torrent');
    await file.writeAsBytes(torrentBytes);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.add(torrentBytes);
      await request.response.close();
    });

    final engine = TorrentEngine(peerIdPrefix: '-TEST04-', includeDefaultTrackers: false);
    final session1 = await engine.open(file.path, storageBuilder: (_) => MemoryTorrentStorage());
    try {
      await waitUntil(() => session1.snapshot.isComplete, reason: '本地种子完成');
    } finally {
      await session1.close();
    }

    final storage2 = MemoryTorrentStorage();
    final session2 = await engine.open(
      'http://127.0.0.1:${server.port}/download.torrent',
      storageBuilder: (_) => storage2,
    );
    try {
      await waitUntil(() => session2.snapshot.isComplete, reason: 'HTTP 种子完成');
      expect(storage2.bytes, equals(data.content));
    } finally {
      await session2.close();
      await seeder.close();
      await server.close(force: true);
      await tempDir.delete(recursive: true);
    }
  });

  test('rejects corrupted pieces and never marks them complete', () async {
    final data = makeTestData(length: 20000, pieceLength: 16384);
    final torrentBytes = torrentBytesFor(data, trackers: [tracker.url]);
    final parsed = TorrentFileMetadata.parse(torrentBytes);
    final seeder = FakeSeeder(
      infoHash: parsed.info.infoHash,
      content: data.content,
      pieceLength: data.pieceLength,
      corruptPieces: true,
    );
    await seeder.start();
    tracker.peers.add(PeerAddress('127.0.0.1', seeder.port));

    final engine = TorrentEngine(peerIdPrefix: '-TEST05-', includeDefaultTrackers: false);
    final storage = MemoryTorrentStorage();
    final session = await engine.openBytes(torrentBytes, storageBuilder: (_) => storage);
    try {
      await waitUntil(() => seeder.requestsServed > 2, reason: '已请求损坏分片');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(session.snapshot.completedPieces, 0);
      expect(session.snapshot.isComplete, isFalse);
      expect(storage.bytes.every((b) => b == 0), isTrue);
    } finally {
      await session.close();
      await seeder.close();
    }
  });

  test('pause and resume', () async {
    final data = makeTestData(length: 40000, pieceLength: 16384);
    final torrentBytes = torrentBytesFor(data, trackers: [tracker.url]);
    final parsed = TorrentFileMetadata.parse(torrentBytes);
    final seeder = FakeSeeder(
      infoHash: parsed.info.infoHash,
      content: data.content,
      pieceLength: data.pieceLength,
    );
    await seeder.start();
    tracker.peers.add(PeerAddress('127.0.0.1', seeder.port));

    final storage = MemoryTorrentStorage();
    final engine = TorrentEngine(peerIdPrefix: '-TEST06-', includeDefaultTrackers: false);
    final session = await engine.openBytes(torrentBytes, storageBuilder: (_) => storage);
    try {
      await waitUntil(() => session.snapshot.peerCount > 0, reason: '已连接节点');
      await session.pause();
      expect(session.snapshot.state, TorrentState.paused);
      final completedAtPause = session.snapshot.completedPieces;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(session.snapshot.completedPieces, completedAtPause);
      await session.resume();
      await waitUntil(() => session.snapshot.isComplete, reason: '恢复后完成');
      expect(storage.bytes, equals(data.content));
    } finally {
      await session.close();
      await seeder.close();
    }
  });

  test('invalid source throws TorrentException', () async {
    final engine = TorrentEngine(includeDefaultTrackers: false);
    await expectLater(engine.open('not-a-torrent'), throwsA(isA<TorrentException>()));
    await expectLater(
      engine.open('magnet:?xt=urn:btih:invalid'),
      throwsA(isA<TorrentException>()),
    );
  });
}
