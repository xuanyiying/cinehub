import 'dart:async';
import 'dart:math' as math;

import 'package:fast_gbk/fast_gbk.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../models/source_config.dart';
import '../models/video.dart';
import 'source_exception.dart';

/// 电影天堂系（www.dytt8899.com、www.xiaopian.net）网页抓取客户端。
///
/// 站点为 GB2312 编码的帝国 CMS 页面，base 取自 SourceConfig.apiBase：
/// - 分类列表页：/html/gndy/dyzz/index.html、index_2.html …
/// - 详情页两种格式：
///   - dytt：/i/{id}.html（条目 id 为纯数字）
///   - xiaopian：/html/{分类}/{日期}/{id}.html（条目 id 为去后缀的完整路径）
///   播放地址在 .player_list（jianpian:// 内嵌 m3u8/ftp），
///   磁力链接在 #downlist。
/// - 搜索：POST /e/search/index.php（关键词需 GBK 编码），302 跳转到结果页。
class DyttClient {
  DyttClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// 列表页不含海报，详情页才有；按片源+条目 id 缓存解析到的海报，避免重复抓取。
  final Map<String, _PosterCacheEntry> _posterCache = {};
  static const int _maxPosterCache = 400;
  static const int _maxPosterLookups = 12;
  static const Duration _posterTtl = Duration(hours: 12);

  static const String _defaultBase = 'https://www.dytt8899.com';

  static const Map<String, String> _headers = {
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
  };

  static const List<VideoCategory> _categories = [
    VideoCategory(id: 'html/gndy/dyzz', name: '最新电影', sourceId: SourceConfig.dyttId),
    VideoCategory(id: 'html/gndy/jddyy', name: '经典电影', sourceId: SourceConfig.dyttId),
    VideoCategory(id: 'html/gndy/jddy', name: '综合电影', sourceId: SourceConfig.dyttId),
    VideoCategory(id: 'html/gndy/china', name: '国内电影', sourceId: SourceConfig.dyttId),
    VideoCategory(id: 'html/gndy/oumei', name: '欧美电影', sourceId: SourceConfig.dyttId),
    VideoCategory(id: 'html/gndy/rihan', name: '日韩电影', sourceId: SourceConfig.dyttId),
    VideoCategory(id: 'html/tv/hytv', name: '华语电视剧', sourceId: SourceConfig.dyttId),
    VideoCategory(id: 'html/tv/oumeitv', name: '欧美电视剧', sourceId: SourceConfig.dyttId),
    VideoCategory(id: 'html/tv/rihantv', name: '日韩电视剧', sourceId: SourceConfig.dyttId),
    VideoCategory(id: 'html/zongyi2013', name: '综艺', sourceId: SourceConfig.dyttId),
    VideoCategory(id: 'html/dongman', name: '动漫', sourceId: SourceConfig.dyttId),
  ];

  Uri _pageUri(String base, String path, int page) {
    final fileName = page <= 1 ? 'index.html' : 'index_$page.html';
    return Uri.parse('$base/$path/$fileName');
  }

  String _baseOf(SourceConfig source) {
    final base = source.apiBase.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    return base.isEmpty ? _defaultBase : base;
  }

  /// 详情页地址：id 为纯数字时是 dytt 的 /i/{id}.html，
  /// 含路径分隔符时是 xiaopian 的完整路径 id。
  Uri detailUri(SourceConfig source, String id) {
    final base = _baseOf(source);
    final cleanId =
        id.trim().replaceAll(RegExp(r'^/+|\.html$', multiLine: false), '');
    if (cleanId.contains('/')) {
      return Uri.parse('$base/$cleanId.html');
    }
    return Uri.parse('$base/i/$cleanId.html');
  }

  Future<String> _fetchHtml(Uri uri, {Map<String, String>? extraHeaders}) async {
    http.Response response;
    try {
      response = await _client
          .get(uri, headers: {..._headers, ...?extraHeaders})
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw const SourceException('请求超时，请检查网络');
    } on SourceException {
      rethrow;
    } catch (e) {
      throw SourceException('网络请求失败：$e');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SourceException('站点返回状态码 ${response.statusCode}');
    }
    return gbk.decode(response.bodyBytes);
  }

  Future<List<VideoCategory>> fetchCategories(SourceConfig source) async {
    return _categories
        .map((c) => VideoCategory(id: c.id, name: c.name, sourceId: source.id))
        .toList();
  }

  Future<VideoPage> fetchList(
    SourceConfig source, {
    int page = 1,
    String? categoryId,
    String? keyword,
  }) async {
    final kw = keyword?.trim();
    if (kw != null && kw.isNotEmpty) {
      return _search(source, kw);
    }
    final path = categoryId?.trim().isNotEmpty == true
        ? categoryId!.trim().replaceAll(RegExp(r'^/+|/+$'), '')
        : _categories.first.id;
    final base = _baseOf(source);
    final uri = _pageUri(base, path, page);
    final doc = html_parser.parse(await _fetchHtml(uri));
    final items = _parseListItems(source, doc);
    return VideoPage(
      items: items,
      page: page,
      pageCount: _parsePageCount(doc),
      total: items.length,
    );
  }

  List<VideoItem> _parseListItems(SourceConfig source, dynamic doc) {
    final items = <VideoItem>[];
    final seen = <String>{};
    for (final anchor in doc.querySelectorAll('a.ulink')) {
      final href = anchor.attributes['href'] ?? '';
      // 两种详情页格式：/i/{数字}.html 或 /html/{分类}/{日期}/{数字}.html。
      final match = RegExp(r'/i/(\d+)\.html').firstMatch(href) ??
          RegExp(r'^(/html/\S+/\d+\.html)$').firstMatch(href);
      if (match == null) continue;
      final id = match.group(1)!.startsWith('/')
          ? match.group(1)!.substring(1).replaceAll('.html', '')
          : match.group(1)!;
      if (!seen.add(id)) continue;
      final title = anchor.text.trim();
      if (title.isEmpty) continue;
      // 同一条目所在表格行内通常有「日期：xxxx-xx-xx 点击：n」信息。
      final row = anchor.parent?.parent?.parent?.parent;
      final rowText = row?.text ?? '';
      final dateMatch =
          RegExp(r'日期：\s*([0-9]{4}-[0-9]{2}-[0-9]{2})').firstMatch(rowText);
      items.add(VideoItem(
        id: id,
        sourceId: source.id,
        sourceName: source.name,
        title: title,
        poster: _cachedPoster(_baseOf(source), id),
        remarks: dateMatch?.group(1),
      ));
    }
    return items;
  }

  int _parsePageCount(dynamic doc) {
    var max = 1;
    for (final option in doc.querySelectorAll('option')) {
      final value = option.attributes['value'] ?? '';
      final match = RegExp(r'index_(\d+)\.html').firstMatch(value);
      if (match != null) {
        max = int.tryParse(match.group(1)!) ?? max;
        if (max > 999) max = 999;
      }
    }
    return max;
  }

  /// 构造 GBK 编码的搜索表单体（站点为 GB2312，UTF-8 关键词搜不到结果）。
  static List<int> buildSearchBody(String keyword) => _gbkFormBody({
        'keyboard': keyword,
        'classid': '0',
        'show': 'title,smalltext',
        'tempid': '1',
        'Submit': '立即搜索',
      });

  Future<VideoPage> _search(SourceConfig source, String keyword) async {
    final base = _baseOf(source);
    final body = buildSearchBody(keyword);

    final request = http.Request('POST', Uri.parse('$base/e/search/index.php'));
    request.headers.addAll({..._headers, 'Content-Type': 'application/x-www-form-urlencoded'});
    request.bodyBytes = body;
    request.followRedirects = false;

    http.Response response;
    try {
      response =
          await _client.send(request).then(http.Response.fromStream).timeout(
                const Duration(seconds: 15),
              );
    } on TimeoutException {
      throw const SourceException('搜索请求超时，请检查网络');
    } catch (e) {
      throw SourceException('搜索请求失败：$e');
    }

    // 帝国 CMS 搜索先 302 到 /e/search/result/?searchid=…，并要求携带 lastsearchtime Cookie。
    final location = response.headers['location'];
    if (response.statusCode >= 300 && response.statusCode < 400 && location != null) {
      final resultUri = Uri.parse('$base/e/search/').resolve(location);
      // 结果页要求 POST 请求（GET 会被站点回退为“最新更新”内容）。
      final cookies = response.headers['set-cookie'];
      final resultRequest = http.Request('POST', resultUri);
      resultRequest.headers.addAll(_headers);
      final cookieHeader = cookies
          ?.split(RegExp(r',(?=[^;]+=\S+;)'))
          .map((c) => c.split(';').first.trim())
          .join('; ');
      if (cookieHeader != null && cookieHeader.isNotEmpty) {
        resultRequest.headers['Cookie'] = cookieHeader;
      }
      final resultResponse = await _client
          .send(resultRequest)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 15));
      if (resultResponse.statusCode < 200 || resultResponse.statusCode >= 300) {
        throw SourceException('搜索返回状态码 ${resultResponse.statusCode}');
      }
      final doc = html_parser.parse(gbk.decode(resultResponse.bodyBytes));
      return VideoPage(
        items: _parseListItems(source, doc),
        page: 1,
        pageCount: 1,
        total: 0,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SourceException('搜索返回状态码 ${response.statusCode}');
    }
    final doc = html_parser.parse(gbk.decode(response.bodyBytes));
    return VideoPage(
      items: _parseListItems(source, doc),
      page: 1,
      pageCount: 1,
      total: 0,
    );
  }

  static List<int> _gbkFormBody(Map<String, String> fields) {
    final bytes = <int>[];
    var first = true;
    fields.forEach((key, value) {
      if (!first) bytes.add(0x26); // &
      first = false;
      void addEncoded(String text) {
        for (final byte in gbk.encode(text)) {
          if (byte >= 0x30 && byte <= 0x39 ||
              byte >= 0x41 && byte <= 0x5A ||
              byte >= 0x61 && byte <= 0x7A ||
              byte == 0x2D || byte == 0x5F || byte == 0x2E || byte == 0x7E) {
            bytes.add(byte);
          } else if (byte == 0x20) {
            bytes.add(0x2B); // +
          } else {
            bytes.addAll('%'.codeUnits);
            bytes.add(_hexChar(byte >> 4));
            bytes.add(_hexChar(byte & 0x0F));
          }
        }
      }

      addEncoded(key);
      bytes.add(0x3D); // =
      addEncoded(value);
    });
    return bytes;
  }

  static int _hexChar(int nibble) {
    const digits = '0123456789ABCDEF';
    return digits.codeUnitAt(nibble & 0x0F);
  }

  Future<VideoDetail> fetchDetail(SourceConfig source, String id) async {
    final cleanId =
        id.trim().replaceAll(RegExp(r'^/+|\.html$', multiLine: false), '');
    final uri = detailUri(source, cleanId);
    final doc = html_parser.parse(await _fetchHtml(uri));

    final title = doc.querySelector('.title_all h1')?.text.trim() ??
        doc.querySelector('title')?.text.split('_').first.trim() ??
        '';
    if (title.isEmpty) {
      throw const SourceException('视频数据解析失败');
    }

    final zoom = doc.querySelector('#Zoom');
    final info = _parseZoomInfo(zoom);

    final base = _baseOf(source);
    final poster = _extractPoster(doc, base);
    if (poster != null) _cachePoster(base, cleanId, poster);

    final item = VideoItem(
      id: cleanId,
      sourceId: source.id,
      sourceName: source.name,
      title: title,
      poster: poster,
      year: info['年代'],
      area: info['产地'],
      typeName: info['类别'],
      actor: info['主演'],
      director: info['导演'],
      score: info['评分'],
      description: info['简介'],
    );

    final playSources = _parsePlaySources(doc);
    if (playSources.isEmpty) {
      throw const SourceException('该视频暂无可用播放地址');
    }
    return VideoDetail(item: item, playSources: playSources);
  }

  /// 简介区字段，注意「◎年　　代」这类标签内部含全角空格填充。
  static const List<String> _zoomLabels = [
    '豆瓣评分',
    '年代',
    '产地',
    '类别',
    '导演',
    '主演',
    '简介',
  ];

  Map<String, String> _parseZoomInfo(dynamic zoom) {
    final result = <String, String>{};
    if (zoom == null) return result;
    // 简介区以 <br /> 分隔的 ◎ 字段都在同一行内，先换行再提取纯文本。
    final rawHtml = zoom.innerHtml ?? '';
    final withBreaks = rawHtml.replaceAll(
      RegExp(r'<br\s*/?>', caseSensitive: false),
      '\n',
    );
    final text = html_parser.parse(withBreaks).body?.text ?? '';
    final lines = text.split('\n');
    var currentKey = '';
    final introBuffer = <String>[];
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('◎')) {
        // 去掉全部空白后再匹配标签前缀，避免字段名内部的全角空格干扰。
        final collapsed = line.replaceAll(RegExp(r'[\s　]+'), '');
        String? key;
        for (final candidate in _zoomLabels) {
          if (collapsed.startsWith('◎$candidate')) {
            key = candidate;
            break;
          }
        }
        if (key == null) {
          currentKey = '';
          continue;
        }
        final value = collapsed.substring(1 + key.length).trim();
        currentKey = key;
        switch (key) {
          case '年代':
            result['年代'] = value;
            break;
          case '产地':
            result['产地'] = value;
            break;
          case '类别':
            result['类别'] = value;
            break;
          case '导演':
            result['导演'] = value;
            break;
          case '主演':
            result['主演'] = value;
            break;
          case '豆瓣评分':
            final score = RegExp(r'[\d.]+').firstMatch(value)?.group(0);
            if (score != null && score != '0' && score != '0.0') {
              result['评分'] = score;
            }
            break;
          case '简介':
            if (value.isNotEmpty) introBuffer.add(value);
            break;
        }
      } else if (currentKey == '简介' && introBuffer.length < 30) {
        introBuffer.add(line);
      } else if (currentKey == '主演' && result['主演'] != null) {
        result['主演'] = '${result['主演']} $line';
      }
    }
    if (introBuffer.isNotEmpty) {
      result['简介'] = introBuffer.join('\n');
    }
    return result;
  }

  List<PlaySource> _parsePlaySources(dynamic doc) {
    final online = <Episode>[];
    final magnets = <Episode>[];

    // .player_list 内的 jianpian:// 链接：path= 后面是真实播放地址（m3u8 或 ftp）。
    for (final anchor in doc.querySelectorAll('.player_list li a')) {
      final href = anchor.attributes['href'] ?? '';
      if (!href.startsWith('jianpian://')) continue;
      final sep = href.indexOf('path=');
      if (sep == -1) continue;
      final url = href.substring(sep + 5).trim();
      if (url.isEmpty) continue;
      if (!url.startsWith('http://') && !url.startsWith('https://')) continue;
      final name = anchor.text.trim().isEmpty ? '正片' : anchor.text.trim();
      if (!online.any((e) => e.url == url)) {
        online.add(Episode(name: name, url: url));
      }
    }

    // #downlist 内的磁力链接（新片可能延迟放出，此时为占位符）。
    for (final anchor in doc.querySelectorAll('#downlist a')) {
      final href = anchor.attributes['href'] ?? '';
      if (!href.startsWith('magnet:')) continue;
      if (magnets.any((e) => e.url == href)) continue;
      final dn = RegExp(r'[?&]dn=([^&]+)').firstMatch(href)?.group(1);
      // dn 参数多为未做百分号编码的原始文件名，解码失败时直接使用原文。
      var name = dn ?? anchor.text.trim();
      try {
        name = Uri.decodeComponent(name);
      } on ArgumentError {
        // ignore: 保持原始值
      }
      name = name.replaceAll(RegExp(r'\[电影天堂[^\]]*\]'), '').trim();
      if (name.isEmpty) name = '磁力下载${magnets.length + 1}';
      magnets.add(Episode(name: name, url: href));
    }

    final result = <PlaySource>[];
    if (online.isNotEmpty) {
      result.add(PlaySource(name: '在线播放', episodes: online));
    }
    if (magnets.isNotEmpty) {
      result.add(PlaySource(name: '磁力下载', episodes: magnets));
    }
    return result;
  }

  // ---------- 海报补全 ----------

  /// 电影天堂列表页没有海报缩略图，需从详情页 #Zoom 提取。
  /// 限制并发与条目数量，避免首页首屏被大量详情页请求拖慢。
  Future<Map<String, String>> fetchPosters(
    SourceConfig source,
    List<VideoItem> items,
  ) async {
    final base = _baseOf(source);
    final result = <String, String>{};
    final pending = <VideoItem>[];
    for (final item in items) {
      if (item.poster != null && item.poster!.isNotEmpty) continue;
      if (_hasValidCache(base, item.id)) {
        final cached = _cachedPoster(base, item.id);
        if (cached != null) result[item.id] = cached;
        continue;
      }
      if (!pending.any((e) => e.id == item.id)) pending.add(item);
      if (pending.length >= _maxPosterLookups) break;
    }
    if (pending.isEmpty) return result;

    final queue = List<VideoItem>.from(pending);
    final workers = List.generate(
      math.min(4, queue.length),
      (_) => () async {
        while (queue.isNotEmpty) {
          final item = queue.removeAt(0);
          final poster = await _fetchPosterById(source, item.id, base);
          _cachePoster(base, item.id, poster);
          if (poster != null) result[item.id] = poster;
        }
      },
    );
    await Future.wait(workers.map((worker) => worker()));
    return result;
  }

  Future<String?> _fetchPosterById(
    SourceConfig source,
    String id,
    String base,
  ) async {
    try {
      final response = await _client
          .get(detailUri(source, id), headers: _headers)
          .timeout(const Duration(seconds: 6));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final doc = html_parser.parse(gbk.decode(response.bodyBytes));
      return _extractPoster(doc, base);
    } catch (_) {
      return null;
    }
  }

  String? _extractPoster(dynamic doc, String base) {
    final zoom = doc.querySelector('#Zoom');
    if (zoom != null) {
      for (final img in zoom.querySelectorAll('img')) {
        final src = img.attributes['src'] ?? img.attributes['data-src'];
        final poster = _resolvePosterUrl(src, base);
        if (poster != null) return poster;
      }
    }
    for (final selector in const ['#Zoom img', '.pic img', 'img[src*="pic"]']) {
      final img = doc.querySelector(selector);
      final poster = _resolvePosterUrl(
        img?.attributes['src'] ?? img?.attributes['data-src'],
        base,
      );
      if (poster != null) return poster;
    }
    return null;
  }

  static String? _resolvePosterUrl(String? raw, String base) {
    var src = raw?.trim();
    if (src == null || src.isEmpty) return null;
    if (src.startsWith('//')) {
      src = 'https:$src';
    } else if (src.startsWith('/')) {
      src = '$base$src';
    } else if (!src.startsWith('http://') && !src.startsWith('https://')) {
      src = '$base/$src';
    }
    final uri = Uri.tryParse(src);
    if (uri == null) return null;
    // Android 9+ 默认禁止明文 HTTP 图片，优先升级 HTTPS。
    if (uri.scheme == 'http') return uri.replace(scheme: 'https').toString();
    if (uri.scheme != 'https') return null;
    return src;
  }

  static String _cacheKey(String base, String id) => '$base|$id';

  bool _hasValidCache(String base, String id) {
    final entry = _posterCache[_cacheKey(base, id)];
    if (entry == null) return false;
    final ttl = entry.url == null
        ? const Duration(minutes: 10)
        : _posterTtl;
    if (DateTime.now().difference(entry.fetchedAt) > ttl) {
      _posterCache.remove(_cacheKey(base, id));
      return false;
    }
    return true;
  }

  String? _cachedPoster(String base, String id) {
    if (!_hasValidCache(base, id)) return null;
    return _posterCache[_cacheKey(base, id)]?.url;
  }

  void _cachePoster(String base, String id, String? url) {
    final key = _cacheKey(base, id);
    if (_posterCache.length >= _maxPosterCache && !_posterCache.containsKey(key)) {
      _posterCache.remove(_posterCache.keys.first);
    }
    _posterCache[key] = _PosterCacheEntry(url, DateTime.now());
  }
}

class _PosterCacheEntry {
  const _PosterCacheEntry(this.url, this.fetchedAt);

  final String? url;
  final DateTime fetchedAt;
}

