import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:torrent_engine/torrent_engine.dart';

void main() {
  group('bencode', () {
    test('encode sorts dictionary keys and round-trips', () {
      final data = <String, Object>{
        'z': 42,
        'a': 'hello',
        'bin': Uint8List.fromList([0, 1, 2, 255]),
        'list': [1, -2, 'x'],
        'nested': {'k': 'v'},
      };
      final encoded = bencodeEncode(data);
      expect(latin1.decode(encoded).startsWith('d'), isTrue);
      final decoded = bencodeDecode(encoded) as Map<String, dynamic>;
      expect(decoded['z'], 42);
      expect(utf8.decode(decoded['a'] as Uint8List), 'hello');
      expect(decoded['bin'], Uint8List.fromList([0, 1, 2, 255]));
      expect(decoded['list'], hasLength(3));
      expect((decoded['list'] as List)[0], 1);
      expect((decoded['nested'] as Map)['k'], isA<Uint8List>());
    });

    test('canonical dictionary ordering', () {
      final encoded = bencodeEncode({'b': 2, 'a': 1});
      expect(ascii.decode(encoded), 'd1:ai1e1:bi2ee');
    });

    test('negative and zero integers', () {
      expect(bencodeDecode(ascii.encode('i0e')), 0);
      expect(bencodeDecode(ascii.encode('i-15e')), -15);
    });

    test('invalid inputs throw BencodeException', () {
      expect(() => bencodeDecode(ascii.encode('i12')), throwsA(isA<BencodeException>()));
      expect(() => bencodeDecode(ascii.encode('5:abc')), throwsA(isA<BencodeException>()));
      expect(() => bencodeDecode(ascii.encode('i1ei2e')), throwsA(isA<BencodeException>()));
      expect(() => bencodeDecode(ascii.encode('x')), throwsA(isA<BencodeException>()));
      expect(() => bencodeEncode(3.14), throwsA(isA<BencodeException>()));
    });

    test('bencodeDecodeAt and bencodeValueEnd', () {
      final payload = Uint8List.fromList([
        ...bencodeEncode({'msg_type': 1, 'piece': 2}),
        ...'rawdata'.codeUnits,
      ]);
      final slice = bencodeDecodeAt(payload, 0);
      expect(slice.value, isA<Map<String, dynamic>>());
      expect((slice.value as Map)['piece'], 2);
      expect(String.fromCharCodes(payload.sublist(slice.end)), 'rawdata');
      expect(slice.end, bencodeValueEnd(payload, 0));
    });

    test('findInfoDictionaryRaw extracts exact info bytes', () {
      final info = bencodeEncode({
        'name': 'test.txt',
        'length': 10,
        'piece length': 16,
        'pieces': Uint8List(20),
      });
      final full = bencodeEncode({
        'announce': 'http://tracker.example/announce',
        'info': {'name': 'test.txt', 'length': 10, 'piece length': 16, 'pieces': Uint8List(20)},
      });
      final extracted = findInfoDictionaryRaw(full);
      expect(extracted, isNotNull);
      // 重新编码得到的 info 字典字节应与提取结果一致（键已排序）
      expect(extracted, equals(info));
      expect(findInfoDictionaryRaw(ascii.encode('i1e')), isNull);
    });
  });
}
