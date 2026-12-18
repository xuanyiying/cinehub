import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'bencode.dart';

class TorrentException implements Exception {
  const TorrentException(this.message);

  final String message;

  @override
  String toString() => message;
}

class TorrentFileInfo {
  const TorrentFileInfo({
    required this.path,
    required this.length,
    required this.offset,
  });

  final List<String> path;
  final int length;

  /// 该文件在种子拼接数据中的起始字节偏移。
  final int offset;

  String get name => path.join('/');

  String get extension {
    final dot = name.lastIndexOf('.');
    if (dot == -1 || dot == name.length - 1) return '';
    return name.substring(dot).toLowerCase();
  }
}

class TorrentMetadata {
  TorrentMetadata._({
    required this.infoBytes,
    required this.infoHash,
    required this.name,
    required this.pieceLength,
    required this.totalLength,
    required this.pieces,
    required this.files,
    required this.isPrivate,
  });

  final Uint8List infoBytes;
  final Uint8List infoHash;
  final String name;
  final int pieceLength;
  final int totalLength;
  final Uint8List pieces;
  final List<TorrentFileInfo> files;
  final bool isPrivate;

  int get pieceCount => pieces.length ~/ 20;

  String get infoHashHex {
    const chars = '0123456789abcdef';
    final buffer = StringBuffer();
    for (final b in infoHash) {
      buffer.write(chars[(b >> 4) & 0x0f]);
      buffer.write(chars[b & 0x0f]);
    }
    return buffer.toString();
  }

  int pieceLengthAt(int index) {
    if (index < 0 || index >= pieceCount) {
      throw TorrentException('分片索引越界：$index');
    }
    if (index == pieceCount - 1) {
      return totalLength - (pieceCount - 1) * pieceLength;
    }
    return pieceLength;
  }

  Uint8List pieceHash(int index) {
    if (index < 0 || index >= pieceCount) {
      throw TorrentException('分片索引越界：$index');
    }
    return Uint8List.sublistView(pieces, index * 20, index * 20 + 20);
  }

  /// 根据偏移查找所属文件。
  TorrentFileInfo? fileAt(int offset) {
    for (final file in files) {
      if (offset >= file.offset && offset < file.offset + file.length) {
        return file;
      }
    }
    return null;
  }

  /// 从原始 `info` 字典字节解析元数据并校验 [expectedInfoHash]。
  static TorrentMetadata fromInfoBytes(
    Uint8List infoBytes, {
    Uint8List? expectedInfoHash,
  }) {
    final computed = Uint8List.fromList(crypto.sha1.convert(infoBytes).bytes);
    if (expectedInfoHash != null && !_bytesEqual(computed, expectedInfoHash)) {
      throw const TorrentException('info hash 校验失败');
    }
    final decoded = bencodeDecode(infoBytes);
    if (decoded is! Map<String, dynamic>) {
      throw const TorrentException('种子 info 字典格式错误');
    }
    return _fromInfoMap(decoded, infoBytes, computed);
  }

  static TorrentMetadata _fromInfoMap(
    Map<String, dynamic> info,
    Uint8List infoBytes,
    Uint8List infoHash,
  ) {
    final pieceLength = info['piece length'];
    if (pieceLength is! int || pieceLength <= 0) {
      throw const TorrentException('种子缺少有效的 piece length');
    }
    final piecesRaw = info['pieces'];
    if (piecesRaw is! Uint8List || piecesRaw.length % 20 != 0) {
      throw const TorrentException('种子缺少有效的 pieces');
    }
    final nameRaw = info['name.utf-8'] ?? info['name'];
    final name = _decodeText(nameRaw);
    if (name == null || name.isEmpty) {
      throw const TorrentException('种子缺少名称');
    }

    final files = <TorrentFileInfo>[];
    var totalLength = 0;
    final rawFiles = info['files'];
    if (rawFiles is List) {
      for (final rawFile in rawFiles) {
        if (rawFile is! Map) {
          throw const TorrentException('种子文件列表格式错误');
        }
        final length = rawFile['length'];
        if (length is! int || length < 0) {
          throw const TorrentException('种子文件长度无效');
        }
        final pathRaw = rawFile['path.utf-8'] ?? rawFile['path'];
        if (pathRaw is! List) {
          throw const TorrentException('种子文件路径格式错误');
        }
        final segments = <String>[];
        for (final seg in pathRaw) {
          final text = _decodeText(seg);
          if (text == null || text.isEmpty) {
            throw const TorrentException('种子文件路径存在非法片段');
          }
          segments.add(text);
        }
        if (segments.isEmpty) {
          throw const TorrentException('种子文件路径为空');
        }
        files.add(
          TorrentFileInfo(path: segments, length: length, offset: totalLength),
        );
        totalLength += length;
      }
    } else {
      final length = info['length'];
      if (length is! int || length < 0) {
        throw const TorrentException('种子缺少有效的文件长度');
      }
      files.add(TorrentFileInfo(path: [name], length: length, offset: 0));
      totalLength = length;
    }

    if (totalLength > 0 && files.isEmpty) {
      throw const TorrentException('种子不包含任何文件');
    }
    final expectedPieces = totalLength == 0
        ? 0
        : (totalLength + pieceLength - 1) ~/ pieceLength;
    if (piecesRaw.length ~/ 20 != expectedPieces) {
      throw const TorrentException('种子分片数量与文件总大小不一致');
    }
    final privateValue = info['private'];
    return TorrentMetadata._(
      infoBytes: infoBytes,
      infoHash: infoHash,
      name: name,
      pieceLength: pieceLength,
      totalLength: totalLength,
      pieces: piecesRaw,
      files: files,
      isPrivate: privateValue == 1 || privateValue == true,
    );
  }

  static String? _decodeText(Object? value) {
    if (value == null) return null;
    if (value is Uint8List) return utf8.decode(value, allowMalformed: true);
    if (value is List<int>) return utf8.decode(value, allowMalformed: true);
    return value.toString();
  }

  static bool _bytesEqual(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// `.torrent` 完整描述（info 元数据 + tracker 列表等）。
class TorrentFileMetadata {
  const TorrentFileMetadata({
    required this.info,
    required this.trackers,
    this.comment,
    this.createdBy,
  });

  final TorrentMetadata info;
  final List<String> trackers;
  final String? comment;
  final String? createdBy;

  static TorrentFileMetadata parse(Uint8List bytes) {
    final infoBytes = findInfoDictionaryRaw(bytes);
    if (infoBytes == null) {
      throw const TorrentException('不是有效的种子文件：缺少 info 字典');
    }
    final info = TorrentMetadata.fromInfoBytes(infoBytes);
    Object? root;
    try {
      root = bencodeDecode(bytes);
    } catch (_) {
      root = null;
    }
    final trackers = <String>[];
    if (root is Map<String, dynamic>) {
      void addTracker(Object? value) {
        if (value is! Uint8List) return;
        final url = utf8.decode(value, allowMalformed: true).trim();
        if (url.isEmpty) return;
        final lower = url.toLowerCase();
        if (!lower.startsWith('http://') &&
            !lower.startsWith('https://') &&
            !lower.startsWith('udp://')) {
          return;
        }
        if (!trackers.contains(url)) trackers.add(url);
      }

      addTracker(root['announce']);
      final tiers = root['announce-list'];
      if (tiers is List) {
        for (final tier in tiers) {
          if (tier is List) {
            for (final item in tier) {
              addTracker(item);
            }
          } else {
            addTracker(tier);
          }
        }
      }
    }
    final comment = _text(root is Map<String, dynamic> ? root['comment'] : null);
    final createdBy =
        _text(root is Map<String, dynamic> ? root['created by'] : null);
    return TorrentFileMetadata(
      info: info,
      trackers: trackers,
      comment: comment,
      createdBy: createdBy,
    );
  }

  static String? _text(Object? value) {
    if (value is Uint8List) return utf8.decode(value, allowMalformed: true);
    return null;
  }
}

/// 构造一个新的 `.torrent` 文件（主要用于测试与工具）。
Uint8List buildTorrentBytes({
  required String name,
  required int pieceLength,
  required List<int> piecesSha1,
  int? singleFileLength,
  List<Map<String, Object>>? files,
  List<String> trackers = const [],
  int? private,
}) {
  final piecesBytes = <int>[];
  for (final hash in piecesSha1) {
    if (hash < 0 || hash > 255) {
      throw const TorrentException('分片哈希字节超出范围');
    }
    piecesBytes.add(hash);
  }
  final info = <String, Object>{
    'name': name,
    'piece length': pieceLength,
    'pieces': Uint8List.fromList(piecesBytes),
  };
  if (files != null) {
    info['files'] = files
        .map((f) => {
              'length': f['length'] as int,
              'path': f['path'] ?? [f['name']],
            })
        .toList();
  } else if (singleFileLength != null) {
    info['length'] = singleFileLength;
  } else {
    throw const TorrentException('必须提供 singleFileLength 或 files');
  }
  if (private != null) info['private'] = private;
  final root = <Object, Object>{
    'info': info,
  };
  if (trackers.isNotEmpty) {
    root['announce'] = trackers.first;
    root['announce-list'] = [
      for (final t in trackers) [t],
    ];
  }
  return bencodeEncode(root);
}
