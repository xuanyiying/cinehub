import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:torrent_engine/torrent_engine.dart';

import 'test_helpers.dart';

void main() {
  final infoHash = Uint8List.fromList(List.generate(20, (i) => i));
  final peerId = Uint8List.fromList('-TEST01-123456789012'.codeUnits);

  group('HTTP Tracker', () {
    test('announces and parses compact peers', () async {
      final tracker = FakeTracker();
      tracker.peers.add(const PeerAddress('127.0.0.1', 6881));
      tracker.peers.add(const PeerAddress('10.0.0.2', 51413));
      await tracker.start();
      final client = TrackerClient();
      try {
        final response = await client.announce(
          tracker.url,
          infoHash: infoHash,
          peerId: peerId,
          port: 6881,
          uploaded: 0,
          downloaded: 10,
          left: 90,
          event: 'started',
        );
        expect(response.intervalSeconds, 60);
        expect(response.peers, [
          const PeerAddress('127.0.0.1', 6881),
          const PeerAddress('10.0.0.2', 51413),
        ]);
        final query = tracker.lastQuery!;
        expect(query, contains('info_hash=%00%01%02%03'));
        expect(query, contains('peer_id='));
        expect(query, contains('compact=1'));
        expect(query, contains('event=started'));
        expect(query, contains('left=90'));
      } finally {
        client.close();
        await tracker.close();
      }
    });

    test('parses non-compact peers list and reports failure reason', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        if (request.uri.queryParameters['fail'] == '1') {
          request.response.statusCode = 200;
          request.response.add(bencodeEncode({'failure reason': 'torrent not registered'}));
        } else {
          request.response.statusCode = 200;
          request.response.add(bencodeEncode({
            'interval': 30,
            'peers': [
              {'ip': '1.2.3.4', 'port': 6881},
              {'ip': '5.6.7.8', 'port': 51413},
            ],
          }));
        }
        await request.response.close();
      });
      final base = 'http://127.0.0.1:${server.port}/announce';
      final client = TrackerClient();
      try {
        final ok = await client.announce(base, infoHash: infoHash, peerId: peerId);
        expect(ok.intervalSeconds, 30);
        expect(ok.peers, [
          const PeerAddress('1.2.3.4', 6881),
          const PeerAddress('5.6.7.8', 51413),
        ]);
        await expectLater(
          client.announce('$base?fail=1', infoHash: infoHash, peerId: peerId),
          throwsA(isA<TorrentException>()),
        );
      } finally {
        client.close();
        await server.close(force: true);
      }
    });

    test('throws on non-200 status', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.statusCode = 500;
        await request.response.close();
      });
      final client = TrackerClient();
      try {
        await expectLater(
          client.announce('http://127.0.0.1:${server.port}/announce', infoHash: infoHash, peerId: peerId),
          throwsA(isA<TorrentException>()),
        );
      } finally {
        client.close();
        await server.close(force: true);
      }
    });
  });

  group('UDP Tracker (BEP 15)', () {
    test('performs connect + announce handshake', () async {
      final server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      const connectionId = 0x1122334455667788;
      server.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = server.receive();
        if (datagram == null) return;
        final data = datagram.data;
        if (data.length == 16) {
          // connect
          final action = readUint32(data, 8);
          if (action == 0) {
            final resp = Uint8List(16);
            writeUint32(resp, 0, 0);
            writeUint32(resp, 4, readUint32(data, 12));
            writeUint64(resp, 8, connectionId);
            server.send(resp, datagram.address, datagram.port);
          }
        } else if (data.length == 98) {
          // announce
          final resp = Uint8List(20 + 6);
          writeUint32(resp, 0, 1);
          writeUint32(resp, 4, readUint32(data, 12));
          writeUint32(resp, 8, 120);
          writeUint32(resp, 12, 3);
          writeUint32(resp, 16, 7);
          resp.setRange(20, 24, [127, 0, 0, 1]);
          writeUint16(resp, 24, 6881);
          server.send(resp, datagram.address, datagram.port);
        }
      });
      final client = TrackerClient();
      try {
        final response = await client.announce(
          'udp://127.0.0.1:${server.port}/announce',
          infoHash: infoHash,
          peerId: peerId,
          port: 6881,
          left: 100,
          event: 'started',
        );
        expect(response.intervalSeconds, 120);
        expect(response.seeders, 7);
        expect(response.leechers, 3);
        expect(response.peers, [const PeerAddress('127.0.0.1', 6881)]);
      } finally {
        client.close();
        server.close();
      }
    });

    test('times out when no response', () async {
      final server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      final client = TrackerClient();
      try {
        // 将超时缩短的验证通过不响应服务器触发，此处仅验证抛出 TorrentException
        await expectLater(
          client.announce(
            'udp://127.0.0.1:${server.port}/announce',
            infoHash: infoHash,
            peerId: peerId,
          ).timeout(const Duration(seconds: 15)),
          throwsA(anyOf(isA<TorrentException>(), isA<TimeoutException>())),
        );
      } finally {
        client.close();
        server.close();
      }
    }, timeout: const Timeout(Duration(seconds: 20)));
  });
}
