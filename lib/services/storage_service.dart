import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/history.dart';
import '../models/source_config.dart';
import '../models/video.dart';

class StorageService {
  StorageService._(this._prefs);

  final SharedPreferences _prefs;

  static const _kSources = 'cinehub.sources.v1';
  static const _kFavorites = 'cinehub.favorites.v1';
  static const _kHistory = 'cinehub.history.v1';
  static const _kSearchHistory = 'cinehub.search_history.v1';
  static const _kPreferredSource = 'cinehub.preferred_source.v1';

  static Future<StorageService> init() async {
    final prefs = await SharedPreferences.getInstance();
    return StorageService._(prefs);
  }

  List<SourceConfig> loadSources() {
    final raw = _prefs.getString(_kSources);
    if (raw == null) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((e) => SourceConfig.fromJson(Map<String, dynamic>.from(e)))
          .where((s) => s.id.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveSources(List<SourceConfig> sources) {
    return _prefs.setString(
      _kSources,
      jsonEncode(sources.map((e) => e.toJson()).toList()),
    );
  }

  List<VideoItem> loadFavorites() {
    final raw = _prefs.getString(_kFavorites);
    if (raw == null) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((e) => VideoItem.fromJson(Map<String, dynamic>.from(e)))
          .where((v) => v.id.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveFavorites(List<VideoItem> favorites) {
    return _prefs.setString(
      _kFavorites,
      jsonEncode(favorites.map((e) => e.toJson()).toList()),
    );
  }

  List<HistoryEntry> loadHistory() {
    final raw = _prefs.getString(_kHistory);
    if (raw == null) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((e) => HistoryEntry.fromJson(Map<String, dynamic>.from(e)))
          .where((h) => h.video.id.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveHistory(List<HistoryEntry> history) {
    return _prefs.setString(
      _kHistory,
      jsonEncode(history.map((e) => e.toJson()).toList()),
    );
  }

  List<String> loadSearchHistory() {
    return _prefs.getStringList(_kSearchHistory) ?? [];
  }

  Future<void> saveSearchHistory(List<String> keywords) {
    return _prefs.setStringList(_kSearchHistory, keywords);
  }

  String? loadPreferredSourceId() => _prefs.getString(_kPreferredSource);

  Future<void> savePreferredSourceId(String? id) {
    if (id == null) return _prefs.remove(_kPreferredSource);
    return _prefs.setString(_kPreferredSource, id);
  }

  bool loadBuiltinMigrated(String name) =>
      _prefs.getBool('cinehub.builtin_$name.v1') ?? false;

  Future<void> saveBuiltinMigrated(String name) =>
      _prefs.setBool('cinehub.builtin_$name.v1', true);
}
