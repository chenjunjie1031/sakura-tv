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

/// 高倍速（>= 1.45x，含 1.5x / 2.0x 与长按 2.0x）判定：
/// 开启高倍速时帧率翻倍，CNN 着色器（Anime4K）与 60 帧插帧极易超出 GPU 帧预算导致严重卡顿，
/// 需临时卸载重负载着色器并切回常速时毫秒级热恢复。
bool shouldSuspendHeavyShadersForRate(double rate) => rate >= 1.45;

/// 计算 iOS / Windows 离屏纹理开启 Anime4K 时的超分输出尺寸：
/// Anime4K_Upscale_CNN_x2_*.glsl 要求 OUTPUT.w / MAIN.w > 1.200 才会真正执行 2x 超分网络；
/// 默认离屏纹理等于源分辨率导致比值为 1.0 被跳过，此处按平台安全上限放大至 >= 1.33x 并对齐偶数像素。
({int width, int height})? computeSuperResOutputSize(
  int srcWidth,
  int srcHeight, {
  required bool isMobile,
}) {
  if (srcWidth <= 0 || srcHeight <= 0) return null;
  final maxLongEdge = isMobile ? 2560 : 2560;
  final longEdge = srcWidth >= srcHeight ? srcWidth : srcHeight;
  if (longEdge >= maxLongEdge) return null;

  final desiredScale = longEdge <= 1280 ? 1.5 : (maxLongEdge / longEdge);
  final clampedScale = desiredScale.clamp(1.0, 2.0);
  // 必须超过 Anime4K //!WHEN 1.200 阈值，否则放大纹理只会多占显存而不触发超分
  if (clampedScale <= 1.22) return null;

  int alignEven(double v) => ((v / 2.0).round() * 2).clamp(2, maxLongEdge);
  final outW = alignEven(srcWidth * clampedScale);
  final outH = alignEven(srcHeight * clampedScale);
  if (outW / srcWidth <= 1.21 || outH / srcHeight <= 1.21) return null;
  return (width: outW, height: outH);
}

/// 跨端 Seek 回弹保护状态机：
/// 解决刚发起 seek() 后，libmpv 异步仍在吐出跳转前的旧帧时间戳，导致进度条和续播基准被拉回原位。
class SeekGuardState {
  Duration? _pendingTarget;
  int _guardUntilMs = 0;

  Duration? get pendingTarget => _pendingTarget;

  void markSeek(
    Duration target, {
    int? nowMs,
    int guardWindowMs = 1200,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _pendingTarget = target;
    _guardUntilMs = now + guardWindowMs;
  }

  /// 返回 true 表示该 stream 位置属于跳转前残留的旧时间戳，应丢弃不覆盖 UI；
  /// 若已落位至目标附近（<= 1.5s）或保护窗口已过期，自动解除保护并放行。
  bool shouldIgnoreStreamPosition(
    Duration streamPos, {
    int? nowMs,
    int arrivalToleranceMs = 1500,
  }) {
    final target = _pendingTarget;
    if (target == null) return false;
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    if (now >= _guardUntilMs) {
      _pendingTarget = null;
      return false;
    }
    if ((streamPos.inMilliseconds - target.inMilliseconds).abs() <= arrivalToleranceMs) {
      _pendingTarget = null;
      return false;
    }
    return true;
  }

  void clear() {
    _pendingTarget = null;
    _guardUntilMs = 0;
  }
}
