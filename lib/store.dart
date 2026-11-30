/// Local-only stores: favorites, watch history + resume positions,
/// search history. No login, no account, everything in SharedPreferences.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// One video the user starred. Tapping the star again removes it.
class FavoritesStore extends ChangeNotifier {
  FavoritesStore._(this._prefs) {
    final raw = _prefs.getStringList(_key) ?? const [];
    for (final item in raw) {
      try {
        final data = jsonDecode(item);
        if (data is Map<String, dynamic>) _items.add(VodItem.fromJson(data));
      } catch (_) {
        // Skip one corrupt entry.
      }
    }
  }

  static const _key = 'movie_favorites_v1';

  final SharedPreferences _prefs;
  final List<VodItem> _items = [];

  static Future<FavoritesStore> load() async {
    return FavoritesStore._(await SharedPreferences.getInstance());
  }

  /// Empty in-memory instance, used only when the platform prefs store
  /// is unavailable so startup can still proceed with defaults.
  static Future<FavoritesStore> empty() async {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues(<String, Object>{});
    return FavoritesStore._(await SharedPreferences.getInstance());
  }

  List<VodItem> get items => List.unmodifiable(_items);

  bool isFavorite(String key) => _items.any((v) => v.key == key);

  Future<void> toggle(VodItem video) async {
    if (isFavorite(video.key)) {
      _items.removeWhere((v) => v.key == video.key);
    } else {
      _items.insert(0, video);
    }
    await _persist();
    notifyListeners();
  }

  Future<void> remove(String key) async {
    _items.removeWhere((v) => v.key == key);
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    await _prefs.setStringList(
      _key,
      _items.map((v) => jsonEncode(v.toJson())).toList(),
    );
  }
}

/// One watched episode with its resume position.
class WatchEntry {
  const WatchEntry({
    required this.video,
    required this.episodeName,
    required this.episodeUrl,
    required this.positionSec,
    required this.durationSec,
    required this.updatedAtMs,
  });

  factory WatchEntry.fromJson(Map<String, dynamic> json) {
    return WatchEntry(
      video: VodItem.fromJson(json['video'] as Map<String, dynamic>),
      episodeName: (json['episodeName'] as String?) ?? '',
      episodeUrl: (json['episodeUrl'] as String?) ?? '',
      positionSec: json['positionSec'] is num
          ? (json['positionSec'] as num).toInt()
          : 0,
      durationSec: json['durationSec'] is num
          ? (json['durationSec'] as num).toInt()
          : 0,
      updatedAtMs: json['updatedAtMs'] is num
          ? (json['updatedAtMs'] as num).toInt()
          : 0,
    );
  }

  final VodItem video;
  final String episodeName;
  final String episodeUrl;
  final int positionSec;
  final int durationSec;
  final int updatedAtMs;

  Map<String, dynamic> toJson() => {
    'video': video.toJson(),
    'episodeName': episodeName,
    'episodeUrl': episodeUrl,
    'positionSec': positionSec,
    'durationSec': durationSec,
    'updatedAtMs': updatedAtMs,
  };

  /// Resume makes sense only when meaningfully into the video and not
  /// basically finished.
  bool get canResume {
    if (positionSec <= 15) return false;
    if (durationSec <= 0) return true;
    return positionSec < durationSec - 30;
  }

  String get positionLabel {
    final m = positionSec ~/ 60;
    final s = positionSec % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  double get progress =>
      durationSec > 0 ? (positionSec / durationSec).clamp(0.0, 1.0) : 0;

  /// Unique key for one episode of one title on one source.
  String get episodeKey => '${video.key}|$episodeName';
}

/// Watch history + resume positions, most recent first, capped at 100.
class WatchStore extends ChangeNotifier {
  WatchStore._(this._prefs) {
    final raw = _prefs.getStringList(_key) ?? const [];
    for (final item in raw) {
      try {
        final data = jsonDecode(item);
        if (data is Map<String, dynamic>) {
          _entries.add(WatchEntry.fromJson(data));
        }
      } catch (_) {
        // Skip one corrupt entry.
      }
    }
  }

  static const _key = 'movie_watch_history_v1';
  static const _maxEntries = 100;

  final SharedPreferences _prefs;
  final List<WatchEntry> _entries = [];

  static Future<WatchStore> load() async {
    return WatchStore._(await SharedPreferences.getInstance());
  }

  /// Empty in-memory instance, used only when the platform prefs store
  /// is unavailable so startup can still proceed with defaults.
  static Future<WatchStore> empty() async {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues(<String, Object>{});
    return WatchStore._(await SharedPreferences.getInstance());
  }

  List<WatchEntry> get entries => List.unmodifiable(_entries);

  List<WatchEntry> get continueWatching =>
      _entries.where((e) => e.canResume).toList();

  WatchEntry? resumeForEpisode(String episodeKey) {
    for (final entry in _entries) {
      if (entry.episodeKey == episodeKey) return entry;
    }
    return null;
  }

  WatchEntry? latestForTitle(String titleKey) {
    for (final entry in _entries) {
      if (entry.video.key == titleKey) return entry;
    }
    return null;
  }

  /// 累计观影时长（分钟，按各集看过的位置累加估算）。
  int get totalWatchMinutes {
    var seconds = 0;
    for (final e in _entries) {
      seconds += e.positionSec;
    }
    return seconds ~/ 60;
  }

  /// Called while playing (throttled by the caller) and on pause/dispose.
  /// A finished episode (within 30s of the end) drops its resume position
  /// but stays in history at position 0.
  Future<void> record(
    VodItem video,
    String episodeName,
    String episodeUrl,
    int positionSec,
    int durationSec,
  ) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final finished = durationSec > 0 && positionSec >= durationSec - 30;
    final entry = WatchEntry(
      video: video,
      episodeName: episodeName,
      episodeUrl: episodeUrl,
      positionSec: finished ? 0 : positionSec,
      durationSec: durationSec,
      updatedAtMs: now,
    );
    final key = entry.episodeKey;
    _entries.removeWhere((e) => e.episodeKey == key);
    _entries.insert(0, entry);
    if (_entries.length > _maxEntries) {
      _entries.removeRange(_maxEntries, _entries.length);
    }
    await _persist();
    notifyListeners();
  }

  Future<void> clear() async {
    _entries.clear();
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    await _prefs.setStringList(
      _key,
      _entries.map((e) => jsonEncode(e.toJson())).toList(),
    );
  }
}

/// Last search keywords, most recent first, capped at 10.
class SearchHistoryStore extends ChangeNotifier {
  SearchHistoryStore._(this._prefs) {
    _items.addAll(_prefs.getStringList(_key) ?? const []);
  }

  static const _key = 'movie_search_history_v1';
  static const _maxItems = 10;

  final SharedPreferences _prefs;
  final List<String> _items = [];

  static Future<SearchHistoryStore> load() async {
    return SearchHistoryStore._(await SharedPreferences.getInstance());
  }

  /// Empty in-memory instance, used only when the platform prefs store
  /// is unavailable so startup can still proceed with defaults.
  static Future<SearchHistoryStore> empty() async {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues(<String, Object>{});
    return SearchHistoryStore._(await SharedPreferences.getInstance());
  }

  List<String> get items => List.unmodifiable(_items);

  Future<void> add(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    _items.remove(q);
    _items.insert(0, q);
    if (_items.length > _maxItems) {
      _items.removeRange(_maxItems, _items.length);
    }
    await _prefs.setStringList(_key, _items);
    notifyListeners();
  }

  Future<void> clear() async {
    _items.clear();
    await _prefs.setStringList(_key, _items);
    notifyListeners();
  }
}
