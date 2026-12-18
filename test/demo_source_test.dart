import 'package:cinehub/services/demo_source.dart';
import 'package:cinehub/services/source_exception.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const demo = DemoSource();

  test('内置片库按分类返回内容', () {
    final page = demo.fetchPage(categoryId: '1');
    expect(page.items, isNotEmpty);
    expect(page.items.length, 4);
    expect(page.items.map((e) => e.id), contains('demo-big-buck-bunny'));
    expect(page.page, 1);
    expect(page.pageCount, greaterThanOrEqualTo(1));
  });

  test('内置片库支持关键词搜索', () {
    final page = demo.fetchPage(keyword: 'bunny');
    expect(page.items.length, 1);
    expect(page.items.first.title, 'Big Buck Bunny');
  });

  test('内置片库支持分页', () {
    final first = demo.fetchPage(page: 1, pageSize: 5);
    final second = demo.fetchPage(page: 2, pageSize: 5);
    expect(first.items.length, 5);
    expect(second.items.length, 5);
    expect(first.pageCount, 3);
    expect(first.items.map((e) => e.id).toSet().intersection(second.items.map((e) => e.id).toSet()), isEmpty);
  });

  test('内置片库详情包含可播放剧集', () {
    final detail = demo.fetchDetail('demo-big-buck-bunny');
    expect(detail.playSources.length, 2);
    expect(detail.playSources.first.episodes.first.url, contains('.m3u8'));
    expect(detail.playSources.last.episodes.first.url, endsWith('BigBuckBunny.mp4'));
  });

  test('未知影片抛出 SourceException', () {
    expect(() => demo.fetchDetail('not-exist'), throwsA(isA<SourceException>()));
  });
}
