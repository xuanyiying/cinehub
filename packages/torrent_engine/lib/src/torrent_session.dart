import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'bencode.dart';
import 'magnet.dart';
import 'peer.dart';
import 'storage.dart';
import 'stream_server.dart';
import 'torrent_metadata.dart';
import 'tracker.dart';
import 'utils.dart';

enum TorrentState {
  fetchingMetadata,
  downloading,
  completed,
  paused,
  closed,
  error,
}

class TorrentSnapshot {
  const TorrentSnapshot({
    required this.state,
    required this.infoHashHex,
    required this.metadataReady,
    required this.name,
    required this.totalBytes,
    required this.downloadedBytes,
    required this.uploadedBytes,
    required this.pieceCount,
    required this.completedPieces,
    required this.peerCount,
    required this.downloadSpeed,
    required this.uploadSpeed,
    this.error,
  });

  final TorrentState state;
  final String infoHashHex;
  final bool metadataReady;
  final String? name;
  final int totalBytes;
  final int downloadedBytes;
  final int uploadedBytes;
  final int pieceCount;
  final int completedPieces;
  final int peerCount;
  final double downloadSpeed;
  final double uploadSpeed;
  final String? error;

  double get progress {
    if (!metadataReady || totalBytes <= 0) return 0;
    return (downloadedBytes / totalBytes).clamp(0.0, 1.0);
  }

  bool get isComplete =>
      metadataReady && totalBytes > 0 && completedPieces >= pieceCount;
}

typedef TorrentStorageBuilder = TorrentStorage Function(
  TorrentMetadata metadata,
);

/// 单个种子的下载/流式播放会话。
class TorrentSession {
  TorrentSession._({
    required this.infoHash,
    required this.peerId,
    required List<String> trackers,
    required TorrentStorageBuilder storageBuilder,
    TrackerClient? trackerClient,
    this.displayName,
    List<PeerAddress> initialPeers = const [],
    bool includeDefaultTrackers = true,
  })  : _trackers = _dedupeTrackers(trackers, includeDefaultTrackers),
        _storageBuilder = storageBuilder,
        _trackerClient = trackerClient ?? TrackerClient() {
    for (final peer in initialPeers) {
      _knownPeers[peer.key] = peer;
    }
  }

  static const int _blockSize = 16 * 1024;
  static const int _maxPeers = 30;
  static const int _maxOutstandingBlocks = 16;
  static const int _ourUtMetadataId = 1;
  static const int _metadataPieceSize = 16 * 1024;
  static const int _maxMetadataSize = 4 * 1024 * 1024;

  final Uint8List infoHash;
  final Uint8List peerId;
  final String? displayName;
  final List<String> _trackers;
  final TorrentStorageBuilder _storageBuilder;
  final TrackerClient _trackerClient;

  TorrentMetadata? _metadata;
  TorrentStorage? _storage;
  Bitfield _completed = Bitfield(0);
  final Map<int, _PieceWork> _activePieces = {};
  final Map<String, PeerConnection> _connections = {};
  final Map<PeerConnection, _PeerState> _peerStates = {};
  final Map<String, PeerAddress> _knownPeers = {};
  final Set<String> _connectingKeys = {};
  final Map<String, DateTime> _bannedPeers = {};
  int _trackerIntervalSeconds = 30;
  final StreamController<TorrentSnapshot> _updates =
      StreamController<TorrentSnapshot>.broadcast();
  final Completer<void> _metadataCompleter = Completer<void>();
  TorrentStreamServer? _streamServer;

  TorrentState _state = TorrentState.fetchingMetadata;
  String? _error;
  bool _started = false;
  bool _paused = false;
  bool _closed = false;

  Timer? _trackerTimer;
  Timer? _speedTimer;
  DateTime _lastAnnounceAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastSpeedSampleAt = DateTime.now();
  int _downloadSampleBytes = 0;
  int _uploadSampleBytes = 0;
  double _downloadSpeed = 0;
  double _uploadSpeed = 0;

  int _downloadedRaw = 0;
  int _uploadedBytes = 0;
  int _completedBytes = 0;
  int? _streamOffset;

  // BEP 9 元数据获取暂存
  final Map<int, Uint8List> _metaPieces = {};
  final Set<String> _metaRequested = {};
  int? _metadataTotalSize;
  DateTime _lastMetaRequestAt = DateTime.fromMillisecondsSinceEpoch(0);

  // ---------- 构造 ----------

  static Future<TorrentSession> createWithMetadata({
    required Uint8List infoBytes,
    required List<String> trackers,
    required Uint8List peerId,
    required TorrentStorageBuilder storageBuilder,
    TrackerClient? trackerClient,
    String? displayName,
    List<String> extraTrackers = const [],
    List<PeerAddress> initialPeers = const [],
    bool includeDefaultTrackers = true,
  }) async {
    final metadata = TorrentMetadata.fromInfoBytes(infoBytes);
    final session = TorrentSession._(
      infoHash: metadata.infoHash,
      peerId: peerId,
      trackers: [...trackers, ...extraTrackers],
      storageBuilder: storageBuilder,
      trackerClient: trackerClient,
      displayName: displayName ?? metadata.name,
      initialPeers: initialPeers,
      includeDefaultTrackers: includeDefaultTrackers,
    );
    session._metadata = metadata;
    session._completed = Bitfield(metadata.pieceCount);
    session._state = TorrentState.downloading;
    if (!session._metadataCompleter.isCompleted) {
      session._metadataCompleter.complete();
    }
    return session;
  }

  static TorrentSession createFromMagnet(
    MagnetLink magnet, {
    required Uint8List peerId,
    required TorrentStorageBuilder storageBuilder,
    TrackerClient? trackerClient,
    List<String> extraTrackers = const [],
    List<PeerAddress> initialPeers = const [],
    bool includeDefaultTrackers = true,
  }) {
    final session = TorrentSession._(
      infoHash: magnet.infoHash,
      peerId: peerId,
      trackers: [...magnet.trackers, ...extraTrackers],
      storageBuilder: storageBuilder,
      trackerClient: trackerClient,
      displayName: magnet.displayName,
      initialPeers: initialPeers,
      includeDefaultTrackers: includeDefaultTrackers,
    );
    session._state = TorrentState.fetchingMetadata;
    return session;
  }

  static List<String> _dedupeTrackers(
    List<String> trackers,
    bool includeDefaultTrackers,
  ) {
    final out = <String>[];
    for (final raw in [
      ...trackers,
      if (includeDefaultTrackers) ...defaultTrackers,
    ]) {
      final t = raw.trim();
      if (t.isEmpty || out.contains(t)) continue;
      final lower = t.toLowerCase();
      if (lower.startsWith('http://') ||
          lower.startsWith('https://') ||
          lower.startsWith('udp://')) {
        out.add(t);
      }
    }
    return out;
  }

  // ---------- 公开属性 ----------

  String get infoHashHex {
    final buffer = StringBuffer();
    for (final b in infoHash) {
      buffer.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  TorrentMetadata? get metadata => _metadata;
  TorrentState get state => _state;
  bool get isClosed => _closed;
  bool get isPaused => _paused;
  List<String> get trackers => List.unmodifiable(_trackers);
  Stream<TorrentSnapshot> get updates => _updates.stream;

  TorrentSnapshot get snapshot => TorrentSnapshot(
        state: _state,
        infoHashHex: infoHashHex,
        metadataReady: _metadata != null,
        name: _metadata?.name ?? displayName,
        totalBytes: _metadata?.totalLength ?? 0,
        downloadedBytes: _completedBytes,
        uploadedBytes: _uploadedBytes,
        pieceCount: _metadata?.pieceCount ?? 0,
        completedPieces: _metadata == null ? 0 : _completed.count,
        peerCount: _connections.length,
        downloadSpeed: _downloadSpeed,
        uploadSpeed: _uploadSpeed,
        error: _error,
      );

  // ---------- 生命周期 ----------

  Future<void> start() async {
    if (_started || _closed) return;
    _started = true;
    _state = _metadata == null
        ? TorrentState.fetchingMetadata
        : TorrentState.downloading;
    if (_metadata != null) {
      final storage = _storageBuilder(_metadata!);
      _storage = storage;
      try {
        await storage.open(_metadata!);
      } catch (e) {
        _setError('打开存储失败：$e');
        return;
      }
      if (_closed) {
        await storage.close();
        return;
      }
    }
    _startTimers();
    _announceAll('started');
    _connectPendingPeers();
    _emit();
  }

  Future<void> pause() async {
    if (_closed || _paused) return;
    _paused = true;
    if (_state != TorrentState.completed) _state = TorrentState.paused;
    _trackerTimer?.cancel();
    _trackerTimer = null;
    final peers = _peerStates.keys.toList();
    for (final peer in peers) {
      await peer.close();
    }
    _emit();
  }

  Future<void> resume() async {
    if (_closed || !_paused) return;
    _paused = false;
    final meta = _metadata;
    if (meta == null) {
      _state = TorrentState.fetchingMetadata;
    } else if (_completedBytes >= meta.totalLength && meta.totalLength > 0) {
      _state = TorrentState.completed;
    } else {
      _state = TorrentState.downloading;
    }
    _startTimers();
    _announceAll('started');
    _connectPendingPeers();
    _emit();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _paused = true;
    _state = TorrentState.closed;
    _trackerTimer?.cancel();
    _trackerTimer = null;
    _speedTimer?.cancel();
    _speedTimer = null;
    if (!_metadataCompleter.isCompleted) _metadataCompleter.complete();
    final peers = _peerStates.keys.toList();
    for (final peer in peers) {
      await peer.close();
    }
    _peerStates.clear();
    _connections.clear();
    _connectingKeys.clear();
    _activePieces.clear();
    final server = _streamServer;
    _streamServer = null;
    await server?.close();
    try {
      await _storage?.close();
    } catch (_) {}
    _trackerClient.close();
    _emit();
    await _updates.close();
  }

  Future<void> waitForMetadata(Duration timeout) async {
    if (_metadata != null) return;
    try {
      await _metadataCompleter.future.timeout(timeout);
    } on TimeoutException {
      throw const TorrentException('获取种子元数据超时，请检查种子是否有可用的 Tracker 或节点');
    }
    if (_metadata == null || _closed) {
      throw const TorrentException('会话已关闭，无法获取种子元数据');
    }
  }

  // ---------- 定时器与统计 ----------

  void _startTimers() {
    _trackerTimer?.cancel();
    _trackerTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_paused || _closed) return;
      if (DateTime.now().difference(_lastAnnounceAt).inSeconds >=
          _trackerIntervalSeconds) {
        _announceAll('');
      }
    });
    _speedTimer?.cancel();
    _lastSpeedSampleAt = DateTime.now();
    _downloadSampleBytes = _downloadedRaw;
    _uploadSampleBytes = _uploadedBytes;
    _speedTimer = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  void _onTick() {
    if (_closed) return;
    final now = DateTime.now();
    final elapsedMs = now.difference(_lastSpeedSampleAt).inMilliseconds;
    if (elapsedMs > 0) {
      final seconds = elapsedMs / 1000.0;
      _downloadSpeed =
          math.max(0, (_downloadedRaw - _downloadSampleBytes) / seconds)
              .toDouble();
      _uploadSpeed =
          math.max(0, (_uploadedBytes - _uploadSampleBytes) / seconds)
              .toDouble();
      _downloadSampleBytes = _downloadedRaw;
      _uploadSampleBytes = _uploadedBytes;
      _lastSpeedSampleAt = now;
    }

    // 临时封禁的 peer 定期解封，避免偶发网络抖动导致永久失去节点。
    if (_bannedPeers.isNotEmpty) {
      _bannedPeers.removeWhere(
        (_, bannedAt) =>
            now.difference(bannedAt) > const Duration(seconds: 90),
      );
    }
    if (_connections.isEmpty && _knownPeers.isNotEmpty) {
      _connectPendingPeers();
    }

    if (_metadata == null && !_paused) {
      if (_metaRequested.isEmpty ||
          now.difference(_lastMetaRequestAt) > const Duration(seconds: 5)) {
        _metaRequested.clear();
        for (final st in _peerStates.values) {
          _maybeRequestMetadata(st);
        }
      }
    }

    if (!_paused && _metadata != null) {
      for (final st in _peerStates.values.toList()) {
        if (st.conn.isClosed) continue;
        if (st.activePiece != null &&
            st.requestedBlocks.isNotEmpty &&
            now.difference(st.lastDataAt) > const Duration(seconds: 25)) {
          unawaited(st.conn.close());
        }
      }
    }
    _emit();
  }

  void _emit() {
    if (_updates.isClosed) return;
    _updates.add(snapshot);
  }

  void _setError(String message) {
    _error = message;
    _state = TorrentState.error;
    _emit();
  }

  // ---------- Tracker ----------

  void _announceAll(String event) {
    if (_closed || _paused) return;
    _lastAnnounceAt = DateTime.now();
    final meta = _metadata;
    // 元数据未就绪时不能使用 left=0（会被 Tracker 误判为做种者而少返回节点）。
    final left = meta == null
        ? 1
        : math.max(1, meta.totalLength - _completedBytes);
    for (final url in _trackers) {
      unawaited(_announceOne(url, event, left));
    }
  }

  Future<void> _announceOne(String url, String event, int left) async {
    try {
      final response = await _trackerClient.announce(
        url,
        infoHash: infoHash,
        peerId: peerId,
        port: 6881,
        uploaded: _uploadedBytes,
        downloaded: _completedBytes,
        left: left,
        event: event,
      );
      if (_closed || _paused) return;
      _trackerIntervalSeconds =
          response.intervalSeconds.clamp(20, 1800).toInt();
      for (final peer in response.peers) {
        if (_knownPeers.length >= 200) break;
        _knownPeers.putIfAbsent(peer.key, () => peer);
      }
      _connectPendingPeers();
    } catch (_) {
      // 单个 Tracker 失败不影响其它 Tracker
    }
  }

  // ---------- Peer 管理 ----------

  void _connectPendingPeers() {
    if (_closed || _paused) return;
    for (final entry in _knownPeers.entries) {
      if (_connections.length + _connectingKeys.length >= _maxPeers) break;
      final key = entry.key;
      if (_connections.containsKey(key) ||
          _connectingKeys.contains(key) ||
          _bannedPeers.containsKey(key)) {
        continue;
      }
      unawaited(_connectTo(entry.value));
    }
  }

  Future<void> _connectTo(PeerAddress address) async {
    final key = address.key;
    if (_closed ||
        _paused ||
        _connections.containsKey(key) ||
        _connectingKeys.contains(key)) {
      return;
    }
    _connectingKeys.add(key);
    PeerConnection? conn;
    conn = PeerConnection(
      address: address,
      infoHash: infoHash,
      localPeerId: peerId,
      enableExtended: true,
      onBitfield: (bytes) => _onPeerBitfield(conn!, bytes),
      onHave: (index) => _onPeerHave(conn!, index),
      onChoke: () => _onPeerChoke(conn!),
      onUnchoke: () => _onPeerUnchoke(conn!),
      onPiece: (index, begin, block) =>
          _onPeerPiece(conn!, index, begin, block),
      onRequest: (index, begin, length) =>
          _onPeerRequest(conn!, index, begin, length),
      onExtended: (extId, payload) => _onPeerExtended(conn!, extId, payload),
      onDisconnected: () => _onPeerDisconnected(conn!),
    );
    final state = _PeerState(conn);
    _peerStates[conn] = state;
    try {
      await conn.connect();
    } catch (_) {
      _connectingKeys.remove(key);
      _peerStates.remove(conn);
      if (!_closed && !_paused) {
        _bannedPeers[key] = DateTime.now();
      }
      await conn.close();
      return;
    }
    _connectingKeys.remove(key);
    if (_closed || _paused) {
      _peerStates.remove(conn);
      await conn.close();
      return;
    }
    _connections[key] = conn;
    conn.sendExtendedHandshake(utMetadataId: _ourUtMetadataId);
    conn.sendUnchoke();
    final meta = _metadata;
    if (meta != null) {
      if (_completed.count > 0) conn.sendBitfield(_completed);
      _pumpPeer(state);
    }
    _emit();
  }

  void _onPeerDisconnected(PeerConnection conn) {
    final st = _peerStates.remove(conn);
    _connections.remove(conn.address.key);
    _connectingKeys.remove(conn.address.key);
    if (st != null) _releaseWork(st);
    if (!_closed && !_paused) {
      _emit();
      _pumpAllPeers();
      if (_connections.length < 5) _connectPendingPeers();
    }
  }

  bool _peerHasNeeded(_PeerState st) {
    final meta = _metadata;
    final has = st.peerHas;
    if (meta == null || has == null) return false;
    for (var i = 0; i < meta.pieceCount; i++) {
      if (has.get(i) && !_completed.get(i)) return true;
    }
    return false;
  }

  void _maybeSendInterested(_PeerState st) {
    if (st.interested) return;
    final meta = _metadata;
    if (meta == null) return;
    if (!_peerHasNeeded(st)) return;
    st.conn.sendInterested();
    st.interested = true;
  }

  void _onPeerBitfield(PeerConnection conn, Uint8List bytes) {
    final st = _peerStates[conn];
    if (st == null) return;
    st.lastDataAt = DateTime.now();
    final meta = _metadata;
    if (meta == null) {
      st.pendingBitfieldBytes = bytes;
      return;
    }
    st.peerHas = Bitfield.fromBytes(meta.pieceCount, bytes);
    _maybeSendInterested(st);
    _pumpPeer(st);
  }

  void _onPeerHave(PeerConnection conn, int index) {
    final st = _peerStates[conn];
    if (st == null) return;
    st.lastDataAt = DateTime.now();
    final meta = _metadata;
    if (meta == null) return;
    st.peerHas ??= Bitfield(meta.pieceCount);
    st.peerHas!.set(index);
    _maybeSendInterested(st);
    if (!conn.peerChoking) _pumpPeer(st);
  }

  void _onPeerChoke(PeerConnection conn) {
    final st = _peerStates[conn];
    if (st == null) return;
    st.lastDataAt = DateTime.now();
    _releaseWork(st);
    _pumpAllPeers();
  }

  void _onPeerUnchoke(PeerConnection conn) {
    final st = _peerStates[conn];
    if (st == null) return;
    st.lastDataAt = DateTime.now();
    _pumpPeer(st);
  }

  void _onPeerPiece(
    PeerConnection conn,
    int index,
    int begin,
    Uint8List block,
  ) {
    final st = _peerStates[conn];
    if (st == null) return;
    st.lastDataAt = DateTime.now();
    final work = _activePieces[index];
    if (work == null || !identical(work.owner, st)) return;
    if (!work.markBlock(begin, block)) return;
    _downloadedRaw += block.length;
    st.requestedBlocks.remove(begin ~/ _blockSize);
    if (work.complete) {
      unawaited(_finalizePiece(work));
    } else {
      _pumpPeer(st);
    }
  }

  Future<void> _onPeerRequest(
    PeerConnection conn,
    int index,
    int begin,
    int length,
  ) async {
    final meta = _metadata;
    final storage = _storage;
    if (meta == null || storage == null) return;
    if (length <= 0 || length > 256 * 1024) return;
    if (index < 0 || index >= meta.pieceCount || !_completed.get(index)) {
      return;
    }
    final pieceLength = meta.pieceLengthAt(index);
    if (begin < 0 || begin + length > pieceLength) return;
    try {
      final data = await storage.read(index * meta.pieceLength + begin, length);
      if (conn.isClosed) return;
      conn.sendPieceData(index, begin, data);
      _uploadedBytes += length;
    } catch (_) {}
  }

  void _onPeerExtended(PeerConnection conn, int extId, Uint8List payload) {
    final st = _peerStates[conn];
    if (st == null) return;
    if (extId == 0) {
      _maybeRequestMetadata(st);
      return;
    }
    // ut_metadata 的消息 ID 由对方在扩展握手中声明，不能假定固定为 1。
    final remoteId = st.conn.remoteExtensions['ut_metadata'];
    if (remoteId != null && extId == remoteId) {
      _handleUtMetadataMessage(payload);
    }
  }

  // ---------- BEP 9 元数据获取（磁力链接） ----------

  void _maybeRequestMetadata(_PeerState st) {
    if (_metadata != null || _closed) return;
    final remoteId = st.conn.remoteExtensions['ut_metadata'];
    if (remoteId == null || remoteId <= 0) return;
    final total = _metadataTotalSize ?? st.conn.remoteMetadataSize;
    if (total != null && total > _maxMetadataSize) return;
    // 部分客户端扩展握手不携带 metadata_size，可先请求第 0 片获取真实大小。
    final pieceCount = (total == null || total <= 0)
        ? 1
        : (total + _metadataPieceSize - 1) ~/ _metadataPieceSize;
    for (var i = 0; i < pieceCount; i++) {
      if (_metaPieces.containsKey(i)) continue;
      final key = '${st.conn.address.key}:$i';
      if (_metaRequested.contains(key)) continue;
      _metaRequested.add(key);
      _lastMetaRequestAt = DateTime.now();
      final payload = bencodeEncode({'msg_type': 0, 'piece': i});
      st.conn.sendExtended(remoteId, payload);
    }
  }

  void _handleUtMetadataMessage(Uint8List payload) {
    if (_metadata != null || _closed) return;
    BencodeSlice slice;
    try {
      slice = bencodeDecodeAt(payload, 0);
    } catch (_) {
      return;
    }
    final header = slice.value;
    if (header is! Map<String, dynamic>) return;
    if (header['msg_type'] != 1) return;
    final piece = header['piece'];
    final total = header['total_size'];
    if (piece is! int || piece < 0) return;
    if (total is! int || total <= 0 || total > _maxMetadataSize) return;
    if (slice.end > payload.length) return;
    final count = (total + _metadataPieceSize - 1) ~/ _metadataPieceSize;
    if (piece >= count) return;
    final expected =
        piece == count - 1 ? total - piece * _metadataPieceSize : _metadataPieceSize;
    final data = Uint8List.sublistView(payload, slice.end);
    if (data.length != expected) return;
    _metaPieces[piece] = Uint8List.fromList(data);
    _metadataTotalSize ??= total;
    if (_metaPieces.length < count) {
      // 若首片是在没有 metadata_size 的情况下请求的，补齐其余分片。
      for (final st in _peerStates.values) {
        _maybeRequestMetadata(st);
      }
      return;
    }
    final infoBytes = Uint8List(total);
    for (var i = 0; i < count; i++) {
      final chunk = _metaPieces[i];
      if (chunk == null) return;
      infoBytes.setRange(i * _metadataPieceSize, i * _metadataPieceSize + chunk.length, chunk);
    }
    unawaited(_finishMetadata(infoBytes));
  }

  Future<void> _finishMetadata(Uint8List infoBytes) async {
    if (_metadata != null || _closed) return;
    final computed = Uint8List.fromList(crypto.sha1.convert(infoBytes).bytes);
    if (!_bytesEqual(computed, infoHash)) {
      _metaPieces.clear();
      return;
    }
    TorrentMetadata meta;
    try {
      meta = TorrentMetadata.fromInfoBytes(infoBytes, expectedInfoHash: infoHash);
    } catch (_) {
      return;
    }
    final storage = _storageBuilder(meta);
    try {
      await storage.open(meta);
    } catch (e) {
      _setError('打开存储失败：$e');
      return;
    }
    if (_closed) {
      await storage.close();
      return;
    }
    _metadata = meta;
    _storage = storage;
    _completed = Bitfield(meta.pieceCount);
    _completedBytes = 0;
    _state = TorrentState.downloading;
    if (!_metadataCompleter.isCompleted) _metadataCompleter.complete();
    for (final st in _peerStates.values) {
      final pending = st.pendingBitfieldBytes;
      if (pending != null) {
        st.pendingBitfieldBytes = null;
        st.peerHas = Bitfield.fromBytes(meta.pieceCount, pending);
      }
      _maybeSendInterested(st);
      _pumpPeer(st);
    }
    _emit();
    _announceAll('started');
  }

  // ---------- 分片调度 ----------

  void _pumpAllPeers() {
    for (final st in _peerStates.values.toList()) {
      if (st.conn.isClosed) continue;
      _maybeSendInterested(st);
      if (!st.conn.peerChoking) _pumpPeer(st);
    }
  }

  int? _pickPieceFor(_PeerState st) {
    final meta = _metadata;
    final has = st.peerHas;
    if (meta == null || has == null) return null;
    final count = meta.pieceCount;
    bool candidate(int i) =>
        !_completed.get(i) && !_activePieces.containsKey(i) && has.get(i);

    int? cursor;
    final offset = _streamOffset;
    if (offset != null && meta.pieceLength > 0) {
      final c = offset ~/ meta.pieceLength;
      if (c >= 0 && c < count) cursor = c;
    }
    if (cursor != null) {
      for (var i = cursor; i < count; i++) {
        if (candidate(i)) return i;
      }
      for (var i = 0; i < cursor; i++) {
        if (candidate(i)) return i;
      }
    } else {
      for (var i = 0; i < count; i++) {
        if (candidate(i)) return i;
      }
    }
    return null;
  }

  void _pumpPeer(_PeerState st) {
    final meta = _metadata;
    if (meta == null || _storage == null) return;
    final conn = st.conn;
    if (_paused || _closed || conn.isClosed || conn.peerChoking || !st.interested) {
      return;
    }
    if (_completed.count >= meta.pieceCount) return;
    while (st.requestedBlocks.length < _maxOutstandingBlocks) {
      _PieceWork? work;
      if (st.activePiece != null) {
        work = _activePieces[st.activePiece!];
        if (work != null && !identical(work.owner, st)) work = null;
      }
      if (work == null) {
        final index = _pickPieceFor(st);
        if (index == null) break;
        work = _PieceWork(meta, index);
        work.owner = st;
        _activePieces[index] = work;
        st.activePiece = index;
        st.requestedBlocks.clear();
      }
      final blockIndex = work.nextUnrequestedBlock(st.requestedBlocks);
      if (blockIndex == null) break;
      final begin = blockIndex * _blockSize;
      final length = math.min(_blockSize, work.length - begin);
      conn.sendRequest(work.index, begin, length);
      st.requestedBlocks.add(blockIndex);
    }
  }

  void _releaseWork(_PeerState st) {
    final index = st.activePiece;
    st.activePiece = null;
    st.requestedBlocks.clear();
    if (index != null) {
      final work = _activePieces[index];
      if (work != null && identical(work.owner, st)) _activePieces.remove(index);
    }
  }

  Future<void> _finalizePiece(_PieceWork work) async {
    if (!identical(_activePieces[work.index], work)) return;
    _activePieces.remove(work.index);
    final owner = work.owner;
    if (owner != null) {
      owner.activePiece = null;
      owner.requestedBlocks.clear();
    }
    final meta = _metadata;
    final storage = _storage;
    if (meta == null || storage == null || _closed) return;
    final hash =
        crypto.sha1.convert(Uint8List.sublistView(work.buffer, 0, work.length)).bytes;
    final expected = meta.pieceHash(work.index);
    var matches = true;
    for (var i = 0; i < 20; i++) {
      if (hash[i] != expected[i]) {
        matches = false;
        break;
      }
    }
    if (!matches) {
      _pumpAllPeers();
      return;
    }
    try {
      await storage.write(
        work.index * meta.pieceLength,
        Uint8List.sublistView(work.buffer, 0, work.length),
      );
    } catch (e) {
      if (!_closed) _setError('写入种子数据失败：$e');
      return;
    }
    if (_closed) return;
    if (!_completed.get(work.index)) {
      _completed.set(work.index);
      _completedBytes += work.length;
    }
    for (final st in _peerStates.values) {
      if (identical(st, owner)) continue;
      if (!st.conn.isClosed) st.conn.sendHave(work.index);
    }
    if (_completedBytes >= meta.totalLength) {
      _completedBytes = meta.totalLength;
      _onAllPiecesComplete();
    }
    _emit();
    _pumpAllPeers();
  }

  void _onAllPiecesComplete() {
    if (_state == TorrentState.completed) return;
    _state = TorrentState.completed;
    _announceAll('completed');
  }

  // ---------- 流式读取与本地 HTTP 服务 ----------

  void prioritizeFile(int index) {
    final meta = _metadata;
    if (meta == null || index < 0 || index >= meta.files.length) return;
    setStreamPosition(meta.files[index].offset);
  }

  void setStreamPosition(int absoluteOffset) {
    final meta = _metadata;
    if (meta == null) return;
    var offset = absoluteOffset;
    if (offset < 0) offset = 0;
    if (offset > meta.totalLength) offset = meta.totalLength;
    _streamOffset = offset;
    _pumpAllPeers();
  }

  bool _isRangeReady(TorrentMetadata meta, int offset, int length) {
    if (offset < 0 || length < 0 || offset + length > meta.totalLength) {
      return false;
    }
    if (length == 0) return true;
    final first = offset ~/ meta.pieceLength;
    final last = (offset + length - 1) ~/ meta.pieceLength;
    for (var i = first; i <= last; i++) {
      if (!_completed.get(i)) return false;
    }
    return true;
  }

  /// 等待指定字节范围的数据分片下载完成（用于流式播放）。
  Future<void> waitForRange(
    int offset,
    int length, {
    Duration timeout = const Duration(seconds: 120),
  }) async {
    final meta = _metadata;
    if (meta == null) throw const TorrentException('种子元数据尚未就绪');
    if (offset < 0 || length < 0 || offset + length > meta.totalLength) {
      throw RangeError('请求范围超出种子大小');
    }
    if (length == 0) return;
    setStreamPosition(offset);
    final deadline = DateTime.now().add(timeout);
    while (true) {
      if (_closed) throw const TorrentException('Torrent 会话已关闭');
      if (_isRangeReady(meta, offset, length)) return;
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('等待种子数据超时');
      }
      await Future.delayed(const Duration(milliseconds: 60));
    }
  }

  Future<Uri> streamUrl(
    int fileIndex, {
    Duration metadataTimeout = const Duration(seconds: 45),
  }) async {
    if (!_started && !_closed) await start();
    if (_metadata == null) {
      await waitForMetadata(metadataTimeout);
    }
    if (_closed) throw const TorrentException('Torrent 会话已关闭');
    final meta = _metadata;
    if (meta == null) throw const TorrentException('无法获取种子元数据');
    if (fileIndex < 0 || fileIndex >= meta.files.length) {
      throw const TorrentException('文件索引无效');
    }
    _streamServer ??= TorrentStreamServer(
      waitForRange: (offset, length) =>
          waitForRange(offset, length, timeout: const Duration(seconds: 600)),
      readRange: (offset, length) => _storage!.read(offset, length),
      fileAt: (index) =>
          index >= 0 && index < meta.files.length ? meta.files[index] : null,
      isClosed: () => _closed,
    );
    final port = await _streamServer!.ensureStarted();
    return Uri.parse('http://127.0.0.1:$port/stream/$fileIndex');
  }

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class _PeerState {
  _PeerState(this.conn);

  final PeerConnection conn;
  Bitfield? peerHas;
  Uint8List? pendingBitfieldBytes;
  bool interested = false;
  int? activePiece;
  final Set<int> requestedBlocks = {};
  DateTime lastDataAt = DateTime.now();
}

class _PieceWork {
  _PieceWork(TorrentMetadata meta, this.index)
      : length = meta.pieceLengthAt(index),
        buffer = Uint8List(meta.pieceLengthAt(index)),
        blockCount = (meta.pieceLengthAt(index) + TorrentSession._blockSize - 1) ~/
            TorrentSession._blockSize,
        blockReceived = List<bool>.filled(
          (meta.pieceLengthAt(index) + TorrentSession._blockSize - 1) ~/
              TorrentSession._blockSize,
          false,
        );

  final int index;
  final int length;
  final Uint8List buffer;
  final int blockCount;
  final List<bool> blockReceived;
  _PeerState? owner;
  int receivedBlocks = 0;

  bool get complete => receivedBlocks == blockCount;

  int? nextUnrequestedBlock(Set<int> requested) {
    for (var i = 0; i < blockCount; i++) {
      if (!blockReceived[i] && !requested.contains(i)) return i;
    }
    return null;
  }

  bool markBlock(int begin, Uint8List data) {
    if (begin < 0 || begin % TorrentSession._blockSize != 0) return false;
    final blockIndex = begin ~/ TorrentSession._blockSize;
    if (blockIndex < 0 || blockIndex >= blockCount) return false;
    if (blockReceived[blockIndex]) return false;
    final expected = math.min(TorrentSession._blockSize, length - begin);
    if (data.length != expected) return false;
    buffer.setRange(begin, begin + data.length, data);
    blockReceived[blockIndex] = true;
    receivedBlocks++;
    return true;
  }
}
