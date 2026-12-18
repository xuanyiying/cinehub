import 'dart:typed_data';

import 'utils.dart';

/// 磁力链接解析结果。
class MagnetLink {
  const MagnetLink({
    required this.infoHash,
    this.displayName,
    this.trackers = const [],
    this.exactSources = const [],
  });

  final Uint8List infoHash;
  final String? displayName;
  final List<String> trackers;
  final List<String> exactSources;

  String get infoHashHex => hexEncode(infoHash);

  static MagnetLink? tryParse(String input) {
    final trimmed = input.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme.toLowerCase() != 'magnet') return null;
    final params = uri.queryParametersAll;
    for (final xt in params['xt'] ?? const <String>[]) {
      final lower = xt.toLowerCase();
      if (!lower.startsWith('urn:btih:')) continue;
      final raw = xt.substring('urn:btih:'.length).trim();
      final hash = _decodeInfoHash(raw);
      if (hash == null || hash.length != 20) continue;
      final trackers = <String>[];
      for (final tr in params['tr'] ?? const <String>[]) {
        final t = tr.trim();
        if (t.isNotEmpty && !trackers.contains(t)) trackers.add(t);
      }
      final dn = params['dn']?.isNotEmpty == true ? params['dn']!.first : null;
      return MagnetLink(
        infoHash: hash,
        displayName: dn,
        trackers: trackers,
        exactSources: params['xs'] ?? const <String>[],
      );
    }
    return null;
  }

  static Uint8List? _decodeInfoHash(String value) {
    if (value.length == 40) return hexDecode(value);
    if (value.length == 32) return base32Decode(value);
    return null;
  }

  String toUri() {
    final parts = <String>[
      'xt=urn:btih:${hexEncode(infoHash)}',
      if (displayName != null && displayName!.isNotEmpty)
        'dn=${Uri.encodeQueryComponent(displayName!)}',
      for (final tr in trackers) 'tr=${Uri.encodeQueryComponent(tr)}',
    ];
    return 'magnet:?${parts.join('&')}';
  }
}
