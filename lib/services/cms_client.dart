import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/source_config.dart';
import '../models/video.dart';
import 'source_exception.dart';

/// 兼容苹果CMS V10 JSON 接口（/api.php/provide/vod/）的客户端。
class CmsClient {
  CmsClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const Map<String, String> _headers = {
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
    'Accept': 'application/json, text/plain, */*',
  };

  Uri _endpointUri(String apiBase, Map<String, String> params) {
    final raw = apiBase.trim();
    if (raw.isEmpty) {
      throw const SourceException('接口地址为空');
    }
    Uri parsed;
    try {
      parsed = Uri.parse(raw);
    } on FormatException {
      throw const SourceException('接口地址格式不正确');
    }
    if (parsed.scheme != 'http' && parsed.scheme != 'https') {
      throw const SourceException('接口地址需以 http:// 或 https:// 开头');
    }
    var path = parsed.path;
    if (path.isEmpty || path == '/') {
      path = '/api.php/provide/vod/';
    } else if (!path.endsWith('/')) {
      path = '$path/';
    }
    return parsed.replace(
      path: path,
      queryParameters: {...parsed.queryParameters, ...params},
    );
  }

  Future<Map<String, dynamic>> _getJson(
    SourceConfig source,
    Map<String, String> params,
  ) async {
    final uri = _endpointUri(source.apiBase, params);
    http.Response response;
    try {
      response = await _client
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw const SourceException('请求超时，请检查网络或接口地址');
    } on SourceException {
      rethrow;
    } catch (e) {
      throw SourceException('网络请求失败：$e');
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SourceException('接口返回状态码 ${response.statusCode}');
    }

    final body = utf8.decode(response.bodyBytes, allowMalformed: true);
    dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw const SourceException('接口返回的不是有效的 JSON 数据');
    }
    if (decoded is! Map) {
      throw const SourceException('接口返回的数据结构异常');
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<List<VideoCategory>> fetchCategories(SourceConfig source) async {
    final result = <VideoCategory>[];
    final json = await _getJson(source, {'ac': 'class'});
    final list = json['list'];
    if (list is List) {
      for (final raw in list) {
        if (raw is! Map) continue;
        final id = _str(raw['type_id'] ?? raw['id']);
        final name = _str(raw['type_name'] ?? raw['name']);
        // 部分站点（非凡/360 等）ac=class 实际返回 videolist 行，需按 type_id 去重。
        if (id != null && name != null && !result.any((c) => c.id == id)) {
          result.add(VideoCategory(id: id, name: name, sourceId: source.id));
        }
      }
    }
    if (result.isEmpty) {
      final fallback = await _getJson(source, {'ac': 'videolist', 'pg': '1'});
      final items = fallback['list'];
      if (items is List) {
        for (final raw in items) {
          if (raw is! Map) continue;
          final id = _str(raw['type_id']);
          final name = _str(raw['type_name']);
          if (id != null &&
              name != null &&
              !result.any((c) => c.id == id)) {
            result.add(VideoCategory(id: id, name: name, sourceId: source.id));
          }
        }
      }
    }
    return result;
  }

  Future<VideoPage> fetchList(
    SourceConfig source, {
    int page = 1,
    String? categoryId,
    String? keyword,
  }) async {
    final params = <String, String>{
      'ac': 'videolist',
      'pg': '$page',
    };
    if (categoryId != null && categoryId.isNotEmpty) {
      params['t'] = categoryId;
    }
    final kw = keyword?.trim();
    if (kw != null && kw.isNotEmpty) {
      params['wd'] = kw;
    }
    final json = await _getJson(source, params);
    final rawList = json['list'];
    final items = <VideoItem>[];
    if (rawList is List) {
      for (final raw in rawList) {
        if (raw is! Map) continue;
        final item = _parseItem(source, Map<String, dynamic>.from(raw));
        if (item != null) items.add(item);
      }
    }
    return VideoPage(
      items: items,
      page: _toInt(json['page']) ?? page,
      pageCount: _toInt(json['pagecount']) ?? 1,
      total: _toInt(json['total']) ?? items.length,
    );
  }

  Future<VideoDetail> fetchDetail(SourceConfig source, String id) async {
    Map<String, dynamic>? raw;
    SourceException? lastError;
    for (final ac in const ['detail', 'videolist']) {
      try {
        final json = await _getJson(source, {'ac': ac, 'ids': id});
        final list = json['list'];
        if (list is List && list.isNotEmpty && list.first is Map) {
          final candidate = Map<String, dynamic>.from(list.first as Map);
          raw = candidate;
          if (_str(candidate['vod_play_url']) != null) break;
        }
      } on SourceException catch (e) {
        lastError = e;
      }
    }
    if (raw == null) {
      throw lastError ?? const SourceException('未找到该视频详情');
    }
    final item = _parseItem(source, raw);
    if (item == null) {
      throw const SourceException('视频数据解析失败');
    }
    final playSources = _parsePlaySources(raw);
    if (playSources.isEmpty) {
      throw const SourceException('该视频暂无可用播放地址');
    }
    return VideoDetail(item: item, playSources: playSources);
  }

  VideoItem? _parseItem(SourceConfig source, Map<String, dynamic> raw) {
    final id = _str(raw['vod_id'] ?? raw['id']);
    final title = _str(raw['vod_name'] ?? raw['name']);
    if (id == null || title == null) return null;
    final content = _str(raw['vod_content'] ?? raw['vod_blurb']);
    final score = _str(raw['vod_score'] ?? raw['vod_douban_score']);
    return VideoItem(
      id: id,
      sourceId: source.id,
      sourceName: source.name,
      title: title,
      poster: _resolvePosterUrl(
        _str(raw['vod_pic'] ?? raw['vod_pic_thumb']),
        source.apiBase,
      ),
      remarks: _str(raw['vod_remarks']),
      year: _str(raw['vod_year']),
      area: _str(raw['vod_area']),
      typeName: _str(raw['type_name'] ?? raw['vod_class']),
      actor: _str(raw['vod_actor']),
      director: _str(raw['vod_director']),
      description: content == null ? null : _stripHtml(content),
      score: score != null && score != '0' && score != '0.0' ? score : null,
    );
  }

  List<PlaySource> _parsePlaySources(Map<String, dynamic> raw) {
    final urlRaw = raw['vod_play_url']?.toString() ?? '';
    final fromRaw = raw['vod_play_from']?.toString() ?? '';
    if (urlRaw.trim().isEmpty) return const [];

    final urlGroups = urlRaw.split(r'$$$');
    final fromGroups = fromRaw.split(r'$$$');
    final result = <PlaySource>[];

    for (var i = 0; i < urlGroups.length; i++) {
      final group = urlGroups[i].trim();
      if (group.isEmpty) continue;
      final episodes = <Episode>[];
      for (final rawSegment in group.split('#')) {
        final segment = rawSegment.trim();
        if (segment.isEmpty) continue;
        final sep = segment.indexOf(r'$');
        String name;
        String url;
        if (sep == -1) {
          name = '第${episodes.length + 1}集';
          url = segment;
        } else {
          name = segment.substring(0, sep).trim();
          url = segment.substring(sep + 1).trim();
        }
        if (url.isEmpty) continue;
        if (name.isEmpty) name = '第${episodes.length + 1}集';
        episodes.add(Episode(name: name, url: url));
      }
      if (episodes.isEmpty) continue;
      var name = i < fromGroups.length ? fromGroups[i].trim() : '';
      if (name.isEmpty) name = '线路${i + 1}';
      result.add(PlaySource(name: name, episodes: episodes));
    }
    return result;
  }

  /// 补全相对海报地址，并跳过防盗链常见的明文 HTTP 限制。
  static String? _resolvePosterUrl(String? raw, String apiBase) {
    if (raw == null || raw.isEmpty) return null;
    var src = raw.split(RegExp(r'[,|;\s]')).first.trim();
    if (src.isEmpty) return null;
    if (src.startsWith('//')) {
      src = 'https:$src';
    } else if (!src.startsWith('http://') && !src.startsWith('https://')) {
      final base = Uri.tryParse(apiBase);
      final root = base == null
          ? null
          : Uri(scheme: base.scheme, host: base.host, port: base.port);
      if (root == null) return null;
      src = root.resolve(src).toString();
    }
    final uri = Uri.tryParse(src);
    if (uri == null) return null;
    if (uri.scheme == 'http') return uri.replace(scheme: 'https').toString();
    return uri.scheme == 'https' ? src : null;
  }

  static String? _str(dynamic value) {
    if (value == null) return null;
    final text = value.toString().trim();
    return text.isEmpty ? null : text;
  }

  static int? _toInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString().trim());
  }

  static String _stripHtml(String input) {
    var text = input
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '');
    const entities = {
      '&nbsp;': ' ',
      '&amp;': '&',
      '&lt;': '<',
      '&gt;': '>',
      '&quot;': '"',
      '&#39;': "'",
      '&apos;': "'",
    };
    entities.forEach((key, value) {
      text = text.replaceAll(key, value);
    });
    return text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .join('\n');
  }
}
