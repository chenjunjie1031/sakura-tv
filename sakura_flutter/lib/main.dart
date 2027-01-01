import 'dart:async';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';
import 'models/models.dart';
import 'pages/main_pages.dart';
import 'services/anime4k_shaders.dart';
import 'services/desktop_window_bridge.dart';
import 'services/local_hls_proxy.dart';
import 'services/mobile_device_bridge.dart';
import 'services/user_library_store.dart';
import 'services/yhdmtv_repository.dart';
import 'state/app_state.dart';
import 'widgets/sakura_widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 按平台分级配置图片解码缓存上限：桌面端高缓存免重复解码，移动端控内存防 OOM / Jetsam
  final desktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
  PaintingBinding.instance.imageCache.maximumSize = desktop ? 320 : 100;
  PaintingBinding.instance.imageCache.maximumSizeBytes =
      desktop ? 220 * 1024 * 1024 : 80 * 1024 * 1024;

  // Android / iOS 移动端沉浸式 Edge-to-Edge 状态栏与导航栏 + 手机端默认竖屏防误转
  if (Platform.isAndroid || Platform.isIOS) {
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setSystemUIOverlayStyle(
        const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.light,
          systemNavigationBarContrastEnforced: false,
        ),
      );
      final views = WidgetsBinding.instance.platformDispatcher.views;
      final isTablet = views.isNotEmpty &&
          (views.first.physicalSize.shortestSide / views.first.devicePixelRatio) >= 600;
      if (!isTablet) {
        await MobileDeviceBridge.instance.setOrientation(MobileOrientationMode.portrait);
      }
    } catch (_) {}
  }

  MediaKit.ensureInitialized();
  await Future.wait([
    LocalHlsProxy.instance.ensureStarted().then<void>((_) {}).catchError((_) {}),
    UserLibraryStore.instance.init().catchError((_) {}),
  ]);
  // 后台静默预解压 Anime4K GLSL 着色器（仅在非 iOS 或用户已开启超分时预热）
  if (!Platform.isIOS || UserLibraryStore.instance.playerPrefs.anime4kMode != Anime4kMode.off) {
    unawaited(Anime4kShaders.ensureExtracted().catchError((_) => Directory.systemTemp));
  }

  if (Platform.isWindows) {
    DesktopWindowBridge.instance.ensureInitialized();
    DesktopWindowBridge.instance.addOnExitRequestedListener(() {
      UserLibraryStore.instance.flushSync();
    });
    try {
      await windowManager.ensureInitialized();
      const opts = WindowOptions(
        size: Size(1280, 780),
        minimumSize: Size(920, 620),
        center: true,
        title: '樱花TV - 高清番剧客户端',
      );
      windowManager.waitUntilReadyToShow(opts, () async {
        try {
          await windowManager.show();
          await windowManager.focus();
        } catch (_) {}
      });
    } catch (_) {}
  }

  runApp(const SakuraTvApp());
}

class SakuraTvApp extends StatefulWidget {
  const SakuraTvApp({super.key});

  @override
  State<SakuraTvApp> createState() => _SakuraTvAppState();
}

class _SakuraTvAppState extends State<SakuraTvApp> with WidgetsBindingObserver {
  final SakuraAppState _appState = SakuraAppState();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(UserLibraryStore.instance.flush());
    }
  }

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    PaintingBinding.instance.imageCache.clear();
    LocalHlsProxy.instance.handleMemoryPressure();
    YhdmtvRepository.instance.clearMemoryCaches();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
      scrollBehavior: const _SakuraScrollBehavior(),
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
        scrollbarTheme: ScrollbarThemeData(
          thickness: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.hovered) ? 7.0 : 5.0),
          radius: const Radius.circular(6),
          thumbColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.dragged)) return SakuraColors.pink;
            if (states.contains(WidgetState.hovered)) return const Color(0x88FF5C8D);
            return const Color(0x3D9BA3B8);
          }),
          trackColor: const WidgetStatePropertyAll(Colors.transparent),
          trackBorderColor: const WidgetStatePropertyAll(Colors.transparent),
        ),
        popupMenuTheme: PopupMenuThemeData(
          color: SakuraColors.cardBg,
          elevation: 10,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: SakuraColors.divider, width: 1),
          ),
        ),
        tooltipTheme: TooltipThemeData(
          waitDuration: const Duration(milliseconds: 450),
          decoration: BoxDecoration(
            color: const Color(0xEE171B2B),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: const Color(0x33FFFFFF), width: 0.7),
          ),
          textStyle: const TextStyle(color: Colors.white, fontSize: 11.5),
        ),
        snackBarTheme: SnackBarThemeData(
          backgroundColor: SakuraColors.cardBg,
          contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: SakuraColors.divider),
          ),
        ),
        fontFamilyFallback: Platform.isWindows ? const ['Microsoft YaHei UI', 'Segoe UI'] : null,
      ),
      home: MainShellPage(appState: _appState),
    );
  }
}

/// 跨端高性能滚动行为：支持桌面鼠标/触控板拖拽横滑，关闭桌面多余过度滚动光晕着色器
class _SakuraScrollBehavior extends MaterialScrollBehavior {
  const _SakuraScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.unknown,
      };

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) {
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      return child;
    }
    return super.buildOverscrollIndicator(context, child, details);
  }
}
