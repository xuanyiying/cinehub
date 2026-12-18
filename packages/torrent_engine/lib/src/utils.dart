import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// 简单位域（按 MSB 优先排列），与 BitTorrent 协议一致。
class Bitfield {
  Bitfield(this.length) : _bytes = Uint8List((length + 7) >> 3);

  Bitfield.fromBytes(this.length, List<int> bytes)
      : _bytes = Uint8List((length + 7) >> 3) {
    final copyLen = bytes.length < _bytes.length ? bytes.length : _bytes.length;
    _bytes.setRange(0, copyLen, bytes);
    final spare = length & 7;
    if (spare != 0 && _bytes.isNotEmpty) {
      _bytes[_bytes.length - 1] &= (0xff << (8 - spare)) & 0xff;
    }
  }

  final int length;
  final Uint8List _bytes;

  bool get(int index) {
    if (index < 0 || index >= length) return false;
    return (_bytes[index >> 3] & (0x80 >> (index & 7))) != 0;
  }

  void set(int index) {
    if (index < 0 || index >= length) return;
    _bytes[index >> 3] |= 0x80 >> (index & 7);
  }

  int get count {
    var result = 0;
    for (var i = 0; i < length; i++) {
      if (get(i)) result++;
    }
    return result;
  }

  bool containsAll(Iterable<int> indexes) {
    for (final i in indexes) {
      if (!get(i)) return false;
    }
    return true;
  }

  Uint8List toBytes() => Uint8List.fromList(_bytes);
}

/// 生成 20 字节 peer_id：前缀（如 `-CH0001-`）+ 随机字符。
Uint8List generatePeerId([String prefix = '-CH0001-']) {
  const chars = '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
  final random = Random.secure();
  final out = Uint8List(20);
  final prefixBytes = ascii.encode(prefix);
  final plen = prefixBytes.length > 20 ? 20 : prefixBytes.length;
  out.setRange(0, plen, prefixBytes);
  for (var i = plen; i < 20; i++) {
    out[i] = chars.codeUnitAt(random.nextInt(chars.length));
  }
  return out;
}

const String _hexChars = '0123456789abcdef';

String hexEncode(List<int> bytes) {
  final buffer = StringBuffer();
  for (final b in bytes) {
    buffer.write(_hexChars[(b >> 4) & 0x0f]);
    buffer.write(_hexChars[b & 0x0f]);
  }
  return buffer.toString();
}

Uint8List? hexDecode(String input) {
  final text = input.trim();
  if (text.length.isOdd) return null;
  final out = Uint8List(text.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    final high = _hexValue(text.codeUnitAt(i * 2));
    final low = _hexValue(text.codeUnitAt(i * 2 + 1));
    if (high < 0 || low < 0) return null;
    out[i] = (high << 4) | low;
  }
  return out;
}

int _hexValue(int c) {
  if (c >= 0x30 && c <= 0x39) return c - 0x30;
  if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10;
  if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10;
  return -1;
}

const String _base32Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

Uint8List? base32Decode(String input) {
  final text = input.trim().toUpperCase().replaceAll('=', '');
  final out = <int>[];
  var buffer = 0;
  var bitsLeft = 0;
  for (var i = 0; i < text.length; i++) {
    final value = _base32Alphabet.indexOf(text[i]);
    if (value < 0) return null;
    buffer = (buffer << 5) | value;
    bitsLeft += 5;
    if (bitsLeft >= 8) {
      bitsLeft -= 8;
      out.add((buffer >> bitsLeft) & 0xff);
    }
  }
  return Uint8List.fromList(out);
}

/// 简单可增长的字节缓冲，用于解析 TCP 流。
class ByteAccumulator {
  Uint8List _buffer = Uint8List(0);
  int _length = 0;

  int get length => _length;

  void add(List<int> data) {
    if (data.isEmpty) return;
    if (_length + data.length > _buffer.length) {
      var capacity = _buffer.isEmpty ? 1024 : _buffer.length * 2;
      while (capacity < _length + data.length) {
        capacity *= 2;
      }
      final next = Uint8List(capacity);
      next.setRange(0, _length, _buffer);
      _buffer = next;
    }
    _buffer.setRange(_length, _length + data.length, data);
    _length += data.length;
  }

  Uint8List peek(int offset, int count) {
    return Uint8List.sublistView(_buffer, offset, offset + count);
  }

  Uint8List read(int count) {
    final out = Uint8List.fromList(Uint8List.sublistView(_buffer, 0, count));
    consume(count);
    return out;
  }

  void consume(int count) {
    if (count <= 0) return;
    if (count >= _length) {
      _length = 0;
      return;
    }
    _buffer.setRange(0, _length - count, _buffer, count);
    _length -= count;
  }

  void clear() {
    _length = 0;
  }
}

/// 读取大端无符号整数。
int readUint32(Uint8List data, int offset) {
  return (data[offset] << 24) |
      (data[offset + 1] << 16) |
      (data[offset + 2] << 8) |
      data[offset + 3];
}

/// 读取大端无符号 16 位整数。
int readUint16(Uint8List data, int offset) {
  return (data[offset] << 8) | data[offset + 1];
}

/// 写入大端 32 位整数。
void writeUint32(Uint8List data, int offset, int value) {
  data[offset] = (value >> 24) & 0xff;
  data[offset + 1] = (value >> 16) & 0xff;
  data[offset + 2] = (value >> 8) & 0xff;
  data[offset + 3] = value & 0xff;
}

void writeUint16(Uint8List data, int offset, int value) {
  data[offset] = (value >> 8) & 0xff;
  data[offset + 1] = value & 0xff;
}

/// 写入大端 64 位整数。
void writeUint64(Uint8List data, int offset, int value) {
  final high = (value >> 32) & 0xffffffff;
  final low = value & 0xffffffff;
  writeUint32(data, offset, high);
  writeUint32(data, offset + 4, low);
}

/// 读取大端 64 位整数（本库仅用于不超过 2^63 的非负值）。
int readUint64(Uint8List data, int offset) {
  final high = readUint32(data, offset);
  final low = readUint32(data, offset + 4);
  return (high << 32) | low;
}
