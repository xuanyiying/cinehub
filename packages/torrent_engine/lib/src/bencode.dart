import 'dart:convert';
import 'dart:typed_data';

class BencodeException implements Exception {
  const BencodeException(this.message);

  final String message;

  @override
  String toString() => 'BencodeException: $message';
}

/// 解析后的 bencode 单值及其结束位置。
class BencodeSlice {
  const BencodeSlice(this.value, this.end);

  final Object? value;
  final int end;
}

/// 解析 bencode 字节数据。
///
/// 字节串解码为 [Uint8List]，整数为 [int]，列表为 `List<dynamic>`，
/// 字典为 `Map<String, dynamic>`（键按 UTF-8 解码）。
Object? bencodeDecode(List<int> data) {
  final bytes = data is Uint8List ? data : Uint8List.fromList(data);
  final parser = _Parser(bytes);
  final value = parser.parseValue();
  if (parser.pos != bytes.length) {
    throw BencodeException('多余数据：期望结束位置 ${bytes.length}，实际 ${parser.pos}');
  }
  return value;
}

/// 从 [start] 位置解析一个 bencode 值，并返回其结束位置。
BencodeSlice bencodeDecodeAt(Uint8List data, int start) {
  final parser = _Parser(data)..pos = start;
  final value = parser.parseValue();
  return BencodeSlice(value, parser.pos);
}

/// 计算从 [start] 开始的一个 bencode 值的结束偏移。
int bencodeValueEnd(Uint8List data, int start) {
  final parser = _Parser(data)..pos = start;
  parser.skipValue();
  return parser.pos;
}

/// 编码为 bencode 字节。
Uint8List bencodeEncode(Object? value) {
  final builder = BytesBuilder(copy: false);
  _encode(value, builder);
  return builder.takeBytes();
}

void _encode(Object? value, BytesBuilder out) {
  if (value is int) {
    out.add(ascii.encode('i${value}e'));
  } else if (value is String) {
    final bytes = utf8.encode(value);
    out.add(ascii.encode('${bytes.length}:'));
    out.add(bytes);
  } else if (value is Uint8List) {
    out.add(ascii.encode('${value.length}:'));
    out.add(value);
  } else if (value is List<int>) {
    final bytes = Uint8List.fromList(value);
    out.add(ascii.encode('${bytes.length}:'));
    out.add(bytes);
  } else if (value is List) {
    out.addByte(0x6c); // l
    for (final item in value) {
      _encode(item, out);
    }
    out.addByte(0x65); // e
  } else if (value is Map) {
    out.addByte(0x64); // d
    final keys = value.keys.map((k) => k.toString()).toList()
      ..sort((a, b) => _compareBytes(utf8.encode(a), utf8.encode(b)));
    for (final key in keys) {
      final keyBytes = utf8.encode(key);
      out.add(ascii.encode('${keyBytes.length}:'));
      out.add(keyBytes);
      _encode(value[key], out);
    }
    out.addByte(0x65); // e
  } else {
    throw BencodeException('不支持的类型：${value.runtimeType}');
  }
}

int _compareBytes(List<int> a, List<int> b) {
  final len = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < len; i++) {
    if (a[i] != b[i]) return a[i] - b[i];
  }
  return a.length - b.length;
}

/// 从 `.torrent` 文件字节中提取原始 `info` 字典字节（用于计算 info_hash）。
Uint8List? findInfoDictionaryRaw(Uint8List data) {
  if (data.isEmpty || data[0] != 0x64) return null;
  final parser = _Parser(data)..pos = 1;
  while (parser.pos < data.length && data[parser.pos] != 0x65) {
    final keyBytes = parser.parseBytes();
    final key = utf8.decode(keyBytes, allowMalformed: true);
    final valueStart = parser.pos;
    parser.skipValue();
    final valueEnd = parser.pos;
    if (key == 'info') {
      if (valueStart >= data.length || data[valueStart] != 0x64) return null;
      return Uint8List.sublistView(data, valueStart, valueEnd);
    }
  }
  return null;
}

class _Parser {
  _Parser(this.data);

  final Uint8List data;
  int pos = 0;

  Object? parseValue() {
    if (pos >= data.length) {
      throw const BencodeException('数据意外结束');
    }
    final c = data[pos];
    if (c == 0x64) return parseDict(); // d
    if (c == 0x6c) return parseList(); // l
    if (c == 0x69) return parseInt(); // i
    if (c >= 0x30 && c <= 0x39) return parseBytes();
    throw BencodeException('位置 $pos 处存在非法字节：0x${c.toRadixString(16)}');
  }

  int parseInt() {
    pos++; // i
    final end = _indexOf(0x65, pos); // e
    if (end == -1) throw const BencodeException('整数缺少结束符');
    final raw = String.fromCharCodes(data.sublist(pos, end));
    if (raw.isEmpty) throw const BencodeException('空整数');
    final value = int.tryParse(raw);
    if (value == null) throw BencodeException('非法整数：$raw');
    pos = end + 1;
    return value;
  }

  Uint8List parseBytes() {
    final colon = _indexOf(0x3a, pos); // :
    if (colon == -1) throw const BencodeException('字节串缺少长度分隔符');
    final lenText = String.fromCharCodes(data.sublist(pos, colon));
    final length = int.tryParse(lenText);
    if (length == null || length < 0) {
      throw BencodeException('非法字节串长度：$lenText');
    }
    final start = colon + 1;
    final end = start + length;
    if (end > data.length) throw const BencodeException('字节串长度超出数据范围');
    pos = end;
    return Uint8List.sublistView(data, start, end);
  }

  List<dynamic> parseList() {
    pos++; // l
    final list = <dynamic>[];
    while (true) {
      if (pos >= data.length) throw const BencodeException('列表缺少结束符');
      if (data[pos] == 0x65) {
        pos++;
        return list;
      }
      list.add(parseValue());
    }
  }

  Map<String, dynamic> parseDict() {
    pos++; // d
    final map = <String, dynamic>{};
    while (true) {
      if (pos >= data.length) throw const BencodeException('字典缺少结束符');
      if (data[pos] == 0x65) {
        pos++;
        return map;
      }
      if (data[pos] < 0x30 || data[pos] > 0x39) {
        throw BencodeException('位置 $pos 处字典键不是字节串');
      }
      final keyBytes = parseBytes();
      final key = utf8.decode(keyBytes, allowMalformed: true);
      map[key] = parseValue();
    }
  }

  void skipValue() {
    if (pos >= data.length) throw const BencodeException('数据意外结束');
    final c = data[pos];
    if (c == 0x69) {
      final end = _indexOf(0x65, pos + 1);
      if (end == -1) throw const BencodeException('整数缺少结束符');
      pos = end + 1;
    } else if (c == 0x6c || c == 0x64) {
      final terminator = c == 0x6c ? 0x65 : 0x65;
      pos++;
      while (true) {
        if (pos >= data.length) throw const BencodeException('容器缺少结束符');
        if (data[pos] == terminator) {
          pos++;
          return;
        }
        if (c == 0x64) {
          // 跳过键
          skipValue();
        }
        skipValue();
      }
    } else if (c >= 0x30 && c <= 0x39) {
      final colon = _indexOf(0x3a, pos);
      if (colon == -1) throw const BencodeException('字节串缺少长度分隔符');
      final length = int.tryParse(String.fromCharCodes(data.sublist(pos, colon)));
      if (length == null || length < 0) {
        throw BencodeException('非法字节串长度');
      }
      pos = colon + 1 + length;
      if (pos > data.length) throw const BencodeException('字节串长度超出数据范围');
    } else {
      throw BencodeException('位置 $pos 处存在非法字节：0x${c.toRadixString(16)}');
    }
  }

  int _indexOf(int byte, int from) {
    for (var i = from; i < data.length; i++) {
      if (data[i] == byte) return i;
    }
    return -1;
  }
}
