import '../models/source_config.dart';
import '../models/video.dart';
import 'cms_client.dart';
import 'dytt_client.dart';

class SourceRepository {
  SourceRepository({
    CmsClient? cms,
    DyttClient? dytt,
  })  : _cms = cms ?? CmsClient(),
        _dytt = dytt ?? DyttClient();

  final CmsClient _cms;
  final DyttClient _dytt;

  Future<List<VideoCategory>> categories(SourceConfig source) {
    if (source.isHtml) return _dytt.fetchCategories(source);
    return _cms.fetchCategories(source);
  }

  Future<VideoPage> list(
    SourceConfig source, {
    int page = 1,
    String? categoryId,
    String? keyword,
  }) {
    if (source.isHtml) {
      return _dytt.fetchList(
        source,
        page: page,
        categoryId: categoryId,
        keyword: keyword,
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
    if (source.isHtml) return _dytt.fetchDetail(source, id);
    return _cms.fetchDetail(source, id);
  }

  /// 为站点抓取类片源异步补全列表海报（CMS 片源海报已随列表返回）。
  Future<Map<String, String>> posters(
    SourceConfig source,
    List<VideoItem> items,
  ) {
    if (!source.isHtml) return Future.value(const {});
    return _dytt.fetchPosters(source, items);
  }
}
