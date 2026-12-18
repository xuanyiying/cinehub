import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:test/test.dart';
import 'package:torrent_engine/torrent_engine.dart';

import 'test_helpers.dart';

void main() {
  group('TorrentMetadata', () {
    test('parses single-file torrent and computes info hash', () {
      final data = makeTestData();
      final bytes = torrentBytesFor(
        data,
        name: 'movie.mp4',
        trackers: ['http://t1.example/announce', 'udp://t2.example:80/announce'],
      );
      final parsed = TorrentFileMetadata.parse(bytes);
      expect(parsed.info.name, 'movie.mp4');
      expect(parsed.info.totalLength, data.content.length);
      expect(parsed.info.pieceLength, data.pieceLength);
      expect(parsed.info.pieceCount, data.pieceCount);
      expect(parsed.info.files, hasLength(1));
      expect(parsed.info.files.first.name, 'movie.mp4');
      expect(parsed.info.files.first.offset, 0);
      expect(parsed.info.infoHashHex, hasLength(40));
      expect(
        parsed.info.infoHash,
        equals(Uint8List.fromList(crypto.sha1.convert(parsed.info.infoBytes).bytes)),
      );
      expect(parsed.trackers, ['http://t1.example/announce', 'udp://t2.example:80/announce']);
      expect(parsed.info.pieceLengthAt(data.pieceCount - 1), data.content.length - (data.pieceCount - 1) * data.pieceLength);
      expect(parsed.info.pieceHash(0), equals(Uint8List.sublistView(data.piecesHashes, 0, 20)));
    });

    test('parses multi-file torrent with offsets and file lookup', () {
      final info = <String, Object>{
        'name': 'collection',
        'piece length': 16384,
        'pieces': Uint8List(40), // 2 个分片
        'files': [
          {'length': 10000, 'path': ['sub', 'a.txt']},
          {'length': 22768, 'path': ['b.mp4']},
        ],
      };
      final bytes = bencodeEncode({
        'announce': 'http://tracker.example/announce',
        'info': info,
      });
      final parsed = TorrentFileMetadata.parse(bytes);
      final meta = parsed.info;
      expect(meta.files, hasLength(2));
      expect(meta.files[0].path, ['sub', 'a.txt']);
      expect(meta.files[0].offset, 0);
      expect(meta.files[1].name, 'b.mp4');
      expect(meta.files[1].offset, 10000);
      expect(meta.totalLength, 32768);
      expect(meta.pieceCount, 2);
      expect(meta.pieceLengthAt(1), 16384);
      expect(meta.fileAt(0)!.name, 'sub/a.txt');
      expect(meta.fileAt(9999)!.name, 'sub/a.txt');
      expect(meta.fileAt(10000)!.name, 'b.mp4');
      expect(meta.fileAt(32767)!.name, 'b.mp4');
      expect(meta.fileAt(32768), isNull);
      expect(meta.infoHashHex, hasLength(40));
    });

    test('rejects mismatched piece count and invalid info bytes', () {
      final info = <String, Object>{
        'name': 'bad.bin',
        'piece length': 16384,
        'pieces': Uint8List(20),
        'length': 100000,
      };
      final bytes = bencodeEncode({'info': info});
      expect(() => TorrentFileMetadata.parse(bytes), throwsA(isA<TorrentException>()));
      expect(() => TorrentMetadata.fromInfoBytes(Uint8List.fromList([0x64, 0x65])), throwsA(isA<TorrentException>()));
      expect(
        () => TorrentMetadata.fromInfoBytes(
          findInfoDictionaryRaw(torrentBytesFor(makeTestData()))!,
          expectedInfoHash: Uint8List(20),
        ),
        throwsA(isA<TorrentException>()),
      );
    });
  });

  group('MagnetLink', () {
    test('parses hex btih with trackers and display name', () {
      final hashHex = '0123456789abcdef0123456789abcdef01234567';
      final magnet = MagnetLink.tryParse(
        'magnet:?xt=urn:btih:$hashHex&dn=My%20Movie&tr=http%3A%2F%2Ft.example%2Fannounce&tr=udp%3A%2F%2Fu.example%3A80',
      );
      expect(magnet, isNotNull);
      expect(magnet!.infoHashHex, hashHex);
      expect(magnet.displayName, 'My Movie');
      expect(magnet.trackers, ['http://t.example/announce', 'udp://u.example:80']);
      final uri = magnet.toUri();
      final roundTrip = MagnetLink.tryParse(uri)!;
      expect(roundTrip.infoHashHex, hashHex);
      expect(roundTrip.displayName, 'My Movie');
      expect(roundTrip.trackers, magnet.trackers);
    });

    test('parses base32 btih', () {
      final raw = Uint8List.fromList(List.generate(20, (i) => i * 7 & 0xff));
      final hashHex = hexEncode(raw);
      // 将 20 字节转为 base32 字符串
      const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
      var buffer = 0;
      var bits = 0;
      final out = StringBuffer();
      for (final b in raw) {
        buffer = (buffer << 8) | b;
        bits += 8;
        while (bits >= 5) {
          bits -= 5;
          out.write(alphabet[(buffer >> bits) & 31]);
        }
      }
      if (bits > 0) out.write(alphabet[(buffer << (5 - bits)) & 31]);
      final magnet = MagnetLink.tryParse('magnet:?xt=urn:btih:$out');
      expect(magnet, isNotNull);
      expect(magnet!.infoHashHex, hashHex);
    });

    test('rejects invalid magnet', () {
      expect(MagnetLink.tryParse('http://example.com'), isNull);
      expect(MagnetLink.tryParse('magnet:?dn=abc'), isNull);
      expect(MagnetLink.tryParse('magnet:?xt=urn:btih:1234'), isNull);
    });
  });

  group('Bitfield', () {
    test('set/get/count and spare bit masking', () {
      final bf = Bitfield(10);
      expect(bf.count, 0);
      bf.set(0);
      bf.set(9);
      expect(bf.get(0), isTrue);
      expect(bf.get(1), isFalse);
      expect(bf.get(9), isTrue);
      expect(bf.get(10), isFalse);
      expect(bf.count, 2);
      final bytes = bf.toBytes();
      expect(bytes, hasLength(2));
      expect(bytes[0], 0x80);
      expect(bytes[1], 0x40);

      final fromBytes = Bitfield.fromBytes(10, [0xff, 0xff]);
      expect(fromBytes.count, 10);
      expect(fromBytes.get(9), isTrue);
    });
  });
}
