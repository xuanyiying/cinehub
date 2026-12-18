import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:torrent_engine/torrent_engine.dart';

class TestTorrentData {
  TestTorrentData({
    required this.content,
    required this.pieceLength,
    required this.piecesHashes,
  });

  final Uint8List content;
  final int pieceLength;

  /// 所有分片 SHA1 拼接后的字节（20 * 分片数）。
  final Uint8List piecesHashes;

  int get pieceCount => (content.length + pieceLength - 1) ~/ pieceLength;
}

TestTorrentData makeTestData({int length = 40000, int pieceLength = 16384}) {
  final content = Uint8List(length);
  for (var i = 0; i < length; i++) {
    content[i] = (i * 31 + 7) & 0xff;
  }
  final builder = BytesBuilder();
  for (var offset = 0; offset < content.length; offset += pieceLength) {
    final end = math.min(offset + pieceLength, content.length);
    final piece = Uint8List.sublistView(content, offset, end);
    builder.add(crypto.sha1.convert(piece).bytes);
  }
  return TestTorrentData(
    content: content,
    pieceLength: pieceLength,
    piecesHashes: builder.takeBytes(),
  );
}

Uint8List torrentBytesFor(
  TestTorrentData data, {
  String name = 'movie.mp4',
  List<String> trackers = const [],
}) {
  return buildTorrentBytes(
    name: name,
    pieceLength: data.pieceLength,
    piecesSha1: data.piecesHashes,
    singleFileLength: data.content.length,
    trackers: trackers,
  );
}

Uint8List infoBytesFor(TestTorrentData data, {String name = 'movie.mp4'}) {
  final full = torrentBytesFor(data, name: name);
  return findInfoDictionaryRaw(full)!;
}

/// 本地模拟做种节点：实现握手、bitfield/unchoke、piece 请求响应与 ut_metadata。
class FakeSeeder {
  FakeSeeder({
    required this.infoHash,
    required this.content,
    required this.pieceLength,
    this.metadataInfoBytes,
    this.corruptPieces = false,
  });

  final Uint8List infoHash;
  final Uint8List content;
  final int pieceLength;
  final Uint8List? metadataInfoBytes;
  final bool corruptPieces;

  ServerSocket? _server;
  final List<Socket> _sockets = [];
  int requestsServed = 0;

  int get port => _server!.port;

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_onSocket);
  }

  void _onSocket(Socket socket) {
    _sockets.add(socket);
    socket.done.then<void>((_) {}, onError: (Object _) {});
    var handshakeDone = false;
    final acc = ByteAccumulator();
    socket.listen(
      (data) {
        acc.add(data);
        if (!handshakeDone) {
          if (acc.length < 68) return;
          final hs = acc.read(68);
          handshakeDone = true;
          final resp = Uint8List(68);
          resp[0] = 19;
          resp.setRange(1, 20, ascii.encode('BitTorrent protocol'));
          resp[25] |= 0x10;
          resp.setRange(28, 48, hs.sublist(28, 48));
          resp.setRange(48, 68, ascii.encode('-FS0001-abcdef123456'));
          socket.add(resp);
          final pieceCount = (content.length + pieceLength - 1) ~/ pieceLength;
          final bf = Bitfield(pieceCount);
          for (var i = 0; i < pieceCount; i++) {
            bf.set(i);
          }
          _sendMessage(socket, 5, bf.toBytes());
          _sendMessage(socket, 1); // unchoke
          final meta = metadataInfoBytes;
          if (meta != null) {
            final handshake = bencodeEncode({
              'm': {'ut_metadata': 1},
              'metadata_size': meta.length,
              'v': 'FakeSeeder/1.0',
            });
            _sendExtended(socket, 0, handshake);
          }
        }
        while (true) {
          if (acc.length < 4) break;
          final len = readUint32(acc.peek(0, 4), 0);
          if (len == 0) {
            acc.consume(4);
            continue;
          }
          if (acc.length < 4 + len) break;
          acc.consume(4);
          _handle(socket, acc.read(len));
        }
      },
      onDone: () => _sockets.remove(socket),
      onError: (Object _) => _sockets.remove(socket),
    );
  }

  void _handle(Socket socket, Uint8List msg) {
    final id = msg[0];
    if (id == 6 && msg.length >= 13) {
      requestsServed++;
      final index = readUint32(msg, 1);
      final begin = readUint32(msg, 5);
      final length = readUint32(msg, 9);
      final offset = index * pieceLength + begin;
      if (offset >= content.length) return;
      final end = math.min(offset + length, content.length);
      final data = Uint8List.fromList(content.sublist(offset, end));
      if (corruptPieces && data.isNotEmpty) {
        data[0] ^= 0xff;
      }
      final payload = Uint8List(8 + data.length);
      writeUint32(payload, 0, index);
      writeUint32(payload, 4, begin);
      payload.setRange(8, payload.length, data);
      _sendMessage(socket, 7, payload);
    } else if (id == 20 && msg.length >= 2) {
      final extId = msg[1];
      final meta = metadataInfoBytes;
      if (extId == 0 || meta == null) return;
      try {
        final payload = Uint8List.fromList(msg.sublist(2));
        final decoded = bencodeDecode(payload);
        if (decoded is Map && decoded['msg_type'] == 0) {
          final piece = decoded['piece'] as int;
          final start = piece * 16384;
          final end = math.min(start + 16384, meta.length);
          final header = bencodeEncode({
            'msg_type': 1,
            'piece': piece,
            'total_size': meta.length,
          });
          final body = Uint8List(header.length + (end - start));
          body.setRange(0, header.length, header);
          body.setRange(header.length, body.length, meta.sublist(start, end));
          _sendExtended(socket, 1, body);
        }
      } catch (_) {}
    }
  }

  void _sendMessage(Socket socket, int id, [List<int>? payload]) {
    final plen = payload?.length ?? 0;
    final out = Uint8List(5 + plen);
    writeUint32(out, 0, 1 + plen);
    out[4] = id;
    if (payload != null) out.setRange(5, 5 + plen, payload);
    try {
      socket.add(out);
    } catch (_) {}
  }

  void _sendExtended(Socket socket, int extId, List<int> payload) {
    final body = Uint8List(1 + payload.length);
    body[0] = extId;
    body.setRange(1, body.length, payload);
    _sendMessage(socket, 20, body);
  }

  Future<void> close() async {
    for (final socket in List<Socket>.of(_sockets)) {
      socket.destroy();
    }
    _sockets.clear();
    await _server?.close();
    _server = null;
  }
}

class FakeTracker {
  final List<PeerAddress> peers = [];
  HttpServer? _server;
  int announces = 0;
  String? lastQuery;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((request) async {
      announces++;
      lastQuery = request.uri.query;
      final compact = BytesBuilder();
      for (final peer in peers) {
        final parts = peer.host.split('.').map(int.parse).toList();
        compact.add(parts);
        compact.add([(peer.port >> 8) & 0xff, peer.port & 0xff]);
      }
      final body = bencodeEncode({
        'interval': 60,
        'peers': compact.toBytes(),
        'complete': peers.length,
        'incomplete': 0,
      });
      request.response.statusCode = 200;
      request.response.add(body);
      await request.response.close();
    });
  }

  String get url => 'http://127.0.0.1:${_server!.port}/announce';

  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
  }
}

Future<void> waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 12),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('等待条件超时${reason == null ? '' : '：$reason'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
}

Future<Uint8List> readResponse(HttpClientResponse response) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in response) {
    builder.add(chunk);
  }
  return builder.takeBytes();
}
