/// Inline player used by the redesigned detail page (reference recording:
/// player on top of the detail page, tabs below). Extracted from the old
/// PlayerPage and extended with: danmaku overlay (dandanplay), aspect-ratio
/// modes, sleep timer, background-play toggle, local-file playback for
/// downloads, and a 播放设置 sheet.
///
/// The widget owns the VideoPlayerController and all player state. The
/// detail page keeps it alive across the normal/fullscreen layout switch
/// with a GlobalKey, and drives episode changes through [PlayerViewState].
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api.dart';
import '../danmaku.dart';
import '../download.dart';
import '../player_settings.dart';
import '../store.dart';
import '../pages/parse_log_page.dart';

const _speedOptions = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

const _headers = <String, String>{
  'User-Agent':
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36',
};

/// Maps an aspect mode to the BoxFit used inside the player box.
BoxFit boxFitForAspect(PlayerAspect aspect) {
  switch (aspect) {
    case PlayerAspect.fit:
      return BoxFit.contain;
    case PlayerAspect.fitWidth:
      return BoxFit.fitWidth;
    case PlayerAspect.fitHeight:
      return BoxFit.fitHeight;
    case PlayerAspect.cover:
      return BoxFit.cover;
    case PlayerAspect.fill:
      return BoxFit.fill;
  }
}

class PlayerView extends StatefulWidget {
  const PlayerView({
    super.key,
    required this.video,
    required this.episodes,
    required this.initialIndex,
    required this.groupLabel,
    required this.favorites,
    required this.watch,
    required this.settings,
    required this.downloads,
    this.onEpisodeChanged,
    this.onFullscreenChanged,
    this.onVideoSizeChanged,
    this.onDanmakuAvailableChanged,
  });

  final VodItem video;
  final List<VodEpisode> episodes;
  final int initialIndex;
  final String groupLabel;
  final FavoritesStore favorites;
  final WatchStore watch;
  final PlayerSettings settings;
  final DownloadManager downloads;
  final ValueChanged<int>? onEpisodeChanged;
  final ValueChanged<bool>? onFullscreenChanged;
  final ValueChanged<Size>? onVideoSizeChanged;
  final ValueChanged<bool>? onDanmakuAvailableChanged;

  @override
  State<PlayerView> createState() => PlayerViewState();
}

class PlayerViewState extends State<PlayerView> with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  PlaybackProxy? _proxy;
  late List<VodEpisode> _episodes;
  late String _groupLabel;
  late int _index;
  String? _error;
  bool _isFullscreen = false;
  bool _controlsVisible = true;
  bool _locked = false;
  bool _wakelockHeld = false;
  int _lastSecond = -1;
  int _lastRecordedSecond = -1;

  double _speed = 1.0;
  bool _longPressBoost = false;
  double _volume = 1.0;
  double _brightness = 1.0;
  double? _initialBrightness;

  String? _seekFlash;
  bool _seekFlashRight = true;
  String? _swipeFlash;
  Timer? _flashTimer;
  Timer? _hideTimer;
  Timer? _sleepTimer;
  int _sleepMinutes = 0;
  double? _dragStartX;
  double _dragStartVolume = 1.0;
  double _dragStartBrightness = 1.0;

  final ValueNotifier<Duration> _positionNotifier =
      ValueNotifier(Duration.zero);
  List<DanmakuComment> _danmaku = [];
  bool _danmakuAvailable = false;

  VodEpisode get _episode => _episodes[_index];
  String get _episodeKey => '${widget.video.key}|${_episode.name}';
  int get currentIndex => _index;
  bool get isFullscreen => _isFullscreen;
  Size? get videoSize {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return null;
    return c.value.size;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.settings.addListener(_onSettingsChanged);
    _episodes = widget.episodes;
    _groupLabel = widget.groupLabel;
    _index = widget.initialIndex.clamp(0, widget.episodes.length - 1);
    _initBrightness();
    _initEpisode(resume: true);
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused &&
        !widget.settings.backgroundPlay) {
      _controller?.pause();
    }
  }

  Future<void> _initBrightness() async {
    try {
      _initialBrightness = await ScreenBrightness().application;
      if (mounted) setState(() => _brightness = _initialBrightness ?? 1.0);
    } catch (_) {
      // Brightness control unavailable: swipe still adjusts volume.
    }
  }

  /// Switch to a different episode list (source / group switch).
  Future<void> loadEpisodes(
    List<VodEpisode> episodes,
    String groupLabel, {
    int initialIndex = 0,
  }) async {
    if (episodes.isEmpty) return;
    setState(() {
      _episodes = episodes;
      _groupLabel = groupLabel;
      _index = initialIndex.clamp(0, episodes.length - 1);
      _lastSecond = -1;
      _lastRecordedSecond = -1;
    });
    await _initEpisode();
  }

  Future<void> playEpisode(int index) async {
    if (index < 0 || index >= _episodes.length || index == _index) return;
    _recordPosition(force: true);
    setState(() {
      _index = index;
      _lastSecond = -1;
      _lastRecordedSecond = -1;
    });
    widget.onEpisodeChanged?.call(_index);
    await _initEpisode();
  }

  /// 跳过片头：快进 85 秒（片源不提供片头时间点，固定偏移）。
  Future<void> skipIntro() async {
    await _seekBy(85);
    _showFlash('已跳过片头', right: true);
  }

  /// 异常简述（一行，截断），附在播放失败提示后面。
  String _shortReason(Object e) {
    final s = e.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return s.length > 60 ? '${s.substring(0, 60)}…' : s;
  }

  /// 停止当前播放代理（换集/切源/失败/dispose 时调用）。
  Future<void> _stopProxy() async {
    final proxy = _proxy;
    _proxy = null;
    await proxy?.stop();
  }

  /// 启动本地回环代理并返回喂给播放器的地址（播放流量走 Dart/DoH，
  /// 播放器不查系统 DNS）。
  Future<String> _startProxy(String upstreamUrl) async {
    await _stopProxy();
    final proxy = PlaybackProxy();
    _proxy = proxy;
    return proxy.start(upstreamUrl);
  }

  Future<void> _initEpisode({bool resume = false}) async {
    setState(() {
      _error = null;
      _danmaku = [];
      _danmakuAvailable = false;
    });
    VideoPlayerController? controller;
    try {
      final localPath =
          await widget.downloads.localPlaylistPath(_episodeKey);
      if (localPath != null) {
        await _stopProxy();
        controller = VideoPlayerController.file(File(localPath));
      } else {
        final url = await resolvePlayUrl(_episode.url);
        final localUrl = await _startProxy(url);
        controller = VideoPlayerController.networkUrl(
          Uri.parse(localUrl),
          httpHeaders: _headers,
        );
      }
      controller.addListener(_onTick);
      final previous = _controller;
      setState(() => _controller = controller);
      await controller.initialize().timeout(const Duration(seconds: 20));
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
      widget.onVideoSizeChanged?.call(controller.value.size);
      _resetHideTimer();
      _loadDanmaku();
    } catch (e) {
      if (controller != null) {
        controller.removeListener(_onTick);
        await controller.dispose();
      }
      await _stopProxy();
      // Local file failed: fall back to the network URL once.
      final wasFile = await widget.downloads.localPlaylistPath(_episodeKey) !=
          null;
      if (wasFile && mounted) {
        await _initEpisodeNetwork(resume: resume);
        return;
      }
      if (!mounted) return;
      ParseLog.add('播放 ${_episode.name}', '失败：$e');
      setState(() {
        // 失败的 controller 已 dispose，必须置空，否则 _buildVideoStack
        // 的报错分支（要求 controller == null）永远进不去，只剩转圈。
        if (identical(_controller, controller)) _controller = null;
        _error = '播放失败：地址打不开，试试换一集或换源（${_shortReason(e)}）';
      });
    }
  }

  Future<void> _initEpisodeNetwork({bool resume = false}) async {
    VideoPlayerController? controller;
    try {
      final url = await resolvePlayUrl(_episode.url);
      final localUrl = await _startProxy(url);
      controller = VideoPlayerController.networkUrl(
        Uri.parse(localUrl),
        httpHeaders: _headers,
      );
      controller.addListener(_onTick);
      final previous = _controller;
      setState(() => _controller = controller);
      await controller.initialize().timeout(const Duration(seconds: 20));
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
      widget.onVideoSizeChanged?.call(controller.value.size);
      setState(() {
        _error = null;
      });
      _resetHideTimer();
      _loadDanmaku();
    } catch (e) {
      if (controller != null) {
        controller.removeListener(_onTick);
        await controller.dispose();
      }
      await _stopProxy();
      if (!mounted) return;
      ParseLog.add('播放 ${_episode.name}', '失败：$e');
      setState(() {
        if (identical(_controller, controller)) _controller = null;
        _error = '播放失败：地址打不开，试试换一集或换源（${_shortReason(e)}）';
      });
    }
  }

  /// Open the episode list sheet (used by the detail page "共N集" link).
  Future<void> openEpisodeSheet() => _openEpisodeSheet();

  Future<void> _loadDanmaku() async {
    if (!widget.settings.danmakuEnabled) return;
    final comments = await DanmakuClient().fetchForTitle(
      widget.video.name,
      episodeIndex: _index,
      episodeName: _episode.name,
    );
    if (!mounted) return;
    setState(() {
      _danmaku = comments;
      _danmakuAvailable = comments.isNotEmpty;
    });
    widget.onDanmakuAvailableChanged?.call(_danmakuAvailable);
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
      _positionNotifier.value = controller.value.position;
      if (mounted) setState(() {});
      if (second % 10 == 0 && second != _lastRecordedSecond) {
        _recordPosition();
      }
    }
    // Auto-advance to the next episode when this one ends.
    if (controller.value.duration != Duration.zero &&
        controller.value.position >= controller.value.duration &&
        _index < _episodes.length - 1) {
      playEpisode(_index + 1);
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

  Future<void> _setSpeed(double speed) async {
    _speed = speed;
    await _controller?.setPlaybackSpeed(speed);
    if (mounted) setState(() {});
  }

  Future<void> enterFullscreen() async {
    if (_isFullscreen) return;
    await _toggleFullscreen();
  }

  Future<void> exitFullscreen() async {
    if (!_isFullscreen) return;
    await _toggleFullscreen();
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
    widget.onFullscreenChanged?.call(_isFullscreen);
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
    _positionNotifier.value = clamped;
  }

  void _setSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    _sleepMinutes = minutes;
    if (minutes > 0) {
      _sleepTimer = Timer(Duration(minutes: minutes), () {
        _controller?.pause();
        _sleepMinutes = 0;
        if (mounted) {
          setState(() {});
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('定时关闭时间到，已暂停')),
          );
        }
      });
    }
    if (mounted) setState(() {});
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
    _longPressBoost = true;
    await _controller?.setPlaybackSpeed(widget.settings.longPressSpeed);
    if (mounted) setState(() {});
  }

  void _onLongPressEnd(LongPressEndDetails _) async {
    if (!_longPressBoost) return;
    _longPressBoost = false;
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
    WidgetsBinding.instance.removeObserver(this);
    widget.settings.removeListener(_onSettingsChanged);
    _hideTimer?.cancel();
    _flashTimer?.cancel();
    _sleepTimer?.cancel();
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
    _positionNotifier.dispose();
    final controller = _controller;
    if (controller != null) {
      controller.removeListener(_onTick);
      controller.dispose();
    }
    unawaited(_stopProxy());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isFullscreen) {
      return Container(
        color: Colors.black,
        child: SafeArea(child: _buildVideoStack()),
      );
    }
    return Container(
      color: Colors.black,
      child: AspectRatio(aspectRatio: 16 / 9, child: _buildVideoStack()),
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
      final size = controller.value.size;
      child = Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: FittedBox(
              fit: boxFitForAspect(widget.settings.aspect),
              child: SizedBox(
                width: size.width > 0 ? size.width : 1280,
                height: size.height > 0 ? size.height : 720,
                child: VideoPlayer(controller),
              ),
            ),
          ),
          Positioned.fill(
            child: DanmakuOverlay(
              position: _positionNotifier,
              comments: _danmaku,
              enabled:
                  widget.settings.danmakuEnabled && _danmakuAvailable,
            ),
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
          if (_controlsVisible && !_locked) ...[
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: _TopBar(
                danmakuAvailable: _danmakuAvailable,
                danmakuOn: widget.settings.danmakuEnabled,
                onToggleDanmaku: () => widget.settings.setDanmakuEnabled(
                  !widget.settings.danmakuEnabled,
                ),
                onSettings: _openSettingsSheet,
                onBack: () {
                  if (_isFullscreen) {
                    _toggleFullscreen();
                  } else {
                    Navigator.of(context).maybePop();
                  }
                },
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _ControlsOverlay(
                controller: controller,
                speed: _longPressBoost
                    ? widget.settings.longPressSpeed
                    : _speed,
                onSpeedChanged: _setSpeed,
                onFullscreen: _toggleFullscreen,
                isFullscreen: _isFullscreen,
                onLock: _toggleLock,
              ),
            ),
          ],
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
      child: child,
    );
  }

  Future<void> _openSettingsSheet() async {
    final settings = widget.settings;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            void refresh() {
              setSheetState(() {});
              setState(() {});
            }

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          '播放设置',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Icon(Icons.volume_down, color: Colors.grey),
                        Expanded(
                          child: Slider(
                            value: _volume,
                            onChanged: (v) {
                              _volume = v;
                              _controller?.setVolume(v);
                              refresh();
                            },
                          ),
                        ),
                        const Icon(Icons.volume_up, color: Colors.grey),
                      ],
                    ),
                    Row(
                      children: [
                        const Icon(
                          Icons.brightness_low,
                          color: Colors.grey,
                        ),
                        Expanded(
                          child: Slider(
                            value: _brightness,
                            min: 0.1,
                            onChanged: (v) {
                              _brightness = v;
                              ScreenBrightness()
                                  .setApplicationScreenBrightness(v)
                                  .catchError((_) {});
                              refresh();
                            },
                          ),
                        ),
                        const Icon(
                          Icons.brightness_high,
                          color: Colors.grey,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      '画面比例',
                      style: TextStyle(color: Colors.grey, fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: PlayerAspect.values.map((a) {
                        return ChoiceChip(
                          label: Text(a.label),
                          selected: settings.aspect == a,
                          showCheckmark: false,
                          onSelected: (_) {
                            settings.setAspect(a);
                            refresh();
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    GridView.count(
                      shrinkWrap: true,
                      crossAxisCount: 3,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      childAspectRatio: 2.4,
                      physics: const NeverScrollableScrollPhysics(),
                      children: [
                        _SettingTile(
                          title: '定时关闭',
                          subtitle: _sleepMinutes == 0
                              ? '未开启'
                              : '$_sleepMinutes 分钟',
                          onTap: () {
                            const cycle = [0, 15, 30, 60, 90];
                            final next = cycle[(cycle.indexOf(_sleepMinutes) + 1) %
                                cycle.length];
                            _setSleepTimer(next);
                            refresh();
                          },
                        ),
                        _SettingTile(
                          title: '自动旋转',
                          subtitle: settings.autoRotate ? '已开启' : '未开启',
                          onTap: () {
                            settings.setAutoRotate(!settings.autoRotate);
                            refresh();
                          },
                        ),
                        _SettingTile(
                          title: '后台播放',
                          subtitle:
                              settings.backgroundPlay ? '已开启' : '未开启',
                          onTap: () {
                            settings.setBackgroundPlay(
                              !settings.backgroundPlay,
                            );
                            refresh();
                          },
                        ),
                        _SettingTile(
                          title: '长按倍速',
                          subtitle: '${settings.longPressSpeed}x',
                          onTap: () {
                            settings.setLongPressSpeed(
                              settings.longPressSpeed == 3.0 ? 2.0 : 3.0,
                            );
                            refresh();
                          },
                        ),
                        _SettingTile(
                          title: '更多设置',
                          subtitle: '播放设置',
                          onTap: () {
                            Navigator.of(context).pop();
                            _openMoreSettingsSheet();
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openMoreSettingsSheet() async {
    final settings = widget.settings;
    await showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        return SafeArea(
          child: StatefulBuilder(
            builder: (context, setSheetState) {
              return ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
                children: [
                  const ListTile(
                    title: Text(
                      '更多设置',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  ListTile(
                    title: const Text('播放速度'),
                    trailing: Text('${_speed}x'),
                    onTap: () async {
                      final picked = await showMenu<double>(
                        context: context,
                        position: const RelativeRect.fromLTRB(200, 200, 0, 0),
                        items: _speedOptions
                            .map(
                              (s) => PopupMenuItem(
                                value: s,
                                child: Text('${s}x'),
                              ),
                            )
                            .toList(),
                      );
                      if (picked != null) {
                        await _setSpeed(picked);
                        setSheetState(() {});
                      }
                    },
                  ),
                  SwitchListTile(
                    title: const Text('相关推荐'),
                    subtitle: const Text('详情页下方显示同类推荐'),
                    value: settings.showRelated,
                    onChanged: (v) {
                      settings.setShowRelated(v);
                      setSheetState(() {});
                    },
                  ),
                  SwitchListTile(
                    title: const Text('弹幕'),
                    subtitle: Text(
                      _danmakuAvailable
                          ? '弹弹 play 匹配的弹幕'
                          : '当前剧集无弹幕数据',
                    ),
                    value: settings.danmakuEnabled,
                    onChanged: _danmakuAvailable
                        ? (v) {
                            settings.setDanmakuEnabled(v);
                            setSheetState(() {});
                          }
                        : null,
                  ),
                  ListTile(
                    title: const Text('解析日志'),
                    subtitle: const Text('查看播放地址解析记录'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      Navigator.of(context).pop();
                      Navigator.of(this.context).push(
                        MaterialPageRoute(
                          builder: (_) => const ParseLogPage(),
                        ),
                      );
                    },
                  ),
                  ListTile(
                    title: const Text('播放列表'),
                    subtitle: Text('共 ${_episodes.length} 集'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      Navigator.of(context).pop();
                      _openEpisodeSheet();
                    },
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _openEpisodeSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '选集 · $_groupLabel · 共 ${_episodes.length} 集',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: GridView.builder(
                    shrinkWrap: true,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 5,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      childAspectRatio: 1.6,
                    ),
                    itemCount: _episodes.length,
                    itemBuilder: (context, i) {
                      final selected = i == _index;
                      return FilledButton.tonal(
                        onPressed: () {
                          Navigator.of(context).pop();
                          playEpisode(i);
                        },
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          backgroundColor:
                              selected ? Colors.redAccent : null,
                          foregroundColor: selected ? Colors.white : null,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child: Text(
                          _episodes[i].name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SettingTile extends StatelessWidget {
  const _SettingTile({
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.grey.shade100,
          borderRadius: BorderRadius.circular(8),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(title, style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.danmakuAvailable,
    required this.danmakuOn,
    required this.onToggleDanmaku,
    required this.onSettings,
    required this.onBack,
  });

  final bool danmakuAvailable;
  final bool danmakuOn;
  final VoidCallback onToggleDanmaku;
  final VoidCallback onSettings;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black54, Colors.transparent],
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        4,
        // 竖屏时播放器顶到屏幕顶边（详情页 SafeArea 只包了底部），
        // 顶部要手动避开状态栏；全屏时外层已有 SafeArea，取到的 top 为 0。
        8 + MediaQuery.paddingOf(context).top,
        4,
        20,
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white),
            onPressed: onBack,
          ),
          const Spacer(),
          if (danmakuAvailable)
            IconButton(
              icon: Icon(
                Icons.comment_outlined,
                color: danmakuOn ? Colors.white : Colors.white38,
              ),
              tooltip: danmakuOn ? '关闭弹幕' : '开启弹幕',
              onPressed: onToggleDanmaku,
            ),
          IconButton(
            icon: const Icon(Icons.settings_outlined, color: Colors.white),
            tooltip: '播放设置',
            onPressed: onSettings,
          ),
        ],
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
