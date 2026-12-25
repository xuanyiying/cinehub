import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'bencode.dart';
import 'torrent_metadata.dart';
import 'utils.dart';

class PeerAddress {
  const PeerAddress(this.host, this.port);

  final String host;
  final int port;

  String get key => '$host:$port';

  @override
  bool operator ==(Object other) =>
      other is PeerAddress && other.host == host && other.port == port;

  @override
  int get hashCode => Object.hash(host, port);

  @override
  String toString() => key;
}

class TrackerResponse {
  const TrackerResponse({
    required this.peers,
    this.intervalSeconds = 1800,
    this.seeders,
    this.leechers,
  });

  final List<PeerAddress> peers;
  final int intervalSeconds;
  final int? seeders;
  final int? leechers;
}

/// 公共 Tracker 兜底列表：许多电影站的磁力链接不含 `tr=` 参数，
/// 缺少这些节点会导致无法发现 peer、元数据一直超时。
const List<String> defaultTrackers = [
  'udp://tracker.opentrackr.org:1337/announce',
  'udp://open.stealth.si:80/announce',
  'udp://tracker-udp.gbitt.info:80/announce',
  'udp://tracker.internetwarriors.net:1337/announce',
  'http://tracker.qu.ax:6969/announce',
];

/// HTTP(S) + UDP（BEP 15）Tracker 客户端。
class TrackerClient {
  TrackerClient({HttpClient? httpClient})
      : _httpClient = httpClient ?? HttpClient() {
    _httpClient.connectionTimeout = const Duration(seconds: 8);
    _httpClient.userAgent = 'CineHub-Torrent/1.0';
  }

  final HttpClient _httpClient;

  Future<TrackerResponse> announce(
    String announceUrl, {
    required Uint8List infoHash,
    required Uint8List peerId,
    int port = 6881,
    int uploaded = 0,
    int downloaded = 0,
    int left = 0,
    String event = '',
    int numWant = 50,
  }) async {
    final uri = Uri.tryParse(announceUrl.trim());
    if (uri == null) throw const TorrentException('Tracker 地址无效');
    switch (uri.scheme.toLowerCase()) {
      case 'http':
      case 'https':
        return _announceHttp(
          uri,
          infoHash: infoHash,
          peerId: peerId,
          port: port,
          uploaded: uploaded,
          downloaded: downloaded,
          left: left,
          event: event,
          numWant: numWant,
        );
      case 'udp':
        return _announceUdp(
          uri,
          infoHash: infoHash,
          peerId: peerId,
          port: port,
          uploaded: uploaded,
          downloaded: downloaded,
          left: left,
          event: event,
          numWant: numWant,
        );
      default:
        throw TorrentException('不支持的 Tracker 协议：${uri.scheme}');
    }
  }

  Future<TrackerResponse> _announceHttp(
    Uri uri, {
    required Uint8List infoHash,
    required Uint8List peerId,
    required int port,
    required int uploaded,
    required int downloaded,
    required int left,
    required String event,
    required int numWant,
  }) async {
    final query = StringBuffer();
    void add(String key, String value) {
      if (query.isNotEmpty) query.write('&');
      query.write('$key=$value');
    }

    add('info_hash', encodeBytesComponent(infoHash));
    add('peer_id', encodeBytesComponent(peerId));
    add('port', '$port');
    add('uploaded', '$uploaded');
    add('downloaded', '$downloaded');
    add('left', '$left');
    add('compact', '1');
    add('numwant', '$numWant');
    if (event.isNotEmpty) add('event', event);

    final base = uri.toString();
    final fullUrl = '$base${base.contains('?') ? '&' : '?'}$query';
    final HttpClientRequest request;
    final HttpClientResponse response;
    final builder = BytesBuilder(copy: false);
    try {
      request = await _httpClient
          .getUrl(Uri.parse(fullUrl))
          .timeout(const Duration(seconds: 10));
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      response =
          await request.close().timeout(const Duration(seconds: 12));
      await for (final chunk in response.timeout(const Duration(seconds: 12))) {
        builder.add(chunk);
      }
    } on TimeoutException {
      throw const TorrentException('Tracker 请求超时');
    } catch (e) {
      throw TorrentException('Tracker 请求失败：$e');
    }
    if (response.statusCode != 200) {
      throw TorrentException('Tracker 返回状态码 ${response.statusCode}');
    }
    final bytes = builder.takeBytes();
    Object? decoded;
    try {
      decoded = bencodeDecode(bytes);
    } catch (_) {
      throw const TorrentException('Tracker 返回数据无法解析');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const TorrentException('Tracker 返回数据结构异常');
    }
    final failure = decoded['failure reason'];
    if (failure is Uint8List) {
      throw TorrentException(
        'Tracker 返回失败：${utf8.decode(failure, allowMalformed: true)}',
      );
    }
    final peers = _parsePeers(decoded['peers']);
    final peers6 = _parsePeers(decoded['peers6'], ipv6: true);
    final merged = <PeerAddress>[];
    final seen = <String>{};
    for (final p in [...peers, ...peers6]) {
      if (seen.add(p.key)) merged.add(p);
    }
    return TrackerResponse(
      peers: merged,
      intervalSeconds: _intOf(decoded['interval']) ?? 1800,
      seeders: _intOf(decoded['complete']),
      leechers: _intOf(decoded['incomplete']),
    );
  }

  Future<TrackerResponse> _announceUdp(
    Uri uri, {
    required Uint8List infoHash,
    required Uint8List peerId,
    required int port,
    required int uploaded,
    required int downloaded,
    required int left,
    required String event,
    required int numWant,
  }) async {
    final host = uri.host;
    final udpPort = uri.hasPort ? uri.port : 80;
    RawDatagramSocket? socket;
    StreamSubscription<RawSocketEvent>? subscription;
    final responses = StreamController<Datagram>.broadcast(sync: true);
    try {
      var address = InternetAddress.tryParse(host);
      if (address == null) {
        final addresses = await InternetAddress.lookup(
          host,
          type: InternetAddressType.IPv4,
        );
        if (addresses.isEmpty) {
          throw TorrentException('无法解析 Tracker 主机：$host');
        }
        address = addresses.first;
      }
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      subscription = socket.listen(
        (event) {
          if (event == RawSocketEvent.read) {
            final datagram = socket?.receive();
            if (datagram != null && !responses.isClosed) {
              responses.add(datagram);
            }
          }
        },
        onError: (Object error) {
          if (!responses.isClosed) responses.addError(error);
        },
      );
      final random = Random();
      // --- Connect ---
      final connectTx = random.nextInt(0x7fffffff);
      final connectReq = Uint8List(16);
      writeUint64(connectReq, 0, 0x41727101980);
      writeUint32(connectReq, 8, 0);
      writeUint32(connectReq, 12, connectTx);
      final connectResp = await _udpExchange(
        socket,
        address,
        udpPort,
        connectReq,
        responses,
        connectTx,
      );
      if (connectResp.length < 16) {
        throw const TorrentException('UDP Tracker connect 响应过短');
      }
      final connectAction = readUint32(connectResp, 0);
      if (connectAction == 3) {
        throw const TorrentException('UDP Tracker 拒绝了连接请求');
      }
      if (connectAction != 0 || readUint32(connectResp, 4) != connectTx) {
        throw const TorrentException('UDP Tracker connect 响应无效');
      }
      final connectionId = readUint64(connectResp, 8);

      // --- Announce ---
      final announceTx = random.nextInt(0x7fffffff);
      final req = Uint8List(98);
      writeUint64(req, 0, connectionId);
      writeUint32(req, 8, 1);
      writeUint32(req, 12, announceTx);
      req.setRange(16, 36, infoHash);
      req.setRange(36, 56, peerId);
      writeUint64(req, 56, downloaded);
      writeUint64(req, 64, left);
      writeUint64(req, 72, uploaded);
      const eventCodes = {
        '': 0,
        'completed': 1,
        'started': 2,
        'stopped': 3,
      };
      writeUint32(req, 80, eventCodes[event] ?? 0);
      writeUint32(req, 84, 0);
      writeUint32(req, 88, random.nextInt(0x7fffffff));
      writeUint32(req, 92, numWant <= 0 ? 0xffffffff : numWant);
      writeUint16(req, 96, port);
      final resp = await _udpExchange(
        socket,
        address,
        udpPort,
        req,
        responses,
        announceTx,
      );
      if (resp.length < 20) {
        throw const TorrentException('UDP Tracker announce 响应过短');
      }
      final action = readUint32(resp, 0);
      if (action == 3) {
        throw const TorrentException('UDP Tracker 拒绝了 announce 请求');
      }
      if (action != 1 || readUint32(resp, 4) != announceTx) {
        throw const TorrentException('UDP Tracker announce 响应无效');
      }
      final interval = readUint32(resp, 8);
      final leechers = readUint32(resp, 12);
      final seeders = readUint32(resp, 16);
      final peers = _parseCompactPeers(
        Uint8List.sublistView(resp, 20),
        ipv6: false,
      );
      return TrackerResponse(
        peers: peers,
        intervalSeconds: interval == 0 ? 1800 : interval,
        seeders: seeders,
        leechers: leechers,
      );
    } on TorrentException {
      rethrow;
    } on TimeoutException {
      throw const TorrentException('UDP Tracker 请求超时');
    } catch (e) {
      throw TorrentException('UDP Tracker 请求失败：$e');
    } finally {
      await subscription?.cancel();
      if (!responses.isClosed) await responses.close();
      socket?.close();
    }
  }

  Future<Uint8List> _udpExchange(
    RawDatagramSocket socket,
    InternetAddress address,
    int port,
    Uint8List request,
    StreamController<Datagram> responses,
    int transactionId,
  ) async {
    // 只接受来自目标 Tracker 且 transactionId 匹配的响应，并做有限重试。
    final matching = responses.stream.where(
      (d) =>
          d.port == port &&
          d.address.address == address.address &&
          d.data.length >= 8 &&
          readUint32(d.data, 4) == transactionId,
    );
    for (var attempt = 0; attempt < 2; attempt++) {
      final future = matching.first.timeout(const Duration(seconds: 3));
      socket.send(request, address, port);
      try {
        return (await future).data;
      } on TimeoutException {
        if (attempt == 1) rethrow;
      }
    }
    throw const TorrentException('UDP Tracker 请求超时');
  }

  List<PeerAddress> _parsePeers(Object? raw, {bool ipv6 = false}) {
    if (raw == null) return const [];
    if (raw is Uint8List) return _parseCompactPeers(raw, ipv6: ipv6);
    if (raw is List) {
      final result = <PeerAddress>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final hostRaw = item['ip'];
        final port = _intOf(item['port']);
        String? host;
        if (hostRaw is Uint8List) {
          host = utf8.decode(hostRaw, allowMalformed: true);
        } else if (hostRaw is String) {
          host = hostRaw;
        }
        if (host != null && host.isNotEmpty && port != null && port > 0) {
          result.add(PeerAddress(host, port));
        }
      }
      return result;
    }
    return const [];
  }

  List<PeerAddress> _parseCompactPeers(Uint8List bytes, {required bool ipv6}) {
    final step = ipv6 ? 18 : 6;
    final result = <PeerAddress>[];
    for (var i = 0; i + step <= bytes.length; i += step) {
      if (ipv6) {
        try {
          final address = InternetAddress.fromRawAddress(
            Uint8List.sublistView(bytes, i, i + 16),
          );
          final port = (bytes[i + 16] << 8) | bytes[i + 17];
          if (port > 0) result.add(PeerAddress(address.address, port));
        } catch (_) {
          // 忽略非法地址
        }
      } else {
        final host = '${bytes[i]}.${bytes[i + 1]}.${bytes[i + 2]}.${bytes[i + 3]}';
        final port = (bytes[i + 4] << 8) | bytes[i + 5];
        if (port > 0) result.add(PeerAddress(host, port));
      }
    }
    return result;
  }

  static int? _intOf(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return null;
  }

  void close() {
    _httpClient.close(force: true);
  }
}

/// 按字节进行 URL 百分号编码（用于 info_hash / peer_id）。
String encodeBytesComponent(List<int> bytes) {
  final buffer = StringBuffer();
  for (final b in bytes) {
    buffer.write('%');
    buffer.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}
