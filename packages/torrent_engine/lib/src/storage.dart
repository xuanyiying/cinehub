import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'torrent_metadata.dart';

/// 种子数据存储抽象。偏移均为种子拼接数据中的绝对偏移。
abstract class TorrentStorage {
  Future<void> open(TorrentMetadata metadata);

  Future<Uint8List> read(int offset, int length);

  Future<void> write(int offset, Uint8List data);

  Future<void> flush();

  Future<void> close();
}

/// 内存存储，主要用于测试。
class MemoryTorrentStorage implements TorrentStorage {
  Uint8List _data = Uint8List(0);

  @override
  Future<void> open(TorrentMetadata metadata) async {
    _data = Uint8List(metadata.totalLength);
  }

  @override
  Future<Uint8List> read(int offset, int length) async {
    if (offset < 0 || length < 0 || offset + length > _data.length) {
      throw RangeError('读取范围超出存储大小');
    }
    return Uint8List.fromList(Uint8List.sublistView(_data, offset, offset + length));
  }

  @override
  Future<void> write(int offset, Uint8List data) async {
    if (offset < 0 || offset + data.length > _data.length) {
      throw RangeError('写入范围超出存储大小');
    }
    _data.setRange(offset, offset + data.length, data);
  }

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {}

  Uint8List get bytes => Uint8List.fromList(_data);
}

/// 文件系统存储：按种子文件结构写入稀疏文件，支持跨文件随机读写。
class FileTorrentStorage implements TorrentStorage {
  FileTorrentStorage(this.baseDir);

  final String baseDir;
  final List<RandomAccessFile> _handles = [];
  List<TorrentFileInfo> _files = const [];
  Future<void> _queue = Future<void>.value();
  bool _closed = false;

  @override
  Future<void> open(TorrentMetadata metadata) async {
    final separator = Platform.pathSeparator;
    final root = baseDir.endsWith(separator) || baseDir.endsWith('/')
        ? baseDir.substring(0, baseDir.length - 1)
        : baseDir;
    for (final file in metadata.files) {
      final segments = file.path
          .map((segment) => segment.replaceAll('/', '_').replaceAll('\\', '_'))
          .where((segment) => segment.isNotEmpty && segment != '.' && segment != '..')
          .toList();
      if (segments.isEmpty) {
        throw const TorrentException('种子文件路径非法');
      }
      final path = [root, ...segments].join(separator);
      final diskFile = File(path);
      await diskFile.parent.create(recursive: true);
      // 必须支持随机写入：append 模式会忽略 setPosition，导致乱序下载的分片写错位置。
      final handle = await diskFile.open(mode: FileMode.write);
      // 预分配稀疏文件长度，保证跨文件偏移读取与断点续传一致。
      await handle.truncate(file.length);
      _handles.add(handle);
    }
    _files = metadata.files;
  }

  Future<T> _locked<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  @override
  Future<Uint8List> read(int offset, int length) {
    return _locked(() async {
      if (_closed) throw const TorrentException('存储已关闭');
      if (offset < 0 || length < 0) throw RangeError('非法读取范围');
      final out = Uint8List(length);
      var remaining = length;
      var currentOffset = offset;
      var outPos = 0;
      while (remaining > 0) {
        final index = _fileIndexAt(currentOffset);
        if (index == -1) throw RangeError('读取偏移超出范围');
        final file = _files[index];
        final inFile = currentOffset - file.offset;
        final available = file.length - inFile;
        final toRead = remaining < available ? remaining : available;
        final handle = _handles[index];
        await handle.setPosition(inFile);
        final bytes = await handle.read(toRead);
        if (bytes.length < toRead) {
          // 稀疏文件尚未写入的部分返回 0
          out.setRange(outPos, outPos + bytes.length, bytes);
        } else {
          out.setRange(outPos, outPos + toRead, bytes);
        }
        currentOffset += toRead;
        outPos += toRead;
        remaining -= toRead;
      }
      return out;
    });
  }

  @override
  Future<void> write(int offset, Uint8List data) {
    return _locked(() async {
      if (_closed) throw const TorrentException('存储已关闭');
      if (offset < 0) throw RangeError('非法写入偏移');
      var remaining = data.length;
      var currentOffset = offset;
      var dataPos = 0;
      while (remaining > 0) {
        final index = _fileIndexAt(currentOffset);
        if (index == -1) throw RangeError('写入偏移超出范围');
        final file = _files[index];
        final inFile = currentOffset - file.offset;
        final available = file.length - inFile;
        final toWrite = remaining < available ? remaining : available;
        final handle = _handles[index];
        await handle.setPosition(inFile);
        await handle.writeFrom(data, dataPos, dataPos + toWrite);
        currentOffset += toWrite;
        dataPos += toWrite;
        remaining -= toWrite;
      }
    });
  }

  int _fileIndexAt(int offset) {
    for (var i = 0; i < _files.length; i++) {
      final file = _files[i];
      if (offset >= file.offset && offset < file.offset + file.length) {
        return i;
      }
    }
    return -1;
  }

  @override
  Future<void> flush() {
    return _locked(() async {
      for (final handle in _handles) {
        try {
          await handle.flush();
        } catch (_) {}
      }
    });
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    await _locked(() async {
      _closed = true;
      for (final handle in _handles) {
        try {
          await handle.close();
        } catch (_) {}
      }
      _handles.clear();
    });
  }
}
