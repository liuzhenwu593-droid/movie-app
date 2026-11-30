/// Player settings, persisted locally. Every toggle here does something
/// real — no decorative switches (see the 2026-11-28 "no-effect" audit
/// lesson from the Flutter VPN app).
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 画面比例：对应 video_player 外层的 BoxFit。
enum PlayerAspect { fit, fitWidth, fitHeight, cover, fill }

extension PlayerAspectLabel on PlayerAspect {
  String get label {
    switch (this) {
      case PlayerAspect.fit:
        return '适应';
      case PlayerAspect.fitWidth:
        return '固宽';
      case PlayerAspect.fitHeight:
        return '固高';
      case PlayerAspect.cover:
        return '填充';
      case PlayerAspect.fill:
        return '缩放';
    }
  }
}

class PlayerSettings extends ChangeNotifier {
  PlayerSettings._(this._prefs) {
    _aspect = PlayerAspect.values[(_prefs.getInt(_kAspect) ?? 0).clamp(
      0,
      PlayerAspect.values.length - 1,
    )];
    _longPressSpeed = _prefs.getDouble(_kLongPressSpeed) ?? 3.0;
    if (_longPressSpeed != 2.0 && _longPressSpeed != 3.0) {
      _longPressSpeed = 3.0;
    }
    _autoRotate = _prefs.getBool(_kAutoRotate) ?? false;
    _backgroundPlay = _prefs.getBool(_kBackgroundPlay) ?? false;
    _showRelated = _prefs.getBool(_kShowRelated) ?? true;
    _danmakuEnabled = _prefs.getBool(_kDanmaku) ?? true;
  }

  static const _kAspect = 'player_aspect_v1';
  static const _kLongPressSpeed = 'player_long_press_speed_v1';
  static const _kAutoRotate = 'player_auto_rotate_v1';
  static const _kBackgroundPlay = 'player_background_play_v1';
  static const _kShowRelated = 'player_show_related_v1';
  static const _kDanmaku = 'player_danmaku_v1';

  final SharedPreferences _prefs;

  late PlayerAspect _aspect;
  late double _longPressSpeed;
  late bool _autoRotate;
  late bool _backgroundPlay;
  late bool _showRelated;
  late bool _danmakuEnabled;

  static Future<PlayerSettings> load() async {
    return PlayerSettings._(await SharedPreferences.getInstance());
  }

  /// Empty in-memory instance, used only when the platform prefs store
  /// is unavailable so startup can still proceed with defaults.
  static Future<PlayerSettings> empty() async {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues(<String, Object>{});
    return PlayerSettings._(await SharedPreferences.getInstance());
  }

  PlayerAspect get aspect => _aspect;
  double get longPressSpeed => _longPressSpeed;
  bool get autoRotate => _autoRotate;
  bool get backgroundPlay => _backgroundPlay;
  bool get showRelated => _showRelated;
  bool get danmakuEnabled => _danmakuEnabled;

  Future<void> setAspect(PlayerAspect v) async {
    _aspect = v;
    await _prefs.setInt(_kAspect, v.index);
    notifyListeners();
  }

  Future<void> setLongPressSpeed(double v) async {
    _longPressSpeed = v;
    await _prefs.setDouble(_kLongPressSpeed, v);
    notifyListeners();
  }

  Future<void> setAutoRotate(bool v) async {
    _autoRotate = v;
    await _prefs.setBool(_kAutoRotate, v);
    notifyListeners();
  }

  Future<void> setBackgroundPlay(bool v) async {
    _backgroundPlay = v;
    await _prefs.setBool(_kBackgroundPlay, v);
    notifyListeners();
  }

  Future<void> setShowRelated(bool v) async {
    _showRelated = v;
    await _prefs.setBool(_kShowRelated, v);
    notifyListeners();
  }

  Future<void> setDanmakuEnabled(bool v) async {
    _danmakuEnabled = v;
    await _prefs.setBool(_kDanmaku, v);
    notifyListeners();
  }
}
