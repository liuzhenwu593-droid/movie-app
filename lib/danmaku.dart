/// Danmaku (弹幕） via the public dandanplay API — the MacCMS sources carry
/// no danmaku of their own, so this is a separate lookup by title.
///
/// Endpoints (no key needed; the sandbox gets 403 from a datacenter IP,
/// a phone on a residential/mobile network normally gets through):
///   GET https://api.dandanplay.net/api/v2/search/episodes?anime={title}
///   GET https://api.dandanplay.net/api/v2/comment/{episodeId}?withRelated=true
/// Comment "p" field: "timeSeconds,mode,colorDecimal,uid" — mode 1 = scroll,
/// 4 = bottom, 5 = top. Everything fails soft: no data means no danmaku,
/// never a crash or a fake overlay.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

const _danmakuUa =
    'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

class DanmakuComment {
  const DanmakuComment({
    required this.timeMs,
    required this.text,
    required this.color,
    required this.mode,
  });

  /// Parse one dandanplay comment object. Returns null when unusable.
  static DanmakuComment? parse(Map<String, dynamic> json) {
    final m = (json['m'] as String?) ?? '';
    final p = (json['p'] as String?) ?? '';
    if (m.trim().isEmpty || p.isEmpty) return null;
    final parts = p.split(',');
    if (parts.length < 3) return null;
    final seconds = double.tryParse(parts[0]);
    final mode = int.tryParse(parts[1]);
    final color = int.tryParse(parts[2]);
    if (seconds == null || mode == null || color == null) return null;
    return DanmakuComment(
      timeMs: (seconds * 1000).round(),
      text: m,
      color: Color(0xFF000000 | (color & 0xFFFFFF)),
      mode: mode,
    );
  }

  final int timeMs;
  final String text;
  final Color color;

  /// 1 = scrolling, 4 = bottom, 5 = top.
  final int mode;
}

/// Parse the comment list out of a /comment/ response body.
List<DanmakuComment> parseDanmakuResponse(String body) {
  try {
    final data = jsonDecode(body);
    if (data is! Map<String, dynamic>) return const [];
    final raw = data['comments'];
    if (raw is! List) return const [];
    final out = <DanmakuComment>[];
    for (final c in raw) {
      if (c is Map<String, dynamic>) {
        final parsed = DanmakuComment.parse(c);
        if (parsed != null) out.add(parsed);
      }
    }
    out.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    return out.length > 800 ? out.sublist(0, 800) : out;
  } catch (_) {
    return const [];
  }
}

/// Pick the episode id for our episode out of a /search/episodes/ result:
/// prefer the episode whose title carries the same episode number,
/// else the episode at the same index, else the first one.
int? pickDanmakuEpisodeId(
  List<dynamic> episodes, {
  required int episodeIndex,
  required String episodeName,
}) {
  if (episodes.isEmpty) return null;
  int? idOf(dynamic e) {
    if (e is Map<String, dynamic>) {
      final id = e['episodeId'];
      if (id is num) return id.toInt();
    }
    return null;
  }

  final numMatch = RegExp(r'(\d+)').firstMatch(episodeName);
  if (numMatch != null) {
    final want = numMatch.group(1);
    for (final e in episodes) {
      if (e is Map<String, dynamic>) {
        final title = (e['episodeTitle'] as String?) ?? '';
        if (title.contains(want!)) {
          final id = idOf(e);
          if (id != null) return id;
        }
      }
    }
  }
  if (episodeIndex >= 0 && episodeIndex < episodes.length) {
    final id = idOf(episodes[episodeIndex]);
    if (id != null) return id;
  }
  return idOf(episodes.first);
}

class DanmakuClient {
  /// Returns the danmaku for one episode, or [] when the API is
  /// unreachable / has no match. Never throws.
  Future<List<DanmakuComment>> fetchForTitle(
    String title, {
    required int episodeIndex,
    required String episodeName,
  }) async {
    try {
      final searchBody = await _getText(
        'https://api.dandanplay.net/api/v2/search/episodes'
        '?anime=${Uri.encodeQueryComponent(title)}',
      );
      final data = jsonDecode(searchBody);
      if (data is! Map<String, dynamic>) return const [];
      final episodes = data['episodes'];
      if (episodes is! List || episodes.isEmpty) return const [];
      final episodeId = pickDanmakuEpisodeId(
        episodes,
        episodeIndex: episodeIndex,
        episodeName: episodeName,
      );
      if (episodeId == null) return const [];
      final commentBody = await _getText(
        'https://api.dandanplay.net/api/v2/comment/$episodeId'
        '?withRelated=true',
      );
      return parseDanmakuResponse(commentBody);
    } catch (_) {
      return const [];
    }
  }

  Future<String> _getText(String url) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', _danmakuUa);
      final resp = await req.close().timeout(const Duration(seconds: 10));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode != 200) {
        throw HttpException('HTTP ${resp.statusCode}');
      }
      return body;
    } finally {
      client.close();
    }
  }
}

class _FlyingItem {
  _FlyingItem({
    required this.comment,
    required this.lane,
    required this.controller,
    required this.width,
  });

  final DanmakuComment comment;
  final int lane;
  final AnimationController controller;
  final double width;
}

/// Scrolling danmaku overlay. Driven by the player's position notifier;
/// comments spawn when playback passes their timestamp. Seek clears the
/// in-flight items. When [enabled] is false or there are no comments,
/// renders nothing.
class DanmakuOverlay extends StatefulWidget {
  const DanmakuOverlay({
    super.key,
    required this.position,
    required this.comments,
    required this.enabled,
  });

  /// Player position, updated by the player as a ValueNotifier of Duration.
  final ValueNotifier<Duration> position;
  final List<DanmakuComment> comments;
  final bool enabled;

  @override
  State<DanmakuOverlay> createState() => _DanmakuOverlayState();
}

class _DanmakuOverlayState extends State<DanmakuOverlay>
    with TickerProviderStateMixin {
  static const _lanes = 6;
  static const _laneHeight = 26.0;

  final List<_FlyingItem> _flying = [];
  final List<_StaticItem> _static = [];
  final List<int> _laneLastSpawnMs = List.filled(_lanes, -100000);
  int _spawnedUpToMs = -1;
  int _lastPositionMs = 0;

  @override
  void initState() {
    super.initState();
    widget.position.addListener(_onPosition);
  }

  @override
  void didUpdateWidget(DanmakuOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.comments != widget.comments) {
      _clearAll();
      _spawnedUpToMs = -1;
    }
    if (oldWidget.enabled && !widget.enabled) _clearAll();
  }

  @override
  void dispose() {
    widget.position.removeListener(_onPosition);
    _clearAll();
    super.dispose();
  }

  void _clearAll() {
    for (final item in _flying) {
      item.controller.dispose();
    }
    _flying.clear();
    for (final item in _static) {
      item.timer?.cancel();
    }
    _static.clear();
  }

  void _onPosition() {
    if (!widget.enabled || widget.comments.isEmpty) return;
    final posMs = widget.position.value.inMilliseconds;
    // Seek (jump back or far forward): drop in-flight items, resync.
    if (posMs < _lastPositionMs - 1000 || posMs > _lastPositionMs + 3000) {
      _clearAll();
      _spawnedUpToMs = posMs;
      _lastPositionMs = posMs;
      return;
    }
    _lastPositionMs = posMs;
    final width = context.size?.width ?? 0;
    if (width <= 0) return;
    for (final c in widget.comments) {
      if (c.timeMs <= _spawnedUpToMs) continue;
      if (c.timeMs > posMs) break;
      _spawn(c, width);
    }
    _spawnedUpToMs = posMs;
  }

  void _spawn(DanmakuComment c, double width) {
    if (c.mode == 4 || c.mode == 5) {
      // Bottom / top fixed comment: show 4s, then fade out.
      final item = _StaticItem(comment: c);
      item.timer = Timer(const Duration(seconds: 4), () {
        if (mounted) {
          setState(() => _static.remove(item));
        }
      });
      setState(() => _static.add(item));
      return;
    }
    // Scrolling: pick the lane whose last spawn is oldest.
    var lane = 0;
    var oldest = _laneLastSpawnMs[0];
    for (var i = 1; i < _lanes; i++) {
      if (_laneLastSpawnMs[i] < oldest) {
        oldest = _laneLastSpawnMs[i];
        lane = i;
      }
    }
    if (c.timeMs - _laneLastSpawnMs[lane] < 1200) return; // lane busy: drop.
    _laneLastSpawnMs[lane] = c.timeMs;
    final textWidth = _measure(c.text);
    final distance = width + textWidth + 40;
    final duration = Duration(milliseconds: (distance / 110 * 1000).round());
    final controller = AnimationController(vsync: this, duration: duration);
    final item = _FlyingItem(
      comment: c,
      lane: lane,
      controller: controller,
      width: textWidth,
    );
    controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _flying.remove(item));
        controller.dispose();
      }
    });
    setState(() => _flying.add(item));
    controller.forward();
  }

  double _measure(String text) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    return painter.width;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return Stack(
          children: [
            for (final item in _flying)
              AnimatedBuilder(
                animation: item.controller,
                builder: (context, child) {
                  final x = width - item.controller.value * (width + item.width + 40);
                  return Positioned(
                    left: x,
                    top: 4 + item.lane * _laneHeight,
                    child: child!,
                  );
                },
                child: _DanmakuText(item.comment),
              ),
            for (final item in _static)
              Positioned(
                left: 0,
                right: 0,
                top: item.comment.mode == 5 ? 4 : null,
                bottom: item.comment.mode == 4 ? 8 : null,
                child: Center(child: _DanmakuText(item.comment)),
              ),
          ],
        );
      },
    );
  }
}

class _StaticItem {
  _StaticItem({required this.comment});
  final DanmakuComment comment;
  Timer? timer;
}

class _DanmakuText extends StatelessWidget {
  const _DanmakuText(this.comment);
  final DanmakuComment comment;

  @override
  Widget build(BuildContext context) {
    return Text(
      comment.text,
      maxLines: 1,
      overflow: TextOverflow.visible,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w500,
        color: comment.color,
        shadows: const [
          Shadow(color: Colors.black87, blurRadius: 2),
          Shadow(color: Colors.black54, blurRadius: 4),
        ],
      ),
    );
  }
}
