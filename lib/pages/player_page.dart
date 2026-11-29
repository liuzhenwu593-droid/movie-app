/// Player page. HLS (m3u8) is played by ExoPlayer under the hood.
/// share 中转页地址先经 [resolvePlayUrl] 抠真实 m3u8。
///
/// Gestures (on the video area):
/// - single tap: show/hide controls
/// - double-tap right half: forward 10s, left half: back 10s
/// - long-press: 2x speed while held
/// - vertical swipe right side: volume, left side: brightness
/// Lock button hides and disables all of the above.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api.dart';
import '../store.dart';

const _speedOptions = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

const _headers = <String, String>{
  'User-Agent':
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36',
};

class PlayerPage extends StatefulWidget {
  const PlayerPage({
    super.key,
    required this.video,
    required this.episodes,
    required this.initialIndex,
    required this.groupLabel,
    required this.favorites,
    required this.watch,
  });

  final VodItem video;
  final List<VodEpisode> episodes;
  final int initialIndex;
  final String groupLabel;
  final FavoritesStore favorites;
  final WatchStore watch;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  VideoPlayerController? _controller;
  late int _index;
  String? _error;
  bool _initializing = false;
  bool _isFullscreen = false;
  bool _controlsVisible = true;
  bool _locked = false;
  bool _wakelockHeld = false;
  int _lastSecond = -1;
  int _lastRecordedSecond = -1;

  double _speed = 1.0;
  bool _longPress2x = false;
  double _volume = 1.0;
  double _brightness = 1.0;
  double? _initialBrightness;

  String? _seekFlash;
  bool _seekFlashRight = true;
  String? _swipeFlash;
  Timer? _flashTimer;
  Timer? _hideTimer;
  double? _dragStartX;
  double _dragStartVolume = 1.0;
  double _dragStartBrightness = 1.0;

  VodEpisode get _episode => widget.episodes[_index];
  String get _episodeKey => '${widget.video.key}|${_episode.name}';

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.episodes.length - 1);
    _initBrightness();
    _initEpisode(resume: true);
  }

  Future<void> _initBrightness() async {
    try {
      _initialBrightness = await ScreenBrightness().application;
      if (mounted) setState(() => _brightness = _initialBrightness ?? 1.0);
    } catch (_) {
      // Brightness control unavailable: swipe still adjusts volume.
    }
  }

  Future<void> _initEpisode({bool resume = false}) async {
    setState(() {
      _initializing = true;
      _error = null;
    });
    final url = await resolvePlayUrl(_episode.url);
    if (!mounted) return;
    final controller = VideoPlayerController.networkUrl(
      Uri.parse(url),
      httpHeaders: _headers,
    );
    controller.addListener(_onTick);
    final previous = _controller;
    setState(() => _controller = controller);
    try {
      await controller.initialize();
      await controller.setVolume(_volume);
      await controller.setPlaybackSpeed(_speed);
      if (resume) {
        final saved = widget.watch.resumeForEpisode(_episodeKey);
        if (saved != null && saved.canResume) {
          await controller.seekTo(Duration(seconds: saved.positionSec));
        }
      }
      await controller.play();
      if (previous != null) {
        previous.removeListener(_onTick);
        await previous.dispose();
      }
      if (!mounted) return;
      setState(() => _initializing = false);
      _resetHideTimer();
    } catch (e) {
      controller.removeListener(_onTick);
      await controller.dispose();
      if (!mounted) return;
      setState(() {
        _controller = previous;
        _initializing = false;
        _error = '播放失败：地址打不开，试试换一集或换源';
      });
    }
  }

  void _syncWakelock(bool playing) {
    if (playing == _wakelockHeld) return;
    _wakelockHeld = playing;
    if (playing) {
      unawaited(WakelockPlus.enable());
    } else {
      unawaited(WakelockPlus.disable());
    }
  }

  void _onTick() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    _syncWakelock(controller.value.isPlaying);
    final second = controller.value.position.inSeconds;
    if (second != _lastSecond) {
      _lastSecond = second;
      if (mounted) setState(() {});
      if (second % 10 == 0 && second != _lastRecordedSecond) {
        _recordPosition();
      }
    }
    // Auto-advance to the next episode when this one ends.
    if (controller.value.duration != Duration.zero &&
        controller.value.position >= controller.value.duration &&
        _index < widget.episodes.length - 1) {
      _playEpisode(_index + 1);
    }
  }

  void _recordPosition({bool force = false}) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final position = controller.value.position.inSeconds;
    if (!force && position == _lastRecordedSecond) return;
    _lastRecordedSecond = position;
    final duration = controller.value.duration.inSeconds;
    widget.watch.record(
      widget.video,
      _episode.name,
      _episode.url,
      position,
      duration,
    );
  }

  Future<void> _playEpisode(int index) async {
    if (index < 0 || index >= widget.episodes.length) return;
    _recordPosition(force: true);
    setState(() {
      _index = index;
      _lastSecond = -1;
      _lastRecordedSecond = -1;
    });
    await _initEpisode();
  }

  Future<void> _setSpeed(double speed) async {
    _speed = speed;
    await _controller?.setPlaybackSpeed(speed);
    if (mounted) setState(() {});
  }

  Future<void> _toggleFullscreen() async {
    if (_isFullscreen) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } else {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
    setState(() => _isFullscreen = !_isFullscreen);
  }

  void _resetHideTimer() {
    _hideTimer?.cancel();
    final controller = _controller;
    if (controller != null && controller.value.isPlaying && _controlsVisible) {
      _hideTimer = Timer(const Duration(seconds: 3), () {
        if (mounted && !_locked) setState(() => _controlsVisible = false);
      });
    }
  }

  void _showFlash(String text, {bool right = true}) {
    _flashTimer?.cancel();
    setState(() {
      _seekFlash = text;
      _seekFlashRight = right;
      _swipeFlash = null;
    });
    _flashTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _seekFlash = null);
    });
  }

  void _showSwipeFlash(String text) {
    _flashTimer?.cancel();
    setState(() {
      _swipeFlash = text;
      _seekFlash = null;
    });
    _flashTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _swipeFlash = null);
    });
  }

  Future<void> _seekBy(int seconds) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final target = controller.value.position + Duration(seconds: seconds);
    final duration = controller.value.duration;
    final clamped = target < Duration.zero
        ? Duration.zero
        : (duration != Duration.zero && target > duration ? duration : target);
    await controller.seekTo(clamped);
  }

  void _onDoubleTapDown(TapDownDetails details) {
    if (_locked) return;
    final width = context.size?.width ?? 0;
    if (details.localPosition.dx > width / 2) {
      _seekBy(10);
      _showFlash('+10 秒', right: true);
    } else {
      _seekBy(-10);
      _showFlash('-10 秒', right: false);
    }
  }

  void _onLongPressStart(LongPressStartDetails _) async {
    if (_locked) return;
    _longPress2x = true;
    await _controller?.setPlaybackSpeed(2.0);
    if (mounted) setState(() {});
  }

  void _onLongPressEnd(LongPressEndDetails _) async {
    if (!_longPress2x) return;
    _longPress2x = false;
    await _controller?.setPlaybackSpeed(_speed);
    if (mounted) setState(() {});
  }

  void _onVerticalDragStart(DragStartDetails details) {
    if (_locked) return;
    _dragStartX = details.localPosition.dx;
    _dragStartVolume = _volume;
    _dragStartBrightness = _brightness;
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (_locked || _dragStartX == null) return;
    final width = context.size?.width ?? 1;
    final delta = -details.delta.dy * 0.005;
    if (_dragStartX! > width / 2) {
      _volume = (_dragStartVolume + delta).clamp(0.0, 1.0);
      _controller?.setVolume(_volume);
      _showSwipeFlash('音量 ${(_volume * 100).round()}%');
    } else {
      _brightness = (_dragStartBrightness + delta).clamp(0.1, 1.0);
      ScreenBrightness()
          .setApplicationScreenBrightness(_brightness)
          .catchError((_) {});
      _showSwipeFlash('亮度 ${(_brightness * 100).round()}%');
    }
    if (mounted) setState(() {});
  }

  Future<void> _toggleLock() async {
    setState(() {
      _locked = !_locked;
      if (_locked) _controlsVisible = false;
    });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _flashTimer?.cancel();
    _recordPosition(force: true);
    if (_wakelockHeld) {
      _wakelockHeld = false;
      unawaited(WakelockPlus.disable());
    }
    if (_initialBrightness != null) {
      ScreenBrightness()
          .setApplicationScreenBrightness(_initialBrightness!)
          .catchError((_) {});
    }
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    final controller = _controller;
    if (controller != null) {
      controller.removeListener(_onTick);
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final body = ListView(
      children: [
        _buildVideoStack(),
        if (_initializing) const LinearProgressIndicator(minHeight: 2),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.video.name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      widget.favorites.isFavorite(widget.video.key)
                          ? Icons.star
                          : Icons.star_border,
                      color: widget.favorites.isFavorite(widget.video.key)
                          ? Colors.amber
                          : null,
                    ),
                    onPressed: () async {
                      await widget.favorites.toggle(widget.video);
                      if (mounted) setState(() {});
                    },
                  ),
                ],
              ),
              Text(
                '${_episode.name} · ${widget.groupLabel} · ${widget.video.sourceName}',
                style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: () => _initEpisode(),
                  child: const Text('重试'),
                ),
              ],
              if (widget.episodes.length > 1) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Text(
                      '选集',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    if (_index > 0)
                      TextButton(
                        onPressed: () => _playEpisode(_index - 1),
                        child: const Text('上一集'),
                      ),
                    if (_index < widget.episodes.length - 1)
                      TextButton(
                        onPressed: () => _playEpisode(_index + 1),
                        child: const Text('下一集'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 2.2,
                  ),
                  itemCount: widget.episodes.length,
                  itemBuilder: (context, i) {
                    final ep = widget.episodes[i];
                    final selected = i == _index;
                    return FilledButton.tonal(
                      onPressed: () => _playEpisode(i),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        backgroundColor: selected ? Colors.redAccent : null,
                        foregroundColor: selected ? Colors.white : null,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: Text(
                        ep.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ],
    );

    if (_isFullscreen) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(child: Center(child: _buildVideoStack())),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('播放')),
      body: body,
    );
  }

  Widget _buildVideoStack() {
    final controller = _controller;
    final Widget child;
    if (_error != null && controller == null) {
      child = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 40, color: Colors.white70),
              const SizedBox(height: 8),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => _initEpisode(),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    } else if (controller != null && controller.value.isInitialized) {
      child = Stack(
        alignment: Alignment.center,
        children: [
          AspectRatio(
            aspectRatio: controller.value.aspectRatio,
            child: VideoPlayer(controller),
          ),
          if (_seekFlash != null)
            Positioned(
              left: _seekFlashRight ? null : 48,
              right: _seekFlashRight ? 48 : null,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Text(
                  _seekFlash!,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
              ),
            ),
          if (_swipeFlash != null)
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Text(
                  _swipeFlash!,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
              ),
            ),
          if (_controlsVisible && !_locked)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _ControlsOverlay(
                controller: controller,
                speed: _longPress2x ? 2.0 : _speed,
                onSpeedChanged: _setSpeed,
                onFullscreen: _toggleFullscreen,
                isFullscreen: _isFullscreen,
                onLock: _toggleLock,
              ),
            ),
          if (_locked)
            Positioned(
              top: 8,
              right: 8,
              child: IconButton(
                icon: const Icon(Icons.lock, color: Colors.white),
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                onPressed: _toggleLock,
                tooltip: '解锁',
              ),
            ),
        ],
      );
    } else {
      child = const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('正在获取播放地址…', style: TextStyle(color: Colors.white70)),
          ],
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_locked) return;
        setState(() => _controlsVisible = !_controlsVisible);
        _resetHideTimer();
      },
      onDoubleTapDown: _onDoubleTapDown,
      onLongPressStart: _onLongPressStart,
      onLongPressEnd: _onLongPressEnd,
      onVerticalDragStart: _onVerticalDragStart,
      onVerticalDragUpdate: _onVerticalDragUpdate,
      child: Container(
        color: Colors.black,
        child: AspectRatio(aspectRatio: 16 / 9, child: child),
      ),
    );
  }
}

class _ControlsOverlay extends StatelessWidget {
  const _ControlsOverlay({
    required this.controller,
    required this.speed,
    required this.onSpeedChanged,
    required this.onFullscreen,
    required this.isFullscreen,
    required this.onLock,
  });

  final VideoPlayerController controller;
  final double speed;
  final ValueChanged<double> onSpeedChanged;
  final VoidCallback onFullscreen;
  final bool isFullscreen;
  final VoidCallback onLock;

  String _format(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final position = controller.value.position;
    final duration = controller.value.duration;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black87],
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                _format(position),
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: VideoProgressIndicator(
                  controller,
                  allowScrubbing: true,
                  colors: const VideoProgressColors(
                    playedColor: Colors.redAccent,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                _format(duration),
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ],
          ),
          Row(
            children: [
              IconButton(
                icon: Icon(
                  controller.value.isPlaying ? Icons.pause : Icons.play_arrow,
                  color: Colors.white,
                ),
                onPressed: () {
                  if (controller.value.isPlaying) {
                    controller.pause();
                  } else {
                    controller.play();
                  }
                },
              ),
              PopupMenuButton<double>(
                initialValue: speed,
                onSelected: onSpeedChanged,
                itemBuilder: (context) => _speedOptions
                    .map((s) => PopupMenuItem(value: s, child: Text('${s}x')))
                    .toList(),
                child: Chip(
                  label: Text('${speed}x'),
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.lock_outline, color: Colors.white),
                tooltip: '锁屏防误触',
                onPressed: onLock,
              ),
              IconButton(
                icon: Icon(
                  isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                  color: Colors.white,
                ),
                onPressed: onFullscreen,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
