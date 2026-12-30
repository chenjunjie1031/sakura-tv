import 'dart:io';
import 'package:flutter/services.dart';

/// 移动端屏幕方向模式
enum MobileOrientationMode {
  portrait,
  landscape,
  auto,
}

/// Android / iOS 轻量原生设备能力桥接（零第三方插件冲突，桌面端自动无操作）：
/// - 播放态防息屏（Android FLAG_KEEP_SCREEN_ON / iOS isIdleTimerDisabled）
/// - 真实屏幕硬件亮度控制（退出播放页或切后台自动还原系统默认）
/// - 系统媒体音量读写（Android STREAM_MUSIC 静默调节，不弹遮挡画面大窗）
/// - 强制方向旋转（兼容 iOS 16+ UIWindowScene.requestGeometryUpdate 与 Android requestedOrientation）
class MobileDeviceBridge {
  MobileDeviceBridge._();
  static final MobileDeviceBridge instance = MobileDeviceBridge._();

  static const MethodChannel _channel = MethodChannel('com.sakuratv/mobile_device');

  bool get isSupported => Platform.isAndroid || Platform.isIOS;

  Future<void> setKeepScreenOn(bool enabled) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', {'enabled': enabled});
    } catch (_) {}
  }

  /// 读取当前窗口/屏幕亮度（0.0 ~ 1.0），失败时返回 0.5
  Future<double> getBrightness() async {
    if (!isSupported) return 0.5;
    try {
      final v = await _channel.invokeMethod<num>('getBrightness');
      if (v != null && v >= 0.0 && v <= 1.0) {
        return v.toDouble();
      }
    } catch (_) {}
    return 0.5;
  }

  /// 设置当前播放窗口亮度（0.01 ~ 1.0）
  Future<void> setBrightness(double value) async {
    if (!isSupported) return;
    final clamped = value.clamp(0.01, 1.0);
    try {
      await _channel.invokeMethod<void>('setBrightness', {'value': clamped});
    } catch (_) {}
  }

  /// 退出播放页或切后台时归还系统自动亮度
  Future<void> resetBrightness() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('resetBrightness');
    } catch (_) {}
  }

  /// 读取 Android 系统媒体音量（0.0 ~ 1.0）；非 Android 返回 null 表示使用播放器内部音量
  Future<double?> getSystemVolume() async {
    if (!Platform.isAndroid) return null;
    try {
      final v = await _channel.invokeMethod<num>('getSystemVolume');
      if (v != null) {
        return v.toDouble().clamp(0.0, 1.0);
      }
    } catch (_) {}
    return null;
  }

  /// 静默设置 Android 系统媒体音量（0.0 ~ 1.0），成功返回 true
  Future<bool> setSystemVolume(double value) async {
    if (!Platform.isAndroid) return false;
    final clamped = value.clamp(0.0, 1.0);
    try {
      final ok = await _channel.invokeMethod<bool>('setSystemVolume', {'value': clamped});
      return ok ?? true;
    } catch (_) {
      return false;
    }
  }

  /// 触发原生屏幕方向切换（同时调用 Flutter SystemChrome 与原生层，确保 iOS 16+ / Android 立即响应）
  Future<void> setOrientation(MobileOrientationMode mode) async {
    if (!isSupported) return;
    final orientations = switch (mode) {
      MobileOrientationMode.portrait => const [DeviceOrientation.portraitUp],
      MobileOrientationMode.landscape => const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      MobileOrientationMode.auto => const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
    };
    try {
      await SystemChrome.setPreferredOrientations(orientations);
    } catch (_) {}
    try {
      await _channel.invokeMethod<void>('setOrientation', {'mode': mode.name});
    } catch (_) {}
  }
}
