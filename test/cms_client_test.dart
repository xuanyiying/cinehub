import 'dart:convert';

import 'package:cinehub/models/source_config.dart';
import 'package:cinehub/services/cms_client.dart';
import 'package:cinehub/services/source_exception.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final source = const SourceConfig(
    id: 'test',
    name: '测试片源',
    type: SourceType.cms,
    apiBase: 'https://example.com',
  );

  test('自动补全苹果CMS V10 接口路径并解析分类', () async {
    late Uri captured;
    final client = CmsClient(
      client: MockClient((request) async {
        captured = request.url;
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'code': 1,
            'list': [
              {'type_id': 1, 'type_name': '电影'},
              {'type_id': 2, 'type_name': '电视剧'},
            ],
          })),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );

    final cats = await client.fetchCategories(source);
    expect(captured.path, '/api.php/provide/vod/');
    expect(captured.queryParameters['ac'], 'class');
    expect(cats.map((e) => e.name), ['电影', '电视剧']);
    expect(cats.first.sourceId, 'test');
  });

  test('解析列表接口与字段', () async {
    final client = CmsClient(
      client: MockClient((request) async {
        expect(request.url.queryParameters['ac'], 'videolist');
        expect(request.url.queryParameters['t'], '1');
        expect(request.url.queryParameters['pg'], '2');
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'code': 1,
            'page': '2',
            'pagecount': '8',
            'total': 96,
            'list': [
              {
                'vod_id': 101,
                'vod_name': '测试电影',
                'vod_pic': 'https://img.example.com/a.jpg',
                'vod_remarks': 'HD中字',
                'vod_year': '2024',
                'vod_area': '中国大陆',
                'type_name': '剧情片',
                'vod_score': '8.6',
                'vod_content': '<p>一段<br/>简介&nbsp;内容</p>',
              },
              {'vod_name': '缺少ID的记录'},
            ],
          })),
          200,
        );
      }),
    );

    final page = await client.fetchList(source, page: 2, categoryId: '1');
    expect(page.page, 2);
    expect(page.pageCount, 8);
    expect(page.total, 96);
    expect(page.items.length, 1);
    final item = page.items.first;
    expect(item.id, '101');
    expect(item.title, '测试电影');
    expect(item.remarks, 'HD中字');
    expect(item.score, '8.6');
    expect(item.description, '一段\n简介 内容');
    expect(item.sourceName, '测试片源');
  });

  test('解析播放线路与多集地址', () async {
    final client = CmsClient(
      client: MockClient((request) async {
        expect(request.url.queryParameters['ac'], 'detail');
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'code': 1,
            'list': [
              {
                'vod_id': 1,
                'vod_name': '多集剧集',
                'vod_play_from': '线路一\$\$\$线路二',
                'vod_play_url':
                    '第1集\$https://a.example.com/1.m3u8#第2集\$https://a.example.com/2.m3u8\$\$\$HD\$https://b.example.com/full.mp4',
              },
            ],
          })),
          200,
        );
      }),
    );

    final detail = await client.fetchDetail(source, '1');
    expect(detail.playSources.length, 2);
    expect(detail.playSources[0].name, '线路一');
    expect(detail.playSources[0].episodes.length, 2);
    expect(detail.playSources[0].episodes[1].name, '第2集');
    expect(detail.playSources[0].episodes[1].url, 'https://a.example.com/2.m3u8');
    expect(detail.playSources[1].episodes.single.url, 'https://b.example.com/full.mp4');
  });

  test('非法地址与无效 JSON 抛出 SourceException', () async {
    final badSource = const SourceConfig(
      id: 'bad',
      name: '坏源',
      type: SourceType.cms,
      apiBase: 'ftp://example.com',
    );
    final client = CmsClient(
      client: MockClient((request) async => http.Response('<html>error</html>', 200)),
    );
    await expectLater(
      client.fetchCategories(badSource),
      throwsA(isA<SourceException>()),
    );
    await expectLater(
      client.fetchList(source),
      throwsA(isA<SourceException>()),
    );
  });

  test('内置 CMS 源：ac=class 返回 videolist 结构时正确解析分类与列表', () async {
    // 非凡 / 360 等采集站的 ac=class 实际返回 videolist 结构，无独立类型列表。
    final responses = [
      // ac=class 请求 → 返回 videolist 结构
      http.Response.bytes(
        utf8.encode(jsonEncode({
          'code': 1,
          'page': 1,
          'pagecount': 4984,
          'total': 99676,
          'list': [
            {'vod_id': 1, 'vod_name': 'A', 'type_id': 6, 'type_name': '喜剧片'},
            {'vod_id': 2, 'vod_name': 'B', 'type_id': 30, 'type_name': '日韩动漫'},
            {'vod_id': 3, 'vod_name': 'C', 'type_id': 6, 'type_name': '喜剧片'},
          ],
        })),
        200,
      ),
      // 分类列表请求（ac=videolist&t=6）→ 返回对应条目
      http.Response.bytes(
        utf8.encode(jsonEncode({
          'code': 1,
          'page': 1,
          'pagecount': 12,
          'total': 234,
          'list': [
            {
              'vod_id': 1,
              'vod_name': '某部喜剧',
              'type_id': 6,
              'type_name': '喜剧片',
              'vod_pic': 'https://img.example.com/a.jpg',
              'vod_remarks': '更新至10集',
            },
          ],
        })),
        200,
      ),
    ];
    late Uri captured;
    final client = CmsClient(
      client: MockClient((request) async {
        captured = request.url;
        return captured.queryParameters['ac'] == 'class'
            ? responses[0]
            : responses[1];
      }),
    );

    final cats = await client.fetchCategories(SourceConfig.ffzySource);
    expect(captured.host, 'api.ffzyapi.com');
    expect(captured.path, '/api.php/provide/vod/');
    expect(cats.map((e) => e.name), ['喜剧片', '日韩动漫']);
    expect(cats.first.sourceId, 'builtin-ffzy');

    final page = await client.fetchList(
      SourceConfig.ffzySource,
      categoryId: '6',
    );
    expect(captured.queryParameters['t'], '6');
    expect(page.items.single.title, '某部喜剧');
    expect(page.items.single.remarks, '更新至10集');
    expect(page.pageCount, 12);

    await client.fetchList(SourceConfig.zy360Source);
    expect(captured.host, '360zy.com');
    expect(captured.path, '/api.php/provide/vod/');
  });
}
