import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:torrent_engine/torrent_engine.dart';

void main() {
  group('MemoryTorrentStorage', () {
    test('read/write in bounds', () async {
      final meta = TorrentMetadata.fromInfoBytes(
        bencodeEncode({
          'name': 'a.bin',
          'piece length': 16384,
          'pieces': Uint8List(20),
          'length': 1000,
        }),
      );
      final storage = MemoryTorrentStorage();
      await storage.open(meta);
      await storage.write(100, Uint8List.fromList([1, 2, 3, 4]));
      final data = await storage.read(99, 6);
      expect(data, [0, 1, 2, 3, 4, 0]);
      expect(() => storage.read(999, 2), throwsA(isA<RangeError>()));
      await storage.close();
    });
  });

  group('FileTorrentStorage', () {
    late Directory tempDir;
    late TorrentMetadata metadata;
    // 文件1: 10000 字节, 文件2: 25000 字节
    final file1 = List<int>.generate(10000, (i) => (i * 3 + 1) & 0xff);
    final file2 = List<int>.generate(25000, (i) => (i * 5 + 9) & 0xff);
    final all = [...file1, ...file2];

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('torrent_storage_test_');
      final pieceBytes = <int>[];
      for (var offset = 0; offset < all.length; offset += 16384) {
        // 本测试只验证存储读写，分片哈希用占位值
        pieceBytes.addAll(Uint8List(20));
      }
      metadata = TorrentMetadata.fromInfoBytes(
        bencodeEncode({
          'name': 'pack',
          'piece length': 16384,
          'pieces': Uint8List.fromList(pieceBytes),
          'files': [
            {'length': 10000, 'path': ['dir', 'one.bin']},
            {'length': 25000, 'path': ['two.bin']},
          ],
        }),
      );
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('writes and reads across file boundaries with sparse holes', () async {
      final storage = FileTorrentStorage(tempDir.path);
      await storage.open(metadata);

      // 跨文件边界写入：偏移 9000，长度 4000（跨越 10000 边界）
      final chunk = Uint8List.fromList(all.sublist(9000, 13000));
      await storage.write(9000, chunk);

      // 验证两个底层文件均被创建
      expect(File('${tempDir.path}/dir/one.bin').existsSync(), isTrue);
      expect(File('${tempDir.path}/two.bin').existsSync(), isTrue);

      // 读取跨边界数据
      final read = await storage.read(9000, 4000);
      expect(read, equals(chunk));

      // 跨越多个分段读取（包含未写入的 0 区域与已写入区域）
      final full = await storage.read(0, 12000);
      expect(full.sublist(0, 9000).every((b) => b == 0), isTrue);
      expect(full.sublist(9000, 12000), equals(all.sublist(9000, 12000)));

      // 原文件内容校验
      final disk1 = await File('${tempDir.path}/dir/one.bin').readAsBytes();
      expect(disk1.length, 10000);
      expect(disk1.sublist(9000, 10000), equals(all.sublist(9000, 10000)));
      final disk2 = await File('${tempDir.path}/two.bin').readAsBytes();
      expect(disk2.sublist(0, 3000), equals(all.sublist(10000, 13000)));

      await storage.close();
    });

    test('writes out-of-order blocks without append corruption', () async {
      final storage = FileTorrentStorage(tempDir.path);
      await storage.open(metadata);

      final high = Uint8List.fromList(all.sublist(20000, 21000));
      final low = Uint8List.fromList(all.sublist(0, 1000));
      await storage.write(20000, high);
      await storage.write(0, low);

      expect(await storage.read(20000, 1000), equals(high));
      expect(await storage.read(0, 1000), equals(low));
      await storage.close();
    });

    test('full write then read equals original data', () async {
      final storage = FileTorrentStorage(tempDir.path);
      await storage.open(metadata);
      var offset = 0;
      while (offset < all.length) {
        final end = offset + 16384 < all.length ? offset + 16384 : all.length;
        await storage.write(offset, Uint8List.fromList(all.sublist(offset, end)));
        offset = end;
      }
      final read = await storage.read(0, all.length);
      expect(read, equals(all));
      await storage.flush();
      await storage.close();
    });
  });
}
