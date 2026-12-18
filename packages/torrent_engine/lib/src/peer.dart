import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'bencode.dart';
import 'tracker.dart' show PeerAddress;
import 'utils.dart';

typedef PeerBitfieldCallback = void Function(Uint8List bitfield);
typedef PeerHaveCallback = void Function(int index);
typedef PeerPieceCallback = void Function(int index, int begin, Uint8List block);
typedef PeerExtendedCallback = void Function(int extId, Uint8List payload);
typedef PeerRequestCallback = void Function(int index, int begin, int length);

/// BitTorrent Peer Wire 协议连接（BEP 3 + BEP 10 扩展握手）。
class PeerConnection {
  PeerConnection({
    required this.address,
    required this.infoHash,
    required this.localPeerId,
    this.enableExtended = true,
    this.onBitfield,
    this.onHave,
    this.onChoke,
    this.onUnchoke,
    this.onPiece,
    this.onExtended,
    this.onRequest,
    this.onDisconnected,
  });

  final PeerAddress address;
  final Uint8List infoHash;
  final Uint8List localPeerId;
  final bool enableExtended;

  final PeerBitfieldCallback? onBitfield;
  final PeerHaveCallback? onHave;
  final void Function()? onChoke;
  final void Function()? onUnchoke;
  final PeerPieceCallback? onPiece;
  final PeerExtendedCallback? onExtended;
  final PeerRequestCallback? onRequest;
  final void Function()? onDisconnected;

  static const String _protocol = 'BitTorrent protocol';

  Socket? _socket;
  StreamSubscription<Uint8List>? _subscription;
  final ByteAccumulator _accumulator = ByteAccumulator();
  final Completer<void> _handshakeCompleter = Completer<void>();
  bool _handshakeDone = false;
  bool _closed = false;
  bool _disconnectNotified = false;
  Timer? _keepAliveTimer;

  bool peerChoking = true;
  bool amChoking = true;
  bool amInterested = false;
  bool peerInterested = false;
  bool supportsExtended = false;
  int? remoteMetadataSize;
  Map<String, int> remoteExtensions = {};

  bool get isClosed => _closed;

  Future<void> connect({Duration timeout = const Duration(seconds: 12)}) async {
    final socket = await Socket.connect(
      address.host,
      address.port,
      timeout: timeout,
    );
    if (_closed) {
      socket.destroy();
      throw TimeoutException('连接已取消');
    }
    _socket = socket;
    socket.done.then<void>((_) {}, onError: (Object _) {});
    _subscription = socket.listen(
      _onData,
      onError: (Object _) => _onSocketClosed(),
      onDone: _onSocketClosed,
      cancelOnError: true,
    );
    final handshake = Uint8List(68);
    handshake[0] = 19;
    handshake.setRange(1, 20, ascii.encode(_protocol));
    if (enableExtended) handshake[25] |= 0x10;
    handshake.setRange(28, 48, infoHash);
    handshake.setRange(48, 68, localPeerId);
    socket.add(handshake);
    await socket.flush().catchError((Object _) {});
    await _handshakeCompleter.future.timeout(
      timeout,
      onTimeout: () => throw TimeoutException('Peer 握手超时'),
    );
    _keepAliveTimer = Timer.periodic(
      const Duration(seconds: 90),
      (_) => sendKeepAlive(),
    );
  }

  void _onData(Uint8List data) {
    if (_closed) return;
    _accumulator.add(data);
    if (!_handshakeDone) {
      if (_accumulator.length < 68) return;
      final handshake = _accumulator.read(68);
      if (handshake[0] != 19) {
        _failHandshake('握手协议前缀长度错误');
        return;
      }
      final protocol = ascii.decode(
        handshake.sublist(1, 20),
        allowInvalid: true,
      );
      if (protocol != _protocol) {
        _failHandshake('握手协议前缀不匹配');
        return;
      }
      for (var i = 0; i < 20; i++) {
        if (handshake[28 + i] != infoHash[i]) {
          _failHandshake('对方 info_hash 与当前种子不一致');
          return;
        }
      }
      supportsExtended = (handshake[25] & 0x10) != 0;
      _handshakeDone = true;
      if (!_handshakeCompleter.isCompleted) _handshakeCompleter.complete();
    }
    _parseMessages();
  }

  void _failHandshake(String message) {
    if (!_handshakeCompleter.isCompleted) {
      _handshakeCompleter.completeError(StateError(message));
    }
    close();
  }

  void _parseMessages() {
    while (!_closed) {
      if (_accumulator.length < 4) return;
      final length = readUint32(_accumulator.peek(0, 4), 0);
      if (length == 0) {
        _accumulator.consume(4);
        continue;
      }
      if (length > 2 * 1024 * 1024) {
        close();
        return;
      }
      if (_accumulator.length < 4 + length) return;
      _accumulator.consume(4);
      final message = _accumulator.read(length);
      _handleMessage(message);
    }
  }

  void _handleMessage(Uint8List message) {
    final id = message[0];
    switch (id) {
      case 0: // choke
        peerChoking = true;
        onChoke?.call();
        break;
      case 1: // unchoke
        peerChoking = false;
        onUnchoke?.call();
        break;
      case 2: // interested
        peerInterested = true;
        break;
      case 3: // not interested
        peerInterested = false;
        break;
      case 4: // have
        if (message.length >= 5) onHave?.call(readUint32(message, 1));
        break;
      case 5: // bitfield
        if (message.length >= 2) {
          onBitfield?.call(Uint8List.fromList(message.sublist(1)));
        }
        break;
      case 6: // request
        if (message.length >= 13) {
          onRequest?.call(
            readUint32(message, 1),
            readUint32(message, 5),
            readUint32(message, 9),
          );
        }
        break;
      case 7: // piece
        if (message.length >= 9) {
          onPiece?.call(
            readUint32(message, 1),
            readUint32(message, 5),
            Uint8List.fromList(message.sublist(9)),
          );
        }
        break;
      case 8: // cancel
        break;
      case 20: // extended
        _handleExtended(message);
        break;
      default:
        break;
    }
  }

  void _handleExtended(Uint8List message) {
    if (message.length < 2) return;
    final extId = message[1];
    final payload = Uint8List.fromList(message.sublist(2));
    if (extId == 0) {
      try {
        final decoded = bencodeDecode(payload);
        if (decoded is Map<String, dynamic>) {
          final m = decoded['m'];
          if (m is Map) {
            final map = <String, int>{};
            m.forEach((key, value) {
              if (value is int) map[key.toString()] = value;
            });
            remoteExtensions = map;
          }
          final metadataSize = decoded['metadata_size'];
          if (metadataSize is int && metadataSize > 0) {
            remoteMetadataSize = metadataSize;
          }
        }
      } catch (_) {
        // 忽略无法解析的扩展握手
      }
      onExtended?.call(0, payload);
      return;
    }
    onExtended?.call(extId, payload);
  }

  void _onSocketClosed() {
    if (_closed) return;
    _closed = true;
    _keepAliveTimer?.cancel();
    if (!_handshakeCompleter.isCompleted) {
      _handshakeCompleter.completeError(
        const SocketException('连接在握手阶段断开'),
      );
    }
    _subscription?.cancel();
    _subscription = null;
    _socket?.destroy();
    _notifyDisconnected();
  }

  void _notifyDisconnected() {
    if (_disconnectNotified) return;
    _disconnectNotified = true;
    onDisconnected?.call();
  }

  void _send(int id, [List<int>? payload]) {
    final socket = _socket;
    if (socket == null || _closed) return;
    final payloadLength = payload?.length ?? 0;
    final out = Uint8List(5 + payloadLength);
    writeUint32(out, 0, 1 + payloadLength);
    out[4] = id;
    if (payload != null && payload.isNotEmpty) {
      out.setRange(5, 5 + payloadLength, payload);
    }
    try {
      socket.add(out);
    } catch (_) {
      // 连接已关闭时忽略发送错误
    }
  }

  void sendKeepAlive() {
    if (_socket == null || _closed) return;
    try {
      _socket!.add(Uint8List(4));
    } catch (_) {}
  }

  void sendChoke() {
    amChoking = true;
    _send(0);
  }

  void sendUnchoke() {
    amChoking = false;
    _send(1);
  }

  void sendInterested() {
    amInterested = true;
    _send(2);
  }

  void sendNotInterested() {
    amInterested = false;
    _send(3);
  }

  void sendHave(int index) {
    final payload = Uint8List(4);
    writeUint32(payload, 0, index);
    _send(4, payload);
  }

  void sendBitfield(Bitfield bitfield) {
    _send(5, bitfield.toBytes());
  }

  void sendRequest(int index, int begin, int length) {
    final payload = Uint8List(12);
    writeUint32(payload, 0, index);
    writeUint32(payload, 4, begin);
    writeUint32(payload, 8, length);
    _send(6, payload);
  }

  void sendCancel(int index, int begin, int length) {
    final payload = Uint8List(12);
    writeUint32(payload, 0, index);
    writeUint32(payload, 4, begin);
    writeUint32(payload, 8, length);
    _send(8, payload);
  }

  void sendPieceData(int index, int begin, Uint8List data) {
    final payload = Uint8List(8 + data.length);
    writeUint32(payload, 0, index);
    writeUint32(payload, 4, begin);
    payload.setRange(8, 8 + data.length, data);
    _send(7, payload);
  }

  void sendExtended(int extId, Uint8List payload) {
    final body = Uint8List(1 + payload.length);
    body[0] = extId;
    body.setRange(1, body.length, payload);
    _send(20, body);
  }

  /// 发送 BEP 10 扩展握手，声明支持 ut_metadata。
  void sendExtendedHandshake({required int utMetadataId}) {
    if (!enableExtended || !supportsExtended || _closed) return;
    final payload = bencodeEncode({
      'm': {'ut_metadata': utMetadataId},
      'v': 'CineHub-Torrent/1.0',
      'reqq': 250,
    });
    sendExtended(0, payload);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _keepAliveTimer?.cancel();
    if (!_handshakeCompleter.isCompleted) {
      _handshakeCompleter.completeError(
        const SocketException('连接已关闭'),
      );
    }
    final subscription = _subscription;
    _subscription = null;
    try {
      await subscription?.cancel();
    } catch (_) {}
    _socket?.destroy();
    _socket = null;
    _notifyDisconnected();
  }
}
