import 'package:cinehub/services/torrent_stream_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('isTorrentSource detects magnet and .torrent sources', () {
    expect(
      TorrentStreamService.isTorrentSource('magnet:?xt=urn:btih:0123456789'),
      isTrue,
    );
    expect(
      TorrentStreamService.isTorrentSource('MAGNET:?xt=urn:btih:0123456789'),
      isTrue,
    );
    expect(
      TorrentStreamService.isTorrentSource('https://example.com/movie.torrent'),
      isTrue,
    );
    expect(
      TorrentStreamService.isTorrentSource(
        'http://example.com/movie.torrent?token=abc',
      ),
      isTrue,
    );
    expect(
      TorrentStreamService.isTorrentSource('/tmp/movie.torrent'),
      isTrue,
    );
    expect(
      TorrentStreamService.isTorrentSource('https://example.com/video.m3u8'),
      isFalse,
    );
    expect(TorrentStreamService.isTorrentSource('https://example.com/a.mp4'), isFalse);
    expect(TorrentStreamService.isTorrentSource(''), isFalse);
  });
}
