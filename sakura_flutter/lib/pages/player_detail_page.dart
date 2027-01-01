import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../models/models.dart';
import '../services/anime4k_shaders.dart';
import '../services/desktop_window_bridge.dart';
import '../services/local_hls_proxy.dart';
import '../services/mobile_device_bridge.dart';
import '../services/user_library_store.dart';
import '../services/yhdmtv_repository.dart';
import '../widgets/bili_player.dart';
import '../widgets/sakura_widgets.dart';

/// 跨三端（Android / iOS / Windows）详情与播放一体页：
/// - Windows 桌面 / iPad 宽屏（>= 960px）：左宽幅播放器 + 右侧 360px 固定详情与选集栏
/// - Android / iOS 手机端：顶部 16:9 播放器 + 下方番剧详情、选集与相关推荐
class PlayerDetailPage extends StatefulWidget {
  final int vodId;
  final int categoryId;
  final int initialEpisodeId;
  final int? initialPositionMs;
  final String initialTitle;
  final String initialCover;
  final String initialCoverFallback;

  const PlayerDetailPage({
    super.key,
    required this.vodId,
    required this.categoryId,
    this.initialEpisodeId = 0,
    this.initialPositionMs,
    this.initialTitle = '',
    this.initialCover = '',
    this.initialCoverFallback = '',
  });

  @override
  State<PlayerDetailPage> createState() => _PlayerDetailPageState();
}

class _PlayerDetailPageState extends State<PlayerDetailPage> with WidgetsBindingObserver {
  // 播放页会话代际号：防止 pushReplacement 切到相关推荐新番时，旧页延迟 dispose() 踩踏新页的防息屏/亮度/预取状态
  static int _activeSessionId = 0;
  late final int _sessionId = ++_activeSessionId;
  bool get _isSessionOwner => _sessionId == _activeSessionId;

  final _repo = YhdmtvRepository.instance;
  final _userStore = UserLibraryStore.instance;
  final GlobalKey _playerWidgetKey = GlobalKey();

  late final Player _player;
  late final VideoController _videoController;
  final List<StreamSubscription<dynamic>> _subs = [];

  AnimeDetail? _detail;
  bool _detailLoading = true;
  String? _detailError;

  int _selectedLineIdx = 0;
  bool _reverseOrder = false;
  bool _descExpanded = false;

  int _currentEpisodeId = 0;
  ResolvedEpisodePlay? _playState;
  bool _playLoading = false;
  String _playStatusMsg = '正在解析播放线路...';
  String? _playFailedBanner;
  int _currentSourceIdx = 0;
  bool _isTheaterMode = false; // 软件/窗口内全屏（YouTube 剧场模式）
  bool _isFullscreen = false; // 真正的显示器独占视频全屏
  bool _isPlayerLocked = false; // 移动端全屏防误触锁屏状态

  // 跨三端画质增强与交互偏好：首次默认关闭，用户修改后自动持久化并作为后续默认配置
  late bool _interpolationEnabled;
  late InterpolationMode _interpolationMode;
  late Anime4kMode _anime4kMode;
  late int _doubleTapStepSec;
  late bool _allowBackgroundAudio;
  double _sourceFps = 0.0;

  // 代际号、看门狗、初始化屏障、直连兜底与首帧精准续播位置
  int _loadGen = 0;
  bool _currentFileReady = false;
  bool _currentSourceUsingProxy = true;
  String _lastMpvError = '';
  Duration? _pendingResumePos;
  bool _pendingResumeShowBanner = false;
  String? _resumeBannerText;
  Timer? _resumeBannerTimer;
  Timer? _loadWatchdog;
  Timer? _nextEpPrewarmTimer;
  int _lastHistoryRecordMs = 0;
  late final Future<void> _playerInitFuture;

  @override
  void initState() {
    super.initState();
    // 自动匹配本地历史记录：若未指定具体集数，则自动续播上次观看的那一集与时间点
    final existingHist = _userStore.getHistory(widget.vodId, widget.categoryId);
    if (widget.initialEpisodeId > 0) {
      _currentEpisodeId = widget.initialEpisodeId;
    } else if (existingHist != null && existingHist.episodeId > 0) {
      _currentEpisodeId = existingHist.episodeId;
    } else {
      _currentEpisodeId = 0;
    }

    int? autoResumeMs = widget.initialPositionMs;
    if (autoResumeMs == null && existingHist != null) {
      if (_currentEpisodeId == 0 || _currentEpisodeId == existingHist.episodeId) {
        if (!existingHist.isFinished && existingHist.positionMs >= 3000) {
          autoResumeMs = existingHist.positionMs;
        }
      } else {
        final epPos = _userStore.getEpisodePositionMs(widget.vodId, widget.categoryId, _currentEpisodeId);
        if (epPos != null && epPos >= 5000) {
          autoResumeMs = epPos;
        }
      }
    }
    if (autoResumeMs != null && autoResumeMs >= 3000) {
      _pendingResumePos = Duration(milliseconds: autoResumeMs);
      _pendingResumeShowBanner = true;
    }

    final savedPrefs = _userStore.playerPrefs;
    _interpolationEnabled = Platform.isAndroid && savedPrefs.interpolationEnabled;
    _interpolationMode = savedPrefs.interpolationMode;
    _anime4kMode = savedPrefs.anime4kMode;
    _doubleTapStepSec = savedPrefs.doubleTapStepSec;
    _allowBackgroundAudio = savedPrefs.allowBackgroundAudio;
    _player = Player(
      configuration: PlayerConfiguration(
        bufferSize: Platform.isIOS ? 48 * 1024 * 1024 : (Platform.isAndroid ? 64 * 1024 * 1024 : 96 * 1024 * 1024),
      ),
    );
    _videoController = VideoController(_player);

    WidgetsBinding.instance.addObserver(this);
    _playerInitFuture = _initPlayerConfigAndListeners();
    DesktopWindowBridge.instance.addOnHiddenToTrayListener(_onWindowHiddenToTray);
    _reloadAll();
  }

  void _savePlayerPrefs() {
    _userStore.updatePlayerPreferences(
      PlayerPreferences(
        interpolationEnabled: _interpolationEnabled,
        interpolationMode: _interpolationMode,
        anime4kMode: _anime4kMode,
        doubleTapStepSec: _doubleTapStepSec,
        allowBackgroundAudio: _allowBackgroundAudio,
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (isDesktopPlatform) return;
    if (state == AppLifecycleState.inactive) {
      // iOS 上滑多任务/锁屏瞬间即落盘进度，防止被挂起丢失
      _persistWatchProgress(immediate: true);
      unawaited(_userStore.flush());
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _persistWatchProgress(immediate: true);
      unawaited(_userStore.flush());
      MobileDeviceBridge.instance.setKeepScreenOn(false);
      MobileDeviceBridge.instance.resetBrightness();
      if (!_allowBackgroundAudio && _player.state.playing) {
        _player.pause();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (Platform.isIOS) {
        unawaited(LocalHlsProxy.instance.ensureStarted());
      }
      if (_player.state.playing) {
        MobileDeviceBridge.instance.setKeepScreenOn(true);
      }
    }
  }

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    PaintingBinding.instance.imageCache.clear();
    LocalHlsProxy.instance.handleMemoryPressure();
    YhdmtvRepository.instance.clearMemoryCaches();
  }

  void _onWindowHiddenToTray() {
    _persistWatchProgress(immediate: true);
    if (_player.state.playing) {
      _player.pause();
    }
    if (mounted && _isFullscreen) {
      setState(() => _isFullscreen = false);
    }
  }

  Future<void> _initPlayerConfigAndListeners() async {
    // 等待 NativeVideoController（尤其是 iOS TextureHW EAGLContext）完全注册后再配置与喂流
    try {
      await _videoController.platform.future.timeout(const Duration(seconds: 6));
    } catch (_) {}

    if (!Platform.isIOS || _anime4kMode != Anime4kMode.off) {
      await Anime4kShaders.ensureExtracted();
    }
    await applyMpvEnhancements(
      _player,
      videoController: _videoController,
      interpolationEnabled: _interpolationEnabled,
      interpolationMode: _interpolationMode,
      anime4kMode: _anime4kMode,
      playbackRate: _player.state.rate,
    );

    final platform = _player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.observeProperty('container-fps', (val) async {
          final fps = double.tryParse(val);
          if (fps != null && fps > 1.0 && mounted) {
            setState(() => _sourceFps = fps);
          }
        });
      } catch (_) {}
    }

    void markPlaybackReady() {
      _loadWatchdog?.cancel();
      final wasReady = _currentFileReady;
      _currentFileReady = true;
      if (!wasReady) {
        _scheduleNextEpisodePrewarm();
      }
      if (mounted && (_playStatusMsg.isNotEmpty || _playFailedBanner != null)) {
        setState(() {
          _playStatusMsg = '';
          _playFailedBanner = null;
        });
      }
    }

    _subs.add(_player.stream.position.listen((pos) {
      if (pos.inMilliseconds > 150 && mounted) {
        markPlaybackReady();
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - _lastHistoryRecordMs >= 5000) {
          _lastHistoryRecordMs = now;
          _persistWatchProgress(immediate: false);
        }
      }
    }));

    _subs.add(_player.stream.playing.listen((playing) {
      if (!isDesktopPlatform) {
        MobileDeviceBridge.instance.setKeepScreenOn(playing);
      }
      if (!playing && _currentFileReady) {
        _persistWatchProgress(immediate: true);
      }
    }));

    _subs.add(_player.stream.videoParams.listen((vp) {
      if ((vp.dw ?? 0) > 0 && (vp.dh ?? 0) > 0 && mounted) {
        markPlaybackReady();
        // NativeVideoController 收到新分辨率后会先将离屏纹理重置为源分辨率，
        // 延迟 80ms 重新同步超分目标尺寸，确保 iOS / Windows 的 Anime4K 2x 网络切集后持续生效。
        if (_anime4kMode != Anime4kMode.off) {
          Future<void>.delayed(const Duration(milliseconds: 80), () {
            if (!mounted) return;
            unawaited(
              syncSuperResTextureSize(
                _player,
                _videoController,
                anime4kMode: _anime4kMode,
                playbackRate: _player.state.rate,
              ),
            );
          });
        }
      }
    }));

    _subs.add(_player.stream.duration.listen((dur) {
      if (dur.inMilliseconds > 0 && mounted) {
        final resume = _pendingResumePos;
        if (resume != null && resume.inSeconds > 1) {
          _pendingResumePos = null;
          final showBanner = _pendingResumeShowBanner;
          _pendingResumeShowBanner = false;
          final clamped = (resume < dur - const Duration(seconds: 2)) ? resume : Duration.zero;
          if (clamped > Duration.zero) {
            LocalHlsProxy.instance.hintSeekPosition(clamped);
            _player.seek(clamped);
            if (showBanner) {
              _showResumeBanner(clamped);
            }
          }
        }
      }
    }));

    _subs.add(_player.stream.completed.listen((done) {
      if (done && _currentFileReady && mounted) {
        final nextId = _nextEpisodeId;
        if (nextId != null && nextId > 0) {
          _loadEpisode(nextId);
        }
      }
    }));

    // 针对断流/打不开/滤镜失效错误自动恢复或切源，忽略 vd 硬解降级等非致命日志
    _subs.add(_player.stream.error.listen((err) {
      if (!mounted || err.isEmpty) return;
      _lastMpvError = err;
      final lower = err.toLowerCase();
      // 若滤镜或着色器报错，立刻自动降级回原生硬解并重试，避免黑屏踢轨
      if (lower.contains('lavfi') ||
          lower.contains('creating filter') ||
          lower.contains('glsl') ||
          lower.contains('shader')) {
        if (_interpolationEnabled || _anime4kMode != Anime4kMode.off) {
          setState(() {
            _interpolationEnabled = false;
            _anime4kMode = Anime4kMode.off;
          });
          _savePlayerPrefs();
          applyMpvEnhancements(
            _player,
            videoController: _videoController,
            interpolationEnabled: false,
            interpolationMode: _interpolationMode,
            anime4kMode: Anime4kMode.off,
            playbackRate: _player.state.rate,
          );
        }
        if (!_currentFileReady) {
          final p = _playState;
          if (p != null) {
            _playSourceAt(p, _currentSourceIdx, preservePosition: true, useProxy: _currentSourceUsingProxy);
          }
        }
        return;
      }
      if (_currentFileReady) return;
      final isFatalOpenError = lower.contains('failed to open') ||
          lower.contains('failed to recognize') ||
          lower.contains('error loading') ||
          lower.contains('no video or audio') ||
          lower.contains('tcp:') ||
          lower.contains('http error') ||
          lower.contains('connection refused') ||
          lower.contains('timed out') ||
          lower.contains('403 forbidden') ||
          lower.contains('404 not found') ||
          lower.contains('502 bad gateway');
      if (isFatalOpenError) {
        _handleCurrentSourceFailed(err);
      }
    }));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    DesktopWindowBridge.instance.removeOnHiddenToTrayListener(_onWindowHiddenToTray);
    final isOwner = _isSessionOwner;
    if (isOwner) {
      if (_isFullscreen && Platform.isWindows) {
        DesktopWindowBridge.instance.setNativeFullscreen(false);
      }
      if (!isDesktopPlatform) {
        MobileDeviceBridge.instance.setKeepScreenOn(false);
        MobileDeviceBridge.instance.resetBrightness();
      }
      LocalHlsProxy.instance.setHighSpeedMode(false);
      LocalHlsProxy.instance.clearPrefetch();
    }
    _persistWatchProgress(immediate: true);
    unawaited(_userStore.flush());
    _loadWatchdog?.cancel();
    _resumeBannerTimer?.cancel();
    _nextEpPrewarmTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    super.dispose();
  }

  String get _effectiveTitle =>
      (_detail?.title.isNotEmpty == true) ? _detail!.title : widget.initialTitle;

  String get _effectiveCover =>
      (_detail?.cover.isNotEmpty == true) ? _detail!.cover : widget.initialCover;

  String get _effectiveCoverFallback =>
      (_detail?.coverFallback.isNotEmpty == true) ? _detail!.coverFallback : widget.initialCoverFallback;

  void _showResumeBanner(Duration pos) {
    final epName = _playState?.episodeName ?? '';
    final timeStr = formatWatchTimeMs(pos.inMilliseconds);
    final text = epName.isNotEmpty ? '已为您续播至 $epName $timeStr' : '已为您续播至 $timeStr';
    _resumeBannerTimer?.cancel();
    if (!mounted) return;
    setState(() => _resumeBannerText = text);
    _resumeBannerTimer = Timer(const Duration(milliseconds: 5500), () {
      if (mounted) setState(() => _resumeBannerText = null);
    });
  }

  void _persistWatchProgress({required bool immediate}) {
    final epId = _playState?.episodeId ?? _currentEpisodeId;
    final epName = _playState?.episodeName ?? '';
    if (epId <= 0 && epName.isEmpty) return;

    var posMs = _player.state.position.inMilliseconds;
    var durMs = _player.state.duration.inMilliseconds;

    // 若视频尚未就绪或尚未完成自动续播 seek，禁止用 00:00 覆盖已有的历史进度
    if (!_currentFileReady || _pendingResumePos != null) {
      final existing = _userStore.getHistory(widget.vodId, widget.categoryId);
      final preservedPos = _pendingResumePos?.inMilliseconds ??
          (existing != null && existing.episodeId == epId
              ? existing.positionMs
              : (_userStore.getEpisodePositionMs(widget.vodId, widget.categoryId, epId) ?? 0));
      if (posMs <= 0 && preservedPos > 0) {
        posMs = preservedPos;
        if (durMs <= 0 && existing != null && existing.episodeId == epId) {
          durMs = existing.durationMs;
        }
      } else if (!_currentFileReady && posMs <= 0) {
        return;
      }
    }

    _userStore.recordWatchProgress(
      vodId: widget.vodId,
      categoryId: widget.categoryId,
      categoryName: _detail?.categoryName ?? (SiteConstants.categoryMap[widget.categoryId] ?? ''),
      title: _effectiveTitle,
      cover: _effectiveCover,
      coverFallback: _effectiveCoverFallback,
      episodeId: epId,
      episodeName: epName.isNotEmpty ? epName : '正片',
      positionMs: posMs,
      durationMs: durMs,
      immediateFlush: immediate,
    );
  }

  void _handleToggleFollow() {
    final nowFollowed = _userStore.toggleFollow(
      vodId: widget.vodId,
      categoryId: widget.categoryId,
      categoryName: _detail?.categoryName ?? (SiteConstants.categoryMap[widget.categoryId] ?? ''),
      title: _effectiveTitle,
      cover: _effectiveCover,
      coverFallback: _effectiveCoverFallback,
      statusNote: _detail?.statusNote ?? '',
      year: _detail?.year ?? '',
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(nowFollowed ? '已加入追番（在看）' : '已取消追番'),
          duration: const Duration(milliseconds: 1600),
          behavior: SnackBarBehavior.floating,
          backgroundColor: SakuraColors.cardBg,
        ),
      );
  }

  void _handleSetFollowStatus(FollowStatus status) {
    _userStore.setFollowStatus(
      vodId: widget.vodId,
      categoryId: widget.categoryId,
      status: status,
      categoryName: _detail?.categoryName ?? (SiteConstants.categoryMap[widget.categoryId] ?? ''),
      title: _effectiveTitle,
      cover: _effectiveCover,
      coverFallback: _effectiveCoverFallback,
      statusNote: _detail?.statusNote ?? '',
      year: _detail?.year ?? '',
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('追番状态已更新为「${status.label}」'),
          duration: const Duration(milliseconds: 1600),
          behavior: SnackBarBehavior.floating,
          backgroundColor: SakuraColors.cardBg,
        ),
      );
  }

  List<EpisodeItem> get _activeLineEpisodes {
    final lines = _detail?.playLines ?? const [];
    if (lines.isEmpty) return const [];
    return lines[_selectedLineIdx.clamp(0, lines.length - 1)].episodes;
  }

  int? get _nextEpisodeId {
    final direct = _playState?.nextEpisodeId;
    if (direct != null && direct > 0) return direct;
    final eps = _activeLineEpisodes;
    final idx = eps.indexWhere((e) => e.episodeId == _currentEpisodeId);
    if (idx >= 0 && idx + 1 < eps.length) return eps[idx + 1].episodeId;
    return null;
  }

  void _reloadAll() {
    _loadDetail();
    _loadEpisode(_currentEpisodeId, isInitialLoad: true);
  }

  Future<void> _loadDetail() async {
    setState(() {
      _detailLoading = true;
      _detailError = null;
    });
    try {
      final d = await _repo.getDetail(widget.vodId, widget.categoryId);
      if (!mounted) return;
      _userStore.syncFollowMetadata(d);
      setState(() {
        _detail = d;
        _detailLoading = false;
      });
      _persistWatchProgress(immediate: false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _detailError = e.toString();
        _detailLoading = false;
      });
    }
  }

  void _scheduleNextEpisodePrewarm() {
    _nextEpPrewarmTimer?.cancel();
    final nextId = _nextEpisodeId;
    if (nextId == null || nextId <= 0 || nextId == _currentEpisodeId) return;
    _nextEpPrewarmTimer = Timer(const Duration(milliseconds: 2500), () {
      if (!mounted || !_currentFileReady) return;
      final targetNext = _nextEpisodeId;
      if (targetNext != null && targetNext > 0 && targetNext != _currentEpisodeId) {
        _repo.prewarmEpisodeSources(widget.vodId, widget.categoryId, targetNext);
      }
    });
  }

  Future<void> _loadEpisode(int epId, {bool isInitialLoad = false, bool forceRefresh = false}) async {
    if (!isInitialLoad && _currentFileReady) {
      _persistWatchProgress(immediate: true);
    }
    final gen = ++_loadGen;
    _loadWatchdog?.cancel();
    _nextEpPrewarmTimer?.cancel();
    Duration? resumeForEp;
    bool showBanner = false;
    if (isInitialLoad) {
      resumeForEp = _pendingResumePos;
      showBanner = _pendingResumeShowBanner;
    } else if (epId > 0) {
      final savedMs = _userStore.getEpisodePositionMs(widget.vodId, widget.categoryId, epId);
      if (savedMs != null && savedMs >= 5000) {
        resumeForEp = Duration(milliseconds: savedMs);
        showBanner = true;
      }
    }
    setState(() {
      _playLoading = true;
      _playFailedBanner = null;
      _resumeBannerText = null;
      _currentEpisodeId = epId;
      _playStatusMsg = '正在解析播放源...';
    });
    try {
      final resolved = await _repo.resolvePlaySources(
        widget.vodId,
        widget.categoryId,
        episodeId: epId,
        forceRefresh: forceRefresh,
      );
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _playState = resolved;
        _currentEpisodeId = resolved.episodeId;
        _playLoading = false;
      });
      // 解析成功即登记历史记录，即使马上退出也不会丢集数
      _userStore.recordWatchProgress(
        vodId: widget.vodId,
        categoryId: widget.categoryId,
        categoryName: _detail?.categoryName ?? (SiteConstants.categoryMap[widget.categoryId] ?? ''),
        title: _effectiveTitle,
        cover: _effectiveCover,
        coverFallback: _effectiveCoverFallback,
        episodeId: resolved.episodeId,
        episodeName: resolved.episodeName,
        positionMs: resumeForEp?.inMilliseconds ?? 0,
        durationMs: 0,
        immediateFlush: false,
      );
      if (resolved.sources.isEmpty) {
        setState(() {
          _playFailedBanner = '该集暂无可用播放线路';
          _playStatusMsg = '';
        });
      } else {
        await _playSourceAt(
          resolved,
          0,
          preservePosition: false,
          overrideResumePos: resumeForEp,
          showResumeBanner: showBanner,
        );
      }
    } catch (e) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _playLoading = false;
        _playFailedBanner = '解析失败: $e';
        _playStatusMsg = '';
      });
    }
  }

  Future<void> _playSourceAt(
    ResolvedEpisodePlay resolved,
    int idx, {
    required bool preservePosition,
    bool useProxy = true,
    Duration? overrideResumePos,
    bool showResumeBanner = false,
  }) async {
    if (idx < 0 || idx >= resolved.sources.length) {
      final errDetail = _lastMpvError.isNotEmpty ? ' ($_lastMpvError)' : '';
      setState(() {
        _playFailedBanner = '当前集数全部线路加载失败$errDetail，请点击刷新重试';
        _playStatusMsg = '';
      });
      return;
    }
    final gen = ++_loadGen;
    _loadWatchdog?.cancel();
    _pendingResumePos = overrideResumePos ?? (preservePosition ? _player.state.position : null);
    _pendingResumeShowBanner = overrideResumePos != null && showResumeBanner;
    _currentSourceUsingProxy = useProxy;
    _lastMpvError = '';
    final src = resolved.sources[idx];
    LocalHlsProxy.instance.clearPrefetch();

    setState(() {
      _currentSourceIdx = idx;
      _currentFileReady = false;
      _playFailedBanner = null;
      _playStatusMsg = useProxy
          ? '正在缓冲 ${resolved.episodeName} · 线路${idx + 1}'
          : '正在直连 ${resolved.episodeName} · 线路${idx + 1}';
    });

    // 确保底层 VideoController / TextureHW 已就绪，防止 iOS 竞态黑屏
    await _playerInitFuture;
    if (!mounted || gen != _loadGen) return;

    String playUrl = src.url;
    if (useProxy) {
      try {
        playUrl = await LocalHlsProxy.instance.wrapUrl(
          src.url,
          startPosition: _pendingResumePos,
        );
      } catch (_) {
        _currentSourceUsingProxy = false;
        playUrl = src.url;
      }
    }
    if (!mounted || gen != _loadGen) return;

    _loadWatchdog = Timer(const Duration(seconds: 12), () {
      if (mounted && gen == _loadGen && !_currentFileReady) {
        _handleCurrentSourceFailed(_lastMpvError.isNotEmpty ? _lastMpvError : 'TIMEOUT');
      }
    });

    final media = _currentSourceUsingProxy
        ? Media(playUrl)
        : Media(playUrl, httpHeaders: const {'User-Agent': SiteConstants.userAgent});
    await _player.open(media, play: true);
  }

  void _handleCurrentSourceFailed(String reason) {
    final p = _playState;
    if (p == null) return;
    // 若本地回环代理在 iOS/特殊网络下异常，先对当前线路自动尝试一次直连兜底
    if (_currentSourceUsingProxy && _currentSourceIdx < p.sources.length) {
      setState(() => _playStatusMsg = '线路${_currentSourceIdx + 1}切换直连模式重试...');
      _playSourceAt(p, _currentSourceIdx, preservePosition: true, useProxy: false);
      return;
    }
    final nextIdx = _currentSourceIdx + 1;
    if (nextIdx < p.sources.length) {
      setState(() => _playStatusMsg = '当前线路不可用，自动切至线路${nextIdx + 1}...');
      _playSourceAt(p, nextIdx, preservePosition: true, useProxy: true);
    } else {
      final shortErr = reason.length > 72 ? '${reason.substring(0, 72)}...' : reason;
      setState(() {
        _playFailedBanner = '全部 ${p.sources.length} 条线路加载失败 ($shortErr)，请点刷新重试';
        _playStatusMsg = '';
      });
    }
  }

  void _openAnotherAnime(AnimeCard rel) {
    _persistWatchProgress(immediate: true);
    unawaited(_userStore.flush());
    unawaited(_player.stop());
    // 使用 pushReplacement 替换当前播放页：
    // 1. 无论连续点多少部相关推荐，返回键只需退一层即可回到搜索页/首页，绝不会出现连退两层/多层；
    // 2. 立即释放旧的 libmpv Player 实例与显存纹理，防止移动端堆叠多个解码器导致 OOM。
    Navigator.of(context).pushReplacement(
      adaptivePageRoute(
        PlayerDetailPage(
          vodId: rel.id,
          categoryId: rel.categoryId,
          initialTitle: rel.title,
          initialCover: rel.cover,
          initialCoverFallback: rel.coverFallback,
        ),
      ),
    );
  }

  void _toggleTheaterMode() {
    setState(() {
      if (_isFullscreen) {
        // 从显示器真全屏切回软件窗口全屏（剧场模式）
        _isFullscreen = false;
        _isTheaterMode = true;
      } else {
        _isTheaterMode = !_isTheaterMode;
      }
    });
  }

  void _toggleFullscreen() {
    setState(() => _isFullscreen = !_isFullscreen);
  }

  Widget _buildPlayerWidget() {
    return ListenableBuilder(
      key: _playerWidgetKey,
      listenable: _userStore,
      builder: (_, __) {
        final followed = _userStore.isFollowed(widget.vodId, widget.categoryId);
        return BiliMediaKitPlayer(
          player: _player,
          videoController: _videoController,
          title: _effectiveTitle,
          episodeName: _playState?.episodeName ?? '',
          statusText: _playStatusMsg,
          isLoading: _playLoading,
          isFullscreen: _isFullscreen,
          isTheaterMode: _isTheaterMode,
          episodes: _activeLineEpisodes,
          currentEpisodeId: _currentEpisodeId,
          sources: _playState?.sources ?? const [],
          currentSourceIdx: _currentSourceIdx,
          hasNextEpisode: (_nextEpisodeId ?? 0) > 0,
          interpolationEnabled: _interpolationEnabled,
          interpolationMode: _interpolationMode,
          anime4kMode: _anime4kMode,
          sourceFps: _sourceFps,
          isFollowed: followed,
          resumeBannerText: _resumeBannerText,
          doubleTapStepSec: _doubleTapStepSec,
          allowBackgroundAudio: _allowBackgroundAudio,
          onToggleFullscreen: _toggleFullscreen,
          onToggleTheaterMode: isDesktopPlatform ? _toggleTheaterMode : null,
          onBack: () => Navigator.of(context).maybePop(),
          onSelectEpisode: _loadEpisode,
          onNextEpisode: () {
            final nextId = _nextEpisodeId;
            if (nextId != null && nextId > 0) _loadEpisode(nextId);
          },
          onSelectSource: (idx) {
            final p = _playState;
            if (p != null) _playSourceAt(p, idx, preservePosition: true);
          },
          onReload: () => _loadEpisode(_currentEpisodeId, forceRefresh: true),
          onToggleFollow: _handleToggleFollow,
          onRestartFromBeginning: () {
            _resumeBannerTimer?.cancel();
            setState(() => _resumeBannerText = null);
            LocalHlsProxy.instance.hintSeekPosition(Duration.zero);
            _player.seek(Duration.zero);
            _persistWatchProgress(immediate: true);
          },
          onDismissResumeBanner: () {
            _resumeBannerTimer?.cancel();
            setState(() => _resumeBannerText = null);
          },
          onChangeInterpolation: (enabled, mode) {
            setState(() {
              _interpolationEnabled = enabled;
              _interpolationMode = mode;
            });
            _savePlayerPrefs();
            applyMpvEnhancements(
              _player,
              videoController: _videoController,
              interpolationEnabled: enabled,
              interpolationMode: mode,
              anime4kMode: _anime4kMode,
              playbackRate: _player.state.rate,
            );
          },
          onChangeAnime4k: (mode) {
            setState(() => _anime4kMode = mode);
            _savePlayerPrefs();
            applyMpvEnhancements(
              _player,
              videoController: _videoController,
              interpolationEnabled: _interpolationEnabled,
              interpolationMode: _interpolationMode,
              anime4kMode: mode,
              playbackRate: _player.state.rate,
            );
          },
          onChangeDoubleTapStep: (sec) {
            setState(() => _doubleTapStepSec = sec);
            _savePlayerPrefs();
          },
          onChangeAllowBackgroundAudio: (allow) {
            setState(() => _allowBackgroundAudio = allow);
            _savePlayerPrefs();
          },
          onLockChanged: (locked) {
            if (mounted && _isPlayerLocked != locked) {
              setState(() => _isPlayerLocked = locked);
            }
          },
          isSessionOwner: () => _isSessionOwner,
        );
      },
    );
  }

  Widget _buildDetailPanel({required bool isDesktopSplit}) {
    if (_detailLoading) return const DetailSkeleton();
    if (_detailError != null) return CenterErrorView(message: _detailError!, onRetry: _reloadAll);
    final d = _detail;
    if (d == null) return const SizedBox.shrink();

    final lines = d.playLines;
    final safeIdx = lines.isEmpty ? 0 : _selectedLineIdx.clamp(0, lines.length - 1);
    final eps = lines.isEmpty
        ? const <EpisodeItem>[]
        : (_reverseOrder ? lines[safeIdx].episodes.reversed.toList() : lines[safeIdx].episodes);

    return RepaintBoundary(
      child: ListView(
        scrollCacheExtent: const ScrollCacheExtent.pixels(480),
        physics: isIosPlatform ? const BouncingScrollPhysics() : const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(14),
      children: [
        if (_playFailedBanner != null)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0x33FF5C8D),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(_playFailedBanner!, style: const TextStyle(color: SakuraColors.pink, fontSize: 12)),
                ),
                GestureDetector(
                  onTap: () => _loadEpisode(_currentEpisodeId),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: SakuraColors.pink, borderRadius: BorderRadius.circular(12)),
                    child: const Text('重试', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),

        // 封面缩略图 + 标题 + 评分 + B 站同款立体追番按钮
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (d.cover.isNotEmpty) ...[
              Container(
                width: 56,
                height: 76,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: SakuraColors.divider, width: 1),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(7),
                  child: SakuraCoverImage(
                    url: d.cover,
                    fallbackUrl: d.coverFallback,
                    memCacheWidth: 200,
                  ),
                ),
              ),
              const SizedBox(width: 11),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    d.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 17, fontWeight: FontWeight.w800, height: 1.25),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      ListenableBuilder(
                        listenable: _userStore,
                        builder: (_, __) => _buildFollowActionButton(),
                      ),
                      if (d.doubanScore.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0x22FFB84D),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0x55FFB84D), width: 0.8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.star_rounded, color: SakuraColors.gold, size: 13),
                              const SizedBox(width: 2),
                              Text(
                                d.doubanScore,
                                style: const TextStyle(color: SakuraColors.gold, fontSize: 11, fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final label in [
              d.categoryName,
              d.year,
              d.region,
              d.statusNote,
            ].where((e) => e.isNotEmpty))
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                decoration: BoxDecoration(
                  color: SakuraColors.cardBg,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: SakuraColors.divider, width: 0.7),
                ),
                child: Text(label, style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 11)),
              ),
          ],
        ),
        if (d.director.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('导演：${d.director}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12)),
        ],
        if (d.actors.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            '主演：${d.actors}',
            maxLines: _descExpanded ? 6 : 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12),
          ),
        ],
        if (d.description.isNotEmpty) ...[
          const SizedBox(height: 8),
          GestureDetector(
            onTap: () => setState(() => _descExpanded = !_descExpanded),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  d.description,
                  maxLines: _descExpanded ? 20 : 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12, height: 1.5),
                ),
                const SizedBox(height: 3),
                Text(
                  _descExpanded ? '收起简介' : '展开全部',
                  style: const TextStyle(color: SakuraColors.pink, fontSize: 11),
                ),
              ],
            ),
          ),
        ],

        // 选集区域
        if (lines.isNotEmpty) ...[
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (lines.length == 1)
                Text(
                  '选集 · 共 ${lines[0].episodes.length} 集',
                  style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 15, fontWeight: FontWeight.bold),
                )
              else
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: List.generate(lines.length, (idx) {
                        final on = idx == safeIdx;
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: GestureDetector(
                            onTap: () => setState(() => _selectedLineIdx = idx),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: on ? SakuraColors.pinkSoft : SakuraColors.cardBg,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${lines[idx].lineName} (${lines[idx].episodes.length})',
                                style: TextStyle(
                                  color: on ? SakuraColors.pink : SakuraColors.textSecondary,
                                  fontSize: 13,
                                  fontWeight: on ? FontWeight.bold : FontWeight.normal,
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                ),
              TextButton.icon(
                onPressed: () => setState(() => _reverseOrder = !_reverseOrder),
                icon: const Icon(Icons.swap_vert, size: 16, color: SakuraColors.textSecondary),
                label: Text(_reverseOrder ? '倒序' : '正序', style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12)),
              ),
              if (!isDesktopSplit && eps.length > 12)
                TextButton(
                  onPressed: () => _openAllEpisodesSheet(lines),
                  style: TextButton.styleFrom(
                    foregroundColor: SakuraColors.pink,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: const Size(0, 32),
                  ),
                  child: Text('全部 ${eps.length} 集 >', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          ListenableBuilder(
            listenable: _userStore,
            builder: (_, __) {
              // 移动端大集数番剧（>12集）采用 B 站式横向单行选集条 + 全部选集底抽屉，避免把相关推荐挤出几十屏且 0 卡顿
              if (!isDesktopSplit && eps.length > 12) {
                return SizedBox(
                  height: 44,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    physics: isIosPlatform ? const BouncingScrollPhysics() : const AlwaysScrollableScrollPhysics(),
                    itemCount: eps.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, i) {
                      final ep = eps[i];
                      return SizedBox(
                        width: 88,
                        child: _buildEpisodeTile(ep),
                      );
                    },
                  ),
                );
              }
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: isDesktopSplit ? 3 : 4,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                  childAspectRatio: 2.35,
                ),
                itemCount: eps.length,
                itemBuilder: (_, i) => _buildEpisodeTile(eps[i]),
              );
            },
          ),
        ],

        // 相关推荐
        if (d.related.isNotEmpty) ...[
          const SizedBox(height: 18),
          const Text('相关推荐', style: TextStyle(color: SakuraColors.textPrimary, fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          SizedBox(
            height: 182,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              scrollCacheExtent: const ScrollCacheExtent.pixels(360),
              itemCount: d.related.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, i) {
                final rel = d.related[i];
                return SizedBox(
                  width: 108,
                  child: AnimePosterCard(
                    item: rel,
                    onTap: () => _openAnotherAnime(rel),
                  ),
                );
              },
            ),
          ),
        ],
        SizedBox(height: isDesktopSplit ? 16 : (16 + MediaQuery.paddingOf(context).bottom)),
      ],
      ),
    );
  }

  Widget _buildEpisodeTile(EpisodeItem ep, {VoidCallback? onSelected}) {
    final playing = ep.episodeId == _currentEpisodeId;
    final watched = !playing && _userStore.hasWatchedEpisode(widget.vodId, widget.categoryId, ep.episodeId);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () {
          if (!isDesktopPlatform) HapticFeedback.selectionClick();
          _loadEpisode(ep.episodeId);
          onSelected?.call();
        },
        child: Stack(
          children: [
            Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: playing ? SakuraColors.pinkSoft : SakuraColors.cardBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: playing
                      ? SakuraColors.pink
                      : (watched ? const Color(0x44FF5C8D) : Colors.transparent),
                ),
              ),
              child: Text(
                ep.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: playing
                      ? SakuraColors.pink
                      : (watched ? SakuraColors.textSecondary : SakuraColors.textPrimary),
                  fontSize: 12,
                  fontWeight: playing ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ),
            if (watched)
              Positioned(
                top: 4,
                right: 4,
                child: Container(
                  width: 5,
                  height: 5,
                  decoration: const BoxDecoration(
                    color: SakuraColors.pink,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _openAllEpisodesSheet(List<PlayLineGroup> lines) {
    if (lines.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: SakuraColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (_, setSheetState) {
            final safeIdx = _selectedLineIdx.clamp(0, lines.length - 1);
            final eps = _reverseOrder
                ? lines[safeIdx].episodes.reversed.toList()
                : lines[safeIdx].episodes;
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.65,
              minChildSize: 0.42,
              maxChildSize: 0.88,
              builder: (_, scrollCtrl) => SafeArea(
                top: false,
                child: Column(
                  children: [
                    Container(
                      margin: const EdgeInsets.only(top: 10, bottom: 6),
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: SakuraColors.divider,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 10, 8),
                      child: Row(
                        children: [
                          Text(
                            '全部选集 · 共 ${eps.length} 集',
                            style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 15, fontWeight: FontWeight.bold),
                          ),
                          const Spacer(),
                          TextButton.icon(
                            onPressed: () {
                              setState(() => _reverseOrder = !_reverseOrder);
                              setSheetState(() {});
                            },
                            icon: const Icon(Icons.swap_vert, size: 16, color: SakuraColors.textSecondary),
                            label: Text(_reverseOrder ? '倒序' : '正序', style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12)),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(sheetCtx).pop(),
                            icon: const Icon(Icons.close, color: SakuraColors.textSecondary, size: 20),
                          ),
                        ],
                      ),
                    ),
                    if (lines.length > 1)
                      SizedBox(
                        height: 36,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: lines.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (_, idx) {
                            final on = idx == safeIdx;
                            return GestureDetector(
                              onTap: () {
                                setState(() => _selectedLineIdx = idx);
                                setSheetState(() {});
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: on ? SakuraColors.pinkSoft : SakuraColors.cardBg,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: on ? SakuraColors.pink : Colors.transparent),
                                ),
                                child: Text(
                                  '${lines[idx].lineName} (${lines[idx].episodes.length})',
                                  style: TextStyle(
                                    color: on ? SakuraColors.pink : SakuraColors.textSecondary,
                                    fontSize: 12,
                                    fontWeight: on ? FontWeight.bold : FontWeight.normal,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ListenableBuilder(
                        listenable: _userStore,
                        builder: (_, __) => GridView.builder(
                          controller: scrollCtrl,
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 4,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                            childAspectRatio: 2.25,
                          ),
                          itemCount: eps.length,
                          itemBuilder: (_, i) => _buildEpisodeTile(
                            eps[i],
                            onSelected: () => Navigator.of(sheetCtx).pop(),
                          ),
                        ),
                      ),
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

  Widget _buildFollowActionButton() {
    final follow = _userStore.getFollow(widget.vodId, widget.categoryId);
    if (follow == null) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: _handleToggleFollow,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
            decoration: BoxDecoration(
              gradient: SakuraColors.pinkGradient,
              borderRadius: BorderRadius.circular(18),
              boxShadow: const [BoxShadow(color: Color(0x44FF5C8D), blurRadius: 8, offset: Offset(0, 3))],
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add_rounded, color: Colors.white, size: 16),
                SizedBox(width: 2),
                Text('追番', style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.bold)),
              ],
            ),
          ),
        ),
      );
    }

    return PopupMenuButton<String>(
      tooltip: '管理追番状态',
      color: SakuraColors.cardBg,
      onSelected: (val) {
        if (val == '__remove__') {
          _handleToggleFollow();
        } else {
          _handleSetFollowStatus(FollowStatus.fromName(val));
        }
      },
      itemBuilder: (_) => [
        for (final st in FollowStatus.values)
          PopupMenuItem<String>(
            value: st.name,
            height: 36,
            child: Row(
              children: [
                Icon(
                  st == follow.status ? Icons.check_circle : Icons.circle_outlined,
                  size: 15,
                  color: st == follow.status ? SakuraColors.pink : SakuraColors.textSecondary,
                ),
                const SizedBox(width: 8),
                Text(
                  '标记为「${st.label}」',
                  style: TextStyle(
                    color: st == follow.status ? SakuraColors.pink : SakuraColors.textPrimary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        const PopupMenuDivider(height: 8),
        const PopupMenuItem<String>(
          value: '__remove__',
          height: 34,
          child: Row(
            children: [
              Icon(Icons.heart_broken_outlined, size: 15, color: SakuraColors.textSecondary),
              SizedBox(width: 8),
              Text('取消追番', style: TextStyle(color: SakuraColors.textSecondary, fontSize: 12)),
            ],
          ),
        ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: SakuraColors.pinkSoft,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: SakuraColors.pink, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_rounded, color: SakuraColors.pink, size: 15),
            const SizedBox(width: 3),
            Text(
              '已追番 · ${follow.status.label}',
              style: const TextStyle(color: SakuraColors.pink, fontSize: 12, fontWeight: FontWeight.bold),
            ),
            const Icon(Icons.arrow_drop_down, color: SakuraColors.pink, size: 16),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isFullscreen && !_isTheaterMode && !_isPlayerLocked,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (_isPlayerLocked) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                const SnackBar(
                  content: Text('屏幕已锁定，请先点击左侧锁图标解锁'),
                  duration: Duration(milliseconds: 1400),
                ),
              );
          } else if (_isFullscreen) {
            setState(() => _isFullscreen = false);
          } else if (_isTheaterMode) {
            setState(() => _isTheaterMode = false);
          }
        }
      },
      child: Scaffold(
        backgroundColor: SakuraColors.bg,
        body: LayoutBuilder(
          builder: (_, box) {
            if (_isFullscreen || _isTheaterMode) {
              return SizedBox.expand(child: _buildPlayerWidget());
            }
            // Windows 桌面端 / 平板横屏：左右分栏（左宽幅播放器 + 右 360px 详情选集栏）
            final wideDesktop = box.maxWidth >= 960;
            if (wideDesktop) {
              return Row(
                children: [
                  Expanded(child: _buildPlayerWidget()),
                  Container(
                    width: 368,
                    decoration: const BoxDecoration(
                      color: SakuraColors.surface,
                      border: Border(left: BorderSide(color: SakuraColors.divider)),
                    ),
                    child: _buildDetailPanel(isDesktopSplit: true),
                  ),
                ],
              );
            }
            // Android / iOS 移动端竖屏：SafeArea 避开刘海与灵动岛，上 16:9 播放器 + 下详情选集
            return SafeArea(
              child: Column(
                children: [
                  AspectRatio(aspectRatio: 16 / 9, child: _buildPlayerWidget()),
                  Expanded(child: _buildDetailPanel(isDesktopSplit: false)),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
