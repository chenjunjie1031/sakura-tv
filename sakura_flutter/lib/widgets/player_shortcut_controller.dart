import 'dart:async';

/// B 站 / YouTube 风格「短按快进 / 长按 2.0x 倍速」状态机（支持 D 键与右方向键 →）：
/// - 按下 D 或 → 时启动 holdThreshold（默认 260ms）计时器；
/// - 计时器到达前松开：判定为短按，触发 onShortForward() 单次快进；
/// - 计时器到达仍按住：进入 2.0x 倍速并触发 onEnterHold2x()，松开时触发 onExitHold2x() 恢复原速且不误触发快进；
/// - 自动吞掉操作系统自动连发的 KeyRepeat，绝不重复触发短按或重置计时器；
/// - 支持 cancel()（窗口失焦 / 页面销毁时安全退出 2.0x，绝不锁死倍速）。
class HoldForward2xController {
  final Duration holdThreshold;
  final void Function() onShortForward;
  final void Function() onEnterHold2x;
  final void Function() onExitHold2x;

  Object? _activeKey;
  Timer? _holdTimer;
  bool _inHold2x = false;

  HoldForward2xController({
    this.holdThreshold = const Duration(milliseconds: 260),
    required this.onShortForward,
    required this.onEnterHold2x,
    required this.onExitHold2x,
  });

  bool get isHolding2x => _inHold2x;
  bool get isKeyDown => _activeKey != null;

  void onKeyDown(Object key) {
    // 忽略重复按下（如 OS KeyRepeat 或同时按住 D 和 →）
    if (_activeKey != null) return;
    _activeKey = key;
    _holdTimer?.cancel();
    _holdTimer = Timer(holdThreshold, () {
      if (_activeKey != null && !_inHold2x) {
        _inHold2x = true;
        onEnterHold2x();
      }
    });
  }

  void onKeyUp(Object key) {
    if (_activeKey != key) return;
    _holdTimer?.cancel();
    _holdTimer = null;
    _activeKey = null;
    if (_inHold2x) {
      _inHold2x = false;
      onExitHold2x();
    } else {
      onShortForward();
    }
  }

  /// 窗口失焦或释放时安全还原，不触发快进
  void cancel() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _activeKey = null;
    if (_inHold2x) {
      _inHold2x = false;
      onExitHold2x();
    }
  }

  void dispose() => cancel();
}

/// B 站 / YouTube 风格静音与音量记忆辅助器
class VolumeMemoryState {
  double volume;
  double lastNonZeroVolume;

  VolumeMemoryState({double initialVolume = 100.0})
      : volume = initialVolume.clamp(0.0, 100.0),
        lastNonZeroVolume = initialVolume > 0 ? initialVolume.clamp(1.0, 100.0) : 50.0;

  bool get isMuted => volume <= 0.01;

  double setVolume(double v) {
    final clamped = v.clamp(0.0, 100.0);
    volume = clamped;
    if (clamped > 0.01) {
      lastNonZeroVolume = clamped;
    }
    return volume;
  }

  double stepBy(double delta) => setVolume(volume + delta);

  double toggleMute() {
    if (isMuted) {
      volume = lastNonZeroVolume > 0.01 ? lastNonZeroVolume : 50.0;
    } else {
      lastNonZeroVolume = volume;
      volume = 0.0;
    }
    return volume;
  }
}
