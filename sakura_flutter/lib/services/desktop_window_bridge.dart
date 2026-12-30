import 'dart:io';
import 'package:flutter/services.dart';

/// Windows 原生窗口与系统托盘常驻桥接（通过 Runner 内置 MethodChannel "sakura_tv/window"）：
/// - 真正的物理监视器全屏（覆盖标题栏、边框与 Windows 任务栏，区别于软件窗口内剧场全屏）
/// - 系统托盘常驻：关闭窗口隐藏到托盘，托盘隐藏事件通知 Dart 侧自动暂停播放并落盘历史
class DesktopWindowBridge {
  DesktopWindowBridge._();
  static final DesktopWindowBridge instance = DesktopWindowBridge._();

  static const MethodChannel _channel = MethodChannel('sakura_tv/window');
  bool _handlerInstalled = false;
  final Set<VoidCallback> _hiddenListeners = {};
  final Set<VoidCallback> _exitListeners = {};

  void ensureInitialized() {
    if (!Platform.isWindows || _handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onHiddenToTray') {
        for (final cb in List<VoidCallback>.from(_hiddenListeners)) {
          try {
            cb();
          } catch (_) {}
        }
      } else if (call.method == 'onExitRequested') {
        for (final cb in List<VoidCallback>.from(_exitListeners)) {
          try {
            cb();
          } catch (_) {}
        }
      }
    });
  }

  void addOnHiddenToTrayListener(VoidCallback cb) {
    ensureInitialized();
    _hiddenListeners.add(cb);
  }

  void removeOnHiddenToTrayListener(VoidCallback cb) {
    _hiddenListeners.remove(cb);
  }

  void addOnExitRequestedListener(VoidCallback cb) {
    ensureInitialized();
    _exitListeners.add(cb);
  }

  void removeOnExitRequestedListener(VoidCallback cb) {
    _exitListeners.remove(cb);
  }

  Future<bool> setNativeFullscreen(bool fullscreen) async {
    if (!Platform.isWindows) return false;
    ensureInitialized();
    try {
      final res = await _channel.invokeMethod<bool>('setNativeFullscreen', {
        'fullscreen': fullscreen,
      });
      return res ?? fullscreen;
    } catch (_) {
      return false;
    }
  }

  Future<void> hideToTray() async {
    if (!Platform.isWindows) return;
    ensureInitialized();
    try {
      await _channel.invokeMethod('hideToTray');
    } catch (_) {}
  }

  Future<void> exitApp() async {
    if (!Platform.isWindows) return;
    ensureInitialized();
    try {
      await _channel.invokeMethod('exitApp');
    } catch (_) {}
  }
}
