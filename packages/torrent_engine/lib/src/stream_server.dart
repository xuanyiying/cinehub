import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'torrent_metadata.dart';

typedef RangeWaiter = Future<void> Function(int offset, int length);
typedef RangeReader = Future<Uint8List> Function(int offset, int length);
typedef FileInfoLookup = TorrentFileInfo? Function(int fileIndex);

/// 本地 HTTP 流媒体服务：支持 Range 请求，按需等待种子数据分片就绪后返回。
class TorrentStreamServer {
  TorrentStreamServer({
    required this.waitForRange,
    required this.readRange,
    required this.fileAt,
    required this.isClosed,
    this.waitTimeout = const Duration(seconds: 90),
  });

  final RangeWaiter waitForRange;
  final RangeReader readRange;
  final FileInfoLookup fileAt;
  final bool Function() isClosed;
  final Duration waitTimeout;

  HttpServer? _server;

  Future<int> ensureStarted() async {
    if (_server != null) return _server!.port;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen(_handleRequest);
    return server.port;
  }

  Future<void> close() async {
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  static const int _chunkSize = 64 * 1024;

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    try {
      if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        await response.close();
        return;
      }
      final segments = request.uri.pathSegments;
      if (segments.length != 2 || segments[0] != 'stream') {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      final index = int.tryParse(segments[1]);
      final file = index == null ? null : fileAt(index);
      if (file == null || file.length <= 0) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }

      final total = file.length;
      var start = 0;
      var end = total - 1;
      var partial = false;
      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
        final spec = rangeHeader.substring(6).split(',').first.trim();
        final dash = spec.indexOf('-');
        if (dash != -1) {
          final startText = spec.substring(0, dash).trim();
          final endText = spec.substring(dash + 1).trim();
          if (startText.isEmpty) {
            final suffix = int.tryParse(endText) ?? 0;
            if (suffix > 0) {
              start = math.max(0, total - suffix);
              end = total - 1;
              partial = true;
            }
          } else {
            final parsedStart = int.tryParse(startText);
            if (parsedStart != null && parsedStart >= 0 && parsedStart < total) {
              start = parsedStart;
              final parsedEnd = endText.isEmpty ? null : int.tryParse(endText);
              end = parsedEnd == null
                  ? total - 1
                  : math.min(parsedEnd, total - 1);
              partial = true;
            }
          }
        }
      }

      if (partial && start > end) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers
            .set(HttpHeaders.contentRangeHeader, 'bytes */$total');
        await response.close();
        return;
      }

      final length = end - start + 1;
      response.statusCode = partial ? HttpStatus.partialContent : HttpStatus.ok;
      response.headers
        ..set(HttpHeaders.contentTypeHeader, contentTypeFor(file.name))
        ..set(HttpHeaders.acceptRangesHeader, 'bytes')
        ..set(HttpHeaders.contentLengthHeader, '$length')
        ..set('cache-control', 'no-store');
      if (partial) {
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/$total',
        );
      }
      if (request.method == 'HEAD') {
        await response.close();
        return;
      }

      var offset = file.offset + start;
      var remaining = length;
      while (remaining > 0) {
        if (isClosed()) {
          break;
        }
        final chunkLength = remaining < _chunkSize ? remaining : _chunkSize;
        await waitForRange(offset, chunkLength).timeout(waitTimeout);
        final data = await readRange(offset, chunkLength);
        response.add(data);
        await response.flush();
        offset += data.length;
        remaining -= data.length;
      }
      await response.close();
    } catch (_) {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  static String contentTypeFor(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.mp4') || lower.endsWith('.m4v')) {
      return 'video/mp4';
    }
    if (lower.endsWith('.mkv')) return 'video/x-matroska';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.avi')) return 'video/x-msvideo';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.ts') || lower.endsWith('.m2ts')) {
      return 'video/mp2t';
    }
    if (lower.endsWith('.flv')) return 'video/x-flv';
    if (lower.endsWith('.mp3')) return 'audio/mpeg';
    if (lower.endsWith('.flac')) return 'audio/flac';
    if (lower.endsWith('.aac')) return 'audio/aac';
    if (lower.endsWith('.m4a')) return 'audio/mp4';
    if (lower.endsWith('.wav')) return 'audio/wav';
    if (lower.endsWith('.srt') || lower.endsWith('.vtt')) {
      return 'text/plain; charset=utf-8';
    }
    return 'application/octet-stream';
  }
}
