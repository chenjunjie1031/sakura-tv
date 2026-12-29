import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../models/models.dart';
import '../services/anime4k_shaders.dart';
import '../services/local_hls_proxy.dart';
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

  const PlayerDetailPage({
    super.key,
    required this.vodId,
    required this.categoryId,
    this.initialEpisodeId = 0,
  });

  @override
  State<PlayerDetailPage> createState() => _PlayerDetailPageState();
}

class _PlayerDetailPageState extends State<PlayerDetailPage> {
  final _repo = YhdmtvRepository.instance;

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
  bool _isFullscreen = false;

  // Windows/Android 默认开启 60 帧平滑插帧 + 轻量 Anime4K；
  // iOS 默认走 VideoToolbox 原生硬解直通，规避 OpenGL ES 着色器与精简 libmpv 滤镜兼容问题
  late bool _interpolationEnabled;
  InterpolationMode _interpolationMode = InterpolationMode.oversample;
  late Anime4kMode _anime4kMode;
  double _sourceFps = 0.0;

  // 代际号、看门狗、初始化屏障、直连兜底与首帧精准续播位置
  int _loadGen = 0;
  bool _currentFileReady = false;
  bool _currentSourceUsingProxy = true;
  String _lastMpvError = '';
  Duration? _pendingResumePos;
  Timer? _loadWatchdog;
  late final Future<void> _playerInitFuture;

  @override
  void initState() {
    super.initState();
    _currentEpisodeId = widget.initialEpisodeId;
    _interpolationEnabled = !Platform.isIOS;
    _anime4kMode = Platform.isIOS ? Anime4kMode.off : Anime4kMode.fastA;
    _player = Player(
      configuration: PlayerConfiguration(
        bufferSize: Platform.isIOS ? 32 * 1024 * 1024 : 48 * 1024 * 1024,
      ),
    );
    _videoController = VideoController(_player);

    _playerInitFuture = _initPlayerConfigAndListeners();
    _reloadAll();
  }

  Future<void> _initPlayerConfigAndListeners() async {
    // 等待 NativeVideoController（尤其是 iOS TextureHW EAGLContext）完全注册后再配置与喂流
    try {
      await _videoController.platform.future.timeout(const Duration(seconds: 6));
    } catch (_) {}

    if (!Platform.isIOS) {
      await Anime4kShaders.ensureExtracted();
    }
    await applyMpvEnhancements(
      _player,
      interpolationEnabled: _interpolationEnabled,
      interpolationMode: _interpolationMode,
      anime4kMode: _anime4kMode,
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

    _subs.add(_player.stream.playing.listen((playing) {
      if (playing && mounted) {
        _loadWatchdog?.cancel();
        _currentFileReady = true;
        if (_playStatusMsg.isNotEmpty || _playFailedBanner != null) {
          setState(() {
            _playStatusMsg = '';
            _playFailedBanner = null;
          });
        }
      }
    }));

    _subs.add(_player.stream.duration.listen((dur) {
      if (dur.inMilliseconds > 0 && mounted) {
        _loadWatchdog?.cancel();
        _currentFileReady = true;
        final resume = _pendingResumePos;
        if (resume != null && resume.inSeconds > 1) {
          _pendingResumePos = null;
          final clamped = resume < dur ? resume : Duration.zero;
          if (clamped > Duration.zero) {
            _player.seek(clamped);
          }
        }
        if (_playStatusMsg.isNotEmpty || _playFailedBanner != null) {
          setState(() {
            _playStatusMsg = '';
            _playFailedBanner = null;
          });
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

    // 仅针对真正的断流/打不开错误触发切源，忽略 vd 硬解降级、ad 重采样、可选滤镜等非致命日志
    _subs.add(_player.stream.error.listen((err) {
      if (!mounted || err.isEmpty) return;
      _lastMpvError = err;
      if (_currentFileReady) return;
      final lower = err.toLowerCase();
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
    _loadWatchdog?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    LocalHlsProxy.instance.clearPrefetch();
    _player.dispose();
    super.dispose();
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
    _loadEpisode(widget.initialEpisodeId);
  }

  Future<void> _loadDetail() async {
    setState(() {
      _detailLoading = true;
      _detailError = null;
    });
    try {
      final d = await _repo.getDetail(widget.vodId, widget.categoryId);
      if (!mounted) return;
      setState(() {
        _detail = d;
        _detailLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _detailError = e.toString();
        _detailLoading = false;
      });
    }
  }

  Future<void> _loadEpisode(int epId) async {
    final gen = ++_loadGen;
    _loadWatchdog?.cancel();
    setState(() {
      _playLoading = true;
      _playFailedBanner = null;
      _currentEpisodeId = epId;
      _playStatusMsg = '正在解析播放源...';
    });
    try {
      final resolved = await _repo.resolvePlaySources(widget.vodId, widget.categoryId, episodeId: epId);
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _playState = resolved;
        _currentEpisodeId = resolved.episodeId;
        _playLoading = false;
      });
      if (resolved.sources.isEmpty) {
        setState(() {
          _playFailedBanner = '该集暂无可用播放线路';
          _playStatusMsg = '';
        });
      } else {
        await _playSourceAt(resolved, 0, preservePosition: false);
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
    _pendingResumePos = preservePosition ? _player.state.position : null;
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
        playUrl = await LocalHlsProxy.instance.wrapUrl(src.url);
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

  void _openAnotherAnime(int vid, int cid) {
    _player.pause();
    Navigator.of(context).push(
      adaptivePageRoute(PlayerDetailPage(vodId: vid, categoryId: cid)),
    );
  }

  Widget _buildPlayerWidget() {
    return BiliMediaKitPlayer(
      player: _player,
      videoController: _videoController,
      title: _detail?.title ?? '',
      episodeName: _playState?.episodeName ?? '',
      statusText: _playStatusMsg,
      isLoading: _playLoading,
      isFullscreen: _isFullscreen,
      episodes: _activeLineEpisodes,
      currentEpisodeId: _currentEpisodeId,
      sources: _playState?.sources ?? const [],
      currentSourceIdx: _currentSourceIdx,
      hasNextEpisode: (_nextEpisodeId ?? 0) > 0,
      interpolationEnabled: _interpolationEnabled,
      interpolationMode: _interpolationMode,
      anime4kMode: _anime4kMode,
      sourceFps: _sourceFps,
      onToggleFullscreen: () => setState(() => _isFullscreen = !_isFullscreen),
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
      onReload: () => _loadEpisode(_currentEpisodeId),
      onChangeInterpolation: (enabled, mode) {
        setState(() {
          _interpolationEnabled = enabled;
          _interpolationMode = mode;
        });
        applyMpvEnhancements(
          _player,
          interpolationEnabled: enabled,
          interpolationMode: mode,
          anime4kMode: _anime4kMode,
        );
      },
      onChangeAnime4k: (mode) {
        setState(() => _anime4kMode = mode);
        applyMpvEnhancements(
          _player,
          interpolationEnabled: _interpolationEnabled,
          interpolationMode: _interpolationMode,
          anime4kMode: mode,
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

    return ListView(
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

        // 标题与标签
        Text(d.title, style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final label in [
              d.categoryName,
              d.year,
              d.region,
              d.statusNote,
              if (d.doubanScore.isNotEmpty) '豆瓣 ${d.doubanScore}',
            ].where((e) => e.isNotEmpty))
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(color: SakuraColors.cardBg, borderRadius: BorderRadius.circular(4)),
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
            ],
          ),
          const SizedBox(height: 8),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: isDesktopSplit ? 3 : 4,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              childAspectRatio: 2.35,
            ),
            itemCount: eps.length,
            itemBuilder: (_, i) {
              final ep = eps[i];
              final playing = ep.episodeId == _currentEpisodeId;
              return MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () => _loadEpisode(ep.episodeId),
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: playing ? SakuraColors.pinkSoft : SakuraColors.cardBg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: playing ? SakuraColors.pink : Colors.transparent),
                    ),
                    child: Text(
                      ep.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: playing ? SakuraColors.pink : SakuraColors.textPrimary,
                        fontSize: 12,
                        fontWeight: playing ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                  ),
                ),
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
              itemCount: d.related.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, i) {
                final rel = d.related[i];
                return SizedBox(
                  width: 108,
                  child: AnimePosterCard(
                    item: rel,
                    onTap: () => _openAnotherAnime(rel.id, rel.categoryId),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isFullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isFullscreen) {
          setState(() => _isFullscreen = false);
        }
      },
      child: Scaffold(
        backgroundColor: SakuraColors.bg,
        body: LayoutBuilder(
          builder: (_, box) {
            if (_isFullscreen) {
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
