import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'magnet.dart';
import 'storage.dart';
import 'torrent_metadata.dart';
import 'torrent_session.dart';
import 'utils.dart';

/// 种子引擎入口：负责把磁力链接 / .torrent 文件 / 下载地址转换为 [TorrentSession]。
class TorrentEngine {
  TorrentEngine({
    this.peerIdPrefix = '-CH0001-',
    this.downloadRoot,
    this.extraTrackers = const [],
    this.includeDefaultTrackers = true,
  });

  final String peerIdPrefix;
  final String? downloadRoot;
  final List<String> extraTrackers;
  final bool includeDefaultTrackers;

  /// 打开种子来源并返回会话（默认自动开始）。
  ///
  /// [source] 支持：
  /// - `magnet:?xt=urn:btih:...` 磁力链接
  /// - `http(s)://.../xxx.torrent` 下载地址
  /// - 本地 `.torrent` 文件路径或 `file://` URI
  Future<TorrentSession> open(
    String source, {
    TorrentStorageBuilder? storageBuilder,
    String? downloadRoot,
    bool autoStart = true,
  }) async {
    final trimmed = source.trim();
    if (trimmed.isEmpty) {
      throw const TorrentException('种子来源为空');
    }
    if (trimmed.toLowerCase().startsWith('magnet:')) {
      final magnet = MagnetLink.tryParse(trimmed);
      if (magnet == null) {
        throw const TorrentException('无效的磁力链接');
      }
      return openMagnet(
        magnet,
        storageBuilder: storageBuilder,
        downloadRoot: downloadRoot,
        autoStart: autoStart,
      );
    }
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      final bytes = await _downloadTorrentBytes(trimmed);
      return openBytes(
        bytes,
        storageBuilder: storageBuilder,
        downloadRoot: downloadRoot,
        autoStart: autoStart,
      );
    }
    var path = trimmed;
    if (path.startsWith('file://')) {
      try {
        path = Uri.parse(path).toFilePath();
      } catch (_) {}
    }
    final file = File(path);
    if (await file.exists()) {
      return openBytes(
        await file.readAsBytes(),
        storageBuilder: storageBuilder,
        downloadRoot: downloadRoot,
        autoStart: autoStart,
      );
    }
    throw const TorrentException(
      '无法识别的种子来源：请提供磁力链接、.torrent 文件路径或下载地址',
    );
  }

  /// 打开磁力链接：先通过 BEP 9 获取元数据，再开始下载。
  Future<TorrentSession> openMagnet(
    MagnetLink magnet, {
    TorrentStorageBuilder? storageBuilder,
    String? downloadRoot,
    bool autoStart = true,
  }) async {
    final session = TorrentSession.createFromMagnet(
      magnet,
      peerId: generatePeerId(peerIdPrefix),
      storageBuilder: storageBuilder ??
          (meta) => FileTorrentStorage(
                _sessionDirectory(meta.infoHashHex, downloadRoot),
              ),
      extraTrackers: extraTrackers,
      includeDefaultTrackers: includeDefaultTrackers,
    );
    if (autoStart) await session.start();
    return session;
  }

  /// 直接使用 `.torrent` 文件字节创建会话。
  Future<TorrentSession> openBytes(
    Uint8List torrentBytes, {
    TorrentStorageBuilder? storageBuilder,
    String? downloadRoot,
    bool autoStart = true,
  }) async {
    final parsed = TorrentFileMetadata.parse(torrentBytes);
    final session = await TorrentSession.createWithMetadata(
      infoBytes: parsed.info.infoBytes,
      trackers: parsed.trackers,
      peerId: generatePeerId(peerIdPrefix),
      storageBuilder: storageBuilder ??
          (meta) => FileTorrentStorage(
                _sessionDirectory(meta.infoHashHex, downloadRoot),
              ),
      extraTrackers: extraTrackers,
      includeDefaultTrackers: includeDefaultTrackers,
    );
    if (autoStart) await session.start();
    return session;
  }

  String _sessionDirectory(String hash, String? overrideRoot) {
    var root = overrideRoot ?? downloadRoot ?? Directory.systemTemp.path;
    if (root.endsWith('/') || root.endsWith(Platform.pathSeparator)) {
      root = root.substring(0, root.length - 1);
    }
    return '$root${Platform.pathSeparator}cinehub_torrents${Platform.pathSeparator}$hash';
  }

  Future<Uint8List> _downloadTorrentBytes(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(Uri.parse(url)).timeout(
            const Duration(seconds: 10),
          );
      request.headers.set(HttpHeaders.userAgentHeader, 'CineHub-Torrent/1.0');
      final response = await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw TorrentException('下载种子文件失败：HTTP ${response.statusCode}');
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 20))) {
        builder.add(chunk);
        if (builder.length > 20 * 1024 * 1024) {
          throw const TorrentException('种子文件过大');
        }
      }
      return builder.takeBytes();
    } on TorrentException {
      rethrow;
    } on TimeoutException {
      throw const TorrentException('下载种子文件超时');
    } catch (e) {
      throw TorrentException('下载种子文件失败：$e');
    } finally {
      client.close(force: true);
    }
  }
}
