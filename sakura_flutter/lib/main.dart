import 'dart:io';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';
import 'pages/main_pages.dart';
import 'services/anime4k_shaders.dart';
import 'services/local_hls_proxy.dart';
import 'state/app_state.dart';
import 'widgets/sakura_widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 控制图片解码内存缓存上限，保障长时间浏览流畅且不爆内存
  PaintingBinding.instance.imageCache.maximumSize = 120;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 120 * 1024 * 1024;
  MediaKit.ensureInitialized();
  try {
    await LocalHlsProxy.instance.ensureStarted();
  } catch (_) {}
  // 后台静默预解压 Anime4K GLSL 着色器（仅非 iOS 平台默认启用）
  if (!Platform.isIOS) {
    Anime4kShaders.ensureExtracted();
  }

  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    const opts = WindowOptions(
      size: Size(1280, 780),
      minimumSize: Size(920, 620),
      center: true,
      title: '樱花TV - 高清番剧客户端',
      backgroundColor: SakuraColors.bg,
    );
    windowManager.waitUntilReadyToShow(opts, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  runApp(const SakuraTvApp());
}

class SakuraTvApp extends StatefulWidget {
  const SakuraTvApp({super.key});

  @override
  State<SakuraTvApp> createState() => _SakuraTvAppState();
}

class _SakuraTvAppState extends State<SakuraTvApp> {
  final SakuraAppState _appState = SakuraAppState();

  @override
  void dispose() {
    _appState.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = const ColorScheme.dark(
      primary: SakuraColors.pink,
      onPrimary: Colors.white,
      surface: SakuraColors.surface,
      onSurface: SakuraColors.textPrimary,
      surfaceContainerHighest: SakuraColors.cardBg,
      outline: SakuraColors.divider,
    );

    return MaterialApp(
      title: '樱花TV',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: colorScheme,
        scaffoldBackgroundColor: SakuraColors.bg,
        appBarTheme: const AppBarTheme(
          backgroundColor: SakuraColors.bg,
          foregroundColor: SakuraColors.textPrimary,
          elevation: 0,
        ),
        fontFamilyFallback: Platform.isWindows ? const ['Microsoft YaHei UI', 'Segoe UI'] : null,
      ),
      home: MainShellPage(appState: _appState),
    );
  }
}
