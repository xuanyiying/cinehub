import 'dart:io';

import 'package:cinehub/models/source_config.dart';
import 'package:cinehub/services/dytt_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 以真实抓取的小片网页面为 fixture，验证列表 / 详情解析。
void main() {
  final source = SourceConfig.xiaopianSource;

  Future<http.Response> fixture(http.Request request) async {
    final url = request.url.toString();
    final file = url.contains('/i/') || url.endsWith('134233.html')
        ? 'test/fixtures/xiaopian_detail.html'
        : 'test/fixtures/xiaopian_list.html';
    return http.Response.bytes(
      File(file).readAsBytesSync(),
      200,
      headers: {'content-type': 'text/html'},
    );
  }

  test('小片网列表页解析出日期路径详情 id', () async {
    final client = DyttClient(client: MockClient(fixture));
    final page = await client.fetchList(
      source,
      categoryId: 'html/gndy/dyzz',
    );
    expect(page.items, isNotEmpty);
    expect(page.items.first.id, 'html/gndy/dyzz/20261125/134233');
    expect(page.items.first.title, contains('阴风诡影'));
    expect(page.items.first.remarks, '2026-11-24');
    expect(page.pageCount, greaterThan(100));
  });

  test('小片网详情页解析标题与 m3u8 播放地址', () async {
    final client = DyttClient(client: MockClient(fixture));
    final detail = await client.fetchDetail(
      source,
      'html/gndy/dyzz/20261125/134233',
    );
    expect(detail.item.title, contains('阴风诡影'));
    expect(detail.playSources, isNotEmpty);
    final online = detail.playSources.first;
    expect(online.episodes.first.url, contains('.m3u8'));
  });

  test('dytt 源仍使用 /i/{id}.html 详情地址', () {
    final client = DyttClient();
    final uri = client.detailUri(SourceConfig.dyttSource, '12345');
    expect(uri.toString(), 'https://www.dytt8899.com/i/12345.html');
  });
}
