/// Offline downloads: HLS (m3u8 + segments) saved to the app's own
/// directory and played back locally with ExoPlayer. No ffmpeg, no merging.
/// Ported from the proven PH Player implementation (2026-11-22) and adapted
/// to MacCMS play URLs:
/// - resolve the play URL first (share pages -> real m3u8), then fetch the
///   playlist; if it is a master playlist, pick the highest-bandwidth
///   variant; download every segment; write a local playlist.m3u8 that
///   references the local segment files by name.
/// - #EXT-X-KEY (AES-128) is handled: the key file is downloaded and the
///   URI rewritten to the local copy.
/// - One download runs at a time; a killed download is marked failed and
///   can be retried (re-downloads from scratch).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

const _browserUa =
    'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

enum DownloadStatus { downloading, done, failed }

class DownloadItem {
  const DownloadItem({
    required this.id,
    required this.title,
    required this.episodeName,
    required this.sourceName,
    required this.qualityLabel,
    required this.videoJson,
    required this.episodeUrl,
    required this.dirName,
    required this.totalSegments,
    required this.downloadedSegments,
    required this.sizeBytes,
    required this.downloadedAtMs,
    required this.status,
    this.error = '',
  });

  factory DownloadItem.fromJson(Map<String, dynamic> json) {
    return DownloadItem(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      episodeName: (json['episodeName'] ?? '').toString(),
      sourceName: (json['sourceName'] ?? '').toString(),
      qualityLabel: (json['qualityLabel'] ?? '').toString(),
      videoJson: (json['videoJson'] as Map<String, dynamic>?) ?? const {},
      episodeUrl: (json['episodeUrl'] ?? '').toString(),
      dirName: (json['dirName'] ?? '').toString(),
      totalSegments: json['totalSegments'] is num
          ? (json['totalSegments'] as num).toInt()
          : 0,
      downloadedSegments: json['downloadedSegments'] is num
          ? (json['downloadedSegments'] as num).toInt()
          : 0,
      sizeBytes: json['sizeBytes'] is num ? (json['sizeBytes'] as num).toInt() : 0,
      downloadedAtMs: json['downloadedAtMs'] is num
          ? (json['downloadedAtMs'] as num).toInt()
          : 0,
      status: DownloadStatus.values.firstWhere(
        (s) => s.name == json['status'],
        orElse: () => DownloadStatus.failed,
      ),
      error: (json['error'] ?? '').toString(),
    );
  }

  final String id;
  final String title;
  final String episodeName;
  final String sourceName;
  final String qualityLabel;
  final Map<String, dynamic> videoJson;
  final String episodeUrl;
  final String dirName;
  final int totalSegments;
  final int downloadedSegments;
  final int sizeBytes;
  final int downloadedAtMs;
  final DownloadStatus status;
  final String error;

  double get progress =>
      totalSegments > 0 ? downloadedSegments / totalSegments : 0;

  String get sizeLabel {
    if (sizeBytes >= 1024 * 1024) {
      return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (sizeBytes >= 1024) return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
    return '$sizeBytes B';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'episodeName': episodeName,
    'sourceName': sourceName,
    'qualityLabel': qualityLabel,
    'videoJson': videoJson,
    'episodeUrl': episodeUrl,
    'dirName': dirName,
    'totalSegments': totalSegments,
    'downloadedSegments': downloadedSegments,
    'sizeBytes': sizeBytes,
    'downloadedAtMs': downloadedAtMs,
    'status': status.name,
    'error': error,
  };

  DownloadItem copyWith({
    int? downloadedSegments,
    int? totalSegments,
    int? sizeBytes,
    DownloadStatus? status,
    String? error,
  }) {
    return DownloadItem(
      id: id,
      title: title,
      episodeName: episodeName,
      sourceName: sourceName,
      qualityLabel: qualityLabel,
      videoJson: videoJson,
      episodeUrl: episodeUrl,
      dirName: dirName,
      totalSegments: totalSegments ?? this.totalSegments,
      downloadedSegments: downloadedSegments ?? this.downloadedSegments,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      downloadedAtMs: downloadedAtMs,
      status: status ?? this.status,
      error: error ?? this.error,
    );
  }
}

/// Pure playlist helpers (unit-tested, no I/O).

/// Segment / init URIs in a media playlist, in order (lines that are not
/// tags and not empty). #EXT-X-MAP URIs are included first when present.
List<String> parseMediaUris(String playlist) {
  final uris = <String>[];
  for (final line in playlist.split('\n')) {
    final l = line.trim();
    if (l.isEmpty || l.startsWith('#')) continue;
    uris.add(l);
  }
  return uris;
}

/// From a master playlist, pick the highest-BANDWIDTH variant URI.
/// Returns null when the playlist is not a master playlist.
String? pickVariantUri(String playlist) {
  String? bestUri;
  var bestBw = -1;
  final lines = playlist.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i].trim();
    if (!l.startsWith('#EXT-X-STREAM-INF')) continue;
    final bw = int.tryParse(
      RegExp(r'BANDWIDTH=(\d+)').firstMatch(l)?.group(1) ?? '',
    );
    if (bw == null) continue;
    var j = i + 1;
    while (j < lines.length && lines[j].trim().isEmpty) {
      j++;
    }
    if (j >= lines.length) continue;
    final uri = lines[j].trim();
    if (uri.startsWith('#')) continue;
    if (bw > bestBw) {
      bestBw = bw;
      bestUri = uri;
    }
  }
  return bestUri;
}

/// The #EXT-X-KEY URI of a media playlist, if it uses AES-128.
String? parseKeyUri(String playlist) {
  for (final line in playlist.split('\n')) {
    final l = line.trim();
    if (!l.startsWith('#EXT-X-KEY')) continue;
    final m = RegExp(r'URI="([^"]+)"').firstMatch(l);
    if (m != null) return m.group(1);
  }
  return null;
}

/// Rewrite segment / key / map URIs in a playlist to local file names.
String rewritePlaylistLocal(
  String playlist,
  Map<String, String> uriToLocal,
) {
  final out = StringBuffer();
  for (final line in playlist.split('\n')) {
    final l = line.trimRight();
    if (l.startsWith('#EXT-X-KEY')) {
      final m = RegExp(r'URI="([^"]+)"').firstMatch(l);
      if (m != null && uriToLocal.containsKey(m.group(1))) {
        out.writeln(
          l.replaceFirst('URI="${m.group(1)}"', 'URI="${uriToLocal[m.group(1)]}"'),
        );
        continue;
      }
      out.writeln(l);
      continue;
    }
    if (l.startsWith('#EXT-X-MAP')) {
      final m = RegExp(r'URI="([^"]+)"').firstMatch(l);
      if (m != null && uriToLocal.containsKey(m.group(1))) {
        out.writeln(
          l.replaceFirst('URI="${m.group(1)}"', 'URI="${uriToLocal[m.group(1)]}"'),
        );
        continue;
      }
      out.writeln(l);
      continue;
    }
    if (l.isNotEmpty && !l.startsWith('#') && uriToLocal.containsKey(l)) {
      out.writeln(uriToLocal[l]);
      continue;
    }
    out.writeln(l);
  }
  return out.toString();
}

String resolveUrl(String base, String ref) {
  try {
    return Uri.parse(base).resolve(ref).toString();
  } catch (_) {
    return ref;
  }
}

String sanitizeDirName(String raw) {
  final cleaned = raw.replaceAll(RegExp(r'[^\w\-\u4e00-\u9fa5]+'), '_');
  return cleaned.length > 60 ? cleaned.substring(0, 60) : cleaned;
}

class DownloadManager extends ChangeNotifier {
  DownloadManager._(this._prefs) {
    final raw = _prefs.getStringList(_key) ?? const [];
    for (final item in raw) {
      try {
        final data = jsonDecode(item);
        if (data is Map<String, dynamic>) _items.add(DownloadItem.fromJson(data));
      } catch (_) {
        // Skip one corrupt entry.
      }
    }
    // A previous run killed mid-download leaves a stale "downloading"
    // entry: mark it failed so it can be retried.
    var changed = false;
    for (var i = 0; i < _items.length; i++) {
      if (_items[i].status == DownloadStatus.downloading) {
        _items[i] = _items[i].copyWith(
          status: DownloadStatus.failed,
          error: '上次下载被中断，可重试',
        );
        changed = true;
      }
    }
    if (changed) unawaited(_persist());
  }

  static const _key = 'movie_downloads_v1';

  final SharedPreferences _prefs;
  final List<DownloadItem> _items = [];
  bool _active = false;

  static Future<DownloadManager> load() async {
    return DownloadManager._(await SharedPreferences.getInstance());
  }

  /// Empty in-memory instance, used only when the platform prefs store
  /// is unavailable so startup can still proceed with defaults.
  static Future<DownloadManager> empty() async {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues(<String, Object>{});
    return DownloadManager._(await SharedPreferences.getInstance());
  }

  List<DownloadItem> get items => List.unmodifiable(_items);

  bool get isBusy => _active;

  DownloadItem? downloadFor(String id) {
    for (final item in _items) {
      if (item.id == id) return item;
    }
    return null;
  }

  bool isDownloaded(String id) =>
      downloadFor(id)?.status == DownloadStatus.done;

  Future<Directory> _downloadsDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/downloads');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Local playlist path for a finished download, or null.
  Future<String?> localPlaylistPath(String id) async {
    final item = downloadFor(id);
    if (item == null || item.status != DownloadStatus.done) return null;
    final dir = await _downloadsDir();
    final file = File('${dir.path}/${item.dirName}/playlist.m3u8');
    return await file.exists() ? file.path : null;
  }

  Future<void> _persist() async {
    await _prefs.setStringList(
      _key,
      _items.map((i) => jsonEncode(i.toJson())).toList(),
    );
  }

  void _updateItem(DownloadItem updated) {
    final i = _items.indexWhere((e) => e.id == updated.id);
    if (i >= 0) {
      _items[i] = updated;
    } else {
      _items.insert(0, updated);
    }
    unawaited(_persist());
    notifyListeners();
  }

  /// Start downloading one episode. Returns false when another download
  /// is already running or this episode is already downloaded.
  Future<bool> start(
    VodItem video,
    VodEpisode episode,
    String groupLabel,
  ) async {
    final id = '${video.key}|${episode.name}';
    if (_active) return false;
    if (isDownloaded(id)) return false;
    _active = true;
    final dirName = sanitizeDirName(
      '${video.sourceId}_${video.vodId}_${episode.name}',
    );
    var item = DownloadItem(
      id: id,
      title: video.name,
      episodeName: episode.name,
      sourceName: video.sourceName,
      qualityLabel: groupLabel,
      videoJson: video.toJson(),
      episodeUrl: episode.url,
      dirName: dirName,
      totalSegments: 0,
      downloadedSegments: 0,
      sizeBytes: 0,
      downloadedAtMs: DateTime.now().millisecondsSinceEpoch,
      status: DownloadStatus.downloading,
    );
    _updateItem(item);
    try {
      await _run(item);
      return true;
    } finally {
      _active = false;
    }
  }

  Future<void> retry(DownloadItem item) async {
    if (_active) return;
    final video = VodItem.fromJson(item.videoJson);
    await start(video, VodEpisode(name: item.episodeName, url: item.episodeUrl),
        item.qualityLabel);
  }

  Future<void> remove(DownloadItem item) async {
    _items.removeWhere((e) => e.id == item.id);
    await _persist();
    notifyListeners();
    try {
      final dir = await _downloadsDir();
      final sub = Directory('${dir.path}/${item.dirName}');
      if (await sub.exists()) await sub.delete(recursive: true);
    } catch (_) {
      // Best effort: the entry is already gone from the list.
    }
  }

  Future<void> _run(DownloadItem item) async {
    final dir = await _downloadsDir();
    final sub = Directory('${dir.path}/${item.dirName}');
    if (await sub.exists()) await sub.delete(recursive: true);
    await sub.create(recursive: true);
    try {
      final playUrl = await resolvePlayUrl(item.episodeUrl);
      ParseLog.add('下载解析 ${item.title} ${item.episodeName}', playUrl);
      var playlist = await _getText(playUrl);
      // Master playlist: follow the highest-bandwidth variant.
      final variant = pickVariantUri(playlist);
      if (variant != null) {
        playlist = await _getText(resolveUrl(playUrl, variant));
      }
      final segments = parseMediaUris(playlist);
      if (segments.isEmpty) {
        throw const FormatException('播放列表里没有分片');
      }
      final uriToLocal = <String, String>{};
      var downloadedBytes = 0;

      // AES-128 key, when present.
      final keyUri = parseKeyUri(playlist);
      if (keyUri != null) {
        final keyBytes = await _getBytes(resolveUrl(playUrl, keyUri));
        await File('${sub.path}/key.bin').writeAsBytes(keyBytes);
        uriToLocal[keyUri] = 'key.bin';
        downloadedBytes += keyBytes.length;
      }

      var done = 0;
      for (var i = 0; i < segments.length; i++) {
        final uri = segments[i];
        final ext = uri.contains('.m4s') ? '.m4s' : '.ts';
        final localName = 'seg${i.toString().padLeft(5, '0')}$ext';
        final bytes = await _getBytes(resolveUrl(playUrl, uri));
        await File('${sub.path}/$localName').writeAsBytes(bytes);
        uriToLocal[uri] = localName;
        downloadedBytes += bytes.length;
        done = i + 1;
        _updateItem(
          item.copyWith(
            totalSegments: segments.length,
            downloadedSegments: done,
            sizeBytes: downloadedBytes,
          ),
        );
      }
      final local = rewritePlaylistLocal(playlist, uriToLocal);
      await File('${sub.path}/playlist.m3u8').writeAsString(local);
      _updateItem(
        item.copyWith(
          totalSegments: segments.length,
          downloadedSegments: segments.length,
          sizeBytes: downloadedBytes,
          status: DownloadStatus.done,
        ),
      );
    } catch (e) {
      _updateItem(
        item.copyWith(status: DownloadStatus.failed, error: '$e'),
      );
    }
  }

  Future<String> _getText(String url) async {
    final bytes = await _getBytes(url);
    return utf8.decode(bytes);
  }

  Future<List<int>> _getBytes(String url) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', _browserUa);
      final resp = await req.close().timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        throw HttpException('HTTP ${resp.statusCode}');
      }
      final chunks = <List<int>>[];
      await for (final chunk in resp) {
        chunks.add(chunk);
      }
      return chunks.expand((c) => c).toList();
    } finally {
      client.close();
    }
  }
}
