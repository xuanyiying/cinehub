import 'package:flutter/foundation.dart' show ChangeNotifier;

import '../models/history.dart';
import '../models/source_config.dart';
import '../models/video.dart';
import '../services/source_repository.dart';
import '../services/storage_service.dart';

class SearchResult {
  const SearchResult({
    required this.items,
    required this.failedSources,
    required this.totalSources,
  });

  final List<VideoItem> items;
  final int failedSources;
  final int totalSources;
}

class AppState extends ChangeNotifier {
  AppState(this._storage, this._repository);

  final StorageService _storage;
  final SourceRepository _repository;

  bool _initialized = false;
  List<SourceConfig> _sources = [];
  List<VideoItem> _favorites = [];
  List<HistoryEntry> _history = [];
  List<String> _searchHistory = [];
  String? _preferredSourceId;

  bool get initialized => _initialized;
  List<SourceConfig> get sources => List.unmodifiable(_sources);
  List<SourceConfig> get enabledSources =>
      _sources.where((s) => s.enabled).toList(growable: false);
  List<VideoItem> get favorites => List.unmodifiable(_favorites);
  List<HistoryEntry> get history => List.unmodifiable(_history);
  List<String> get searchHistory => List.unmodifiable(_searchHistory);

  SourceConfig? get currentSource {
    final enabled = enabledSources;
    if (enabled.isEmpty) return null;
    if (_preferredSourceId != null) {
      for (final s in enabled) {
        if (s.id == _preferredSourceId) return s;
      }
    }
    return enabled.first;
  }

  SourceConfig? sourceById(String id) {
    for (final s in _sources) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// 随版本新增的内置源；老用户通过一次性迁移标记自动追加，删除后不再回填。
  static const List<SourceConfig> _builtinSources = [
    SourceConfig.dyttSource,
    SourceConfig.xiaopianSource,
    SourceConfig.ffzySource,
    SourceConfig.zy360Source,
  ];

  /// 迁移标记 key 与历史存储保持一致：去掉 builtin- 前缀（dytt / xiaopian / …）。
  static String _builtinMigrationKey(String id) =>
      id.replaceFirst('builtin-', '');

  Future<void> init() async {
    _sources = _storage.loadSources();
    _sources =
        _sources.where((s) => s.id != 'builtin-demo' && s.type.name != 'demo').toList();
    if (_sources.isEmpty) {
      _sources = List.of(_builtinSources);
      await _storage.saveSources(_sources);
    }
    for (final source in _builtinSources) {
      final key = _builtinMigrationKey(source.id);
      final migrated = _storage.loadBuiltinMigrated(key);
      if (_sources.isNotEmpty &&
          !_sources.any((s) => s.id == source.id) &&
          !migrated) {
        _sources = [..._sources, source];
        await _storage.saveSources(_sources);
      }
      if (!migrated) {
        await _storage.saveBuiltinMigrated(key);
      }
    }
    _favorites = _storage.loadFavorites();
    _history = _storage.loadHistory();
    _searchHistory = _storage.loadSearchHistory();
    _preferredSourceId = _storage.loadPreferredSourceId();
    _initialized = true;
    notifyListeners();
  }

  // ---------- 片源管理 ----------

  Future<void> addSource(SourceConfig source) async {
    _sources = [..._sources, source];
    await _storage.saveSources(_sources);
    notifyListeners();
  }

  Future<void> updateSource(SourceConfig source) async {
    _sources = _sources.map((s) => s.id == source.id ? source : s).toList();
    await _storage.saveSources(_sources);
    notifyListeners();
  }

  Future<void> removeSource(String id) async {
    _sources = _sources.where((s) => s.id != id).toList();
    if (_preferredSourceId == id) _preferredSourceId = null;
    await _storage.saveSources(_sources);
    await _storage.savePreferredSourceId(_preferredSourceId);
    notifyListeners();
  }

  Future<void> setPreferredSource(String id) async {
    _preferredSourceId = id;
    await _storage.savePreferredSourceId(id);
    notifyListeners();
  }

  Future<String> testSource(SourceConfig source) async {
    final cats = await _repository.categories(source);
    if (cats.isEmpty) return '连接成功，但未获取到分类';
    return '连接成功，共 ${cats.length} 个分类';
  }

  // ---------- 数据获取 ----------

  Future<List<VideoCategory>> loadCategories(SourceConfig source) =>
      _repository.categories(source);

  Future<VideoPage> loadList(
    SourceConfig source, {
    int page = 1,
    String? categoryId,
    String? keyword,
  }) =>
      _repository.list(
        source,
        page: page,
        categoryId: categoryId,
        keyword: keyword,
      );

  Future<VideoDetail> loadDetail(SourceConfig source, String id) =>
      _repository.detail(source, id);

  Future<Map<String, String>> loadPosters(
    SourceConfig source,
    List<VideoItem> items,
  ) =>
      _repository.posters(source, items);

  Future<SearchResult> search(String keyword) async {
    final kw = keyword.trim();
    final sources = enabledSources;
    final pages = await Future.wait(
      sources.map((s) async {
        try {
          return await _repository.list(s, keyword: kw, page: 1);
        } catch (_) {
          return null;
        }
      }),
    );
    final items = <VideoItem>[];
    var failed = 0;
    for (final page in pages) {
      if (page == null) {
        failed++;
      } else {
        items.addAll(page.items);
      }
    }
    return SearchResult(
      items: items,
      failedSources: failed,
      totalSources: sources.length,
    );
  }

  // ---------- 收藏 ----------

  bool isFavorite(String sourceId, String id) =>
      _favorites.any((f) => f.sourceId == sourceId && f.id == id);

  Future<void> toggleFavorite(VideoItem item) async {
    if (isFavorite(item.sourceId, item.id)) {
      _favorites = _favorites
          .where((f) => !(f.sourceId == item.sourceId && f.id == item.id))
          .toList();
    } else {
      _favorites = [item, ..._favorites];
    }
    await _storage.saveFavorites(_favorites);
    notifyListeners();
  }

  // ---------- 播放历史 ----------

  HistoryEntry? historyFor(VideoItem item) {
    for (final h in _history) {
      if (h.video.sourceId == item.sourceId && h.video.id == item.id) {
        return h;
      }
    }
    return null;
  }

  Future<void> recordHistory({
    required VideoItem video,
    required int playSourceIndex,
    required int episodeIndex,
    required String episodeName,
    required int positionMs,
    required int durationMs,
  }) async {
    final entry = HistoryEntry(
      video: video,
      playSourceIndex: playSourceIndex,
      episodeIndex: episodeIndex,
      episodeName: episodeName,
      positionMs: positionMs,
      durationMs: durationMs,
      updatedAt: DateTime.now(),
    );
    _history = [
      entry,
      ..._history.where(
        (h) => !(h.video.sourceId == video.sourceId && h.video.id == video.id),
      ),
    ];
    if (_history.length > 100) _history = _history.sublist(0, 100);
    await _storage.saveHistory(_history);
    notifyListeners();
  }

  Future<void> removeHistory(VideoItem video) async {
    _history = _history
        .where(
          (h) => !(h.video.sourceId == video.sourceId && h.video.id == video.id),
        )
        .toList();
    await _storage.saveHistory(_history);
    notifyListeners();
  }

  Future<void> clearHistory() async {
    _history = [];
    await _storage.saveHistory(_history);
    notifyListeners();
  }

  // ---------- 搜索历史 ----------

  Future<void> recordSearchHistory(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return;
    _searchHistory = [kw, ..._searchHistory.where((e) => e != kw)];
    if (_searchHistory.length > 20) {
      _searchHistory = _searchHistory.sublist(0, 20);
    }
    await _storage.saveSearchHistory(_searchHistory);
    notifyListeners();
  }

  Future<void> clearSearchHistory() async {
    _searchHistory = [];
    await _storage.saveSearchHistory(_searchHistory);
    notifyListeners();
  }
}
