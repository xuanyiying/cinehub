import '../models/source_config.dart';
import '../models/video.dart';
import 'cms_client.dart';
import 'demo_source.dart';

class SourceRepository {
  SourceRepository({CmsClient? cms, DemoSource demo = const DemoSource()})
      : _cms = cms ?? CmsClient(),
        _demo = demo;

  final CmsClient _cms;
  final DemoSource _demo;

  Future<List<VideoCategory>> categories(SourceConfig source) {
    if (source.isDemo) return Future.value(DemoSource.categories);
    return _cms.fetchCategories(source);
  }

  Future<VideoPage> list(
    SourceConfig source, {
    int page = 1,
    String? categoryId,
    String? keyword,
  }) {
    if (source.isDemo) {
      return Future.value(
        _demo.fetchPage(page: page, categoryId: categoryId, keyword: keyword),
      );
    }
    return _cms.fetchList(
      source,
      page: page,
      categoryId: categoryId,
      keyword: keyword,
    );
  }

  Future<VideoDetail> detail(SourceConfig source, String id) {
    if (source.isDemo) return Future.value(_demo.fetchDetail(id));
    return _cms.fetchDetail(source, id);
  }
}
