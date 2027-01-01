import 'dart:async';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../models/models.dart';
import '../services/anime4k_shaders.dart';
import '../services/desktop_window_bridge.dart';
import '../services/local_hls_proxy.dart';
import '../services/mobile_device_bridge.dart';
import 'player_shortcut_controller.dart';
import 'sakura_widgets.dart';

enum _PanelMode { none, episodes, speed, sources, enhance }

enum _DragMode { none, seek, brightness, volume }

enum _DoubleTapZone { none, left, right }

const List<double> _speedOptions = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
const List<int> _doubleTapStepOptions = [5, 10, 15, 30];

class _ProgressSnapshot {
  final Duration position;
  final Duration duration;
  final Duration buffered;
  final bool isScrubbing;
  final Duration scrubPos;

  const _ProgressSnapshot({
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.buffered = Duration.zero,
    this.isScrubbing = false,
    this.scrubPos = Duration.zero,
  });

  _ProgressSnapshot copyWith({
    Duration? position,
    Duration? duration,
    Duration? buffered,
    bool? isScrubbing,
    Duration? scrubPos,
  }) {
    return _ProgressSnapshot(
      position: position ?? this.position,
      duration: duration ?? this.duration,
      buffered: buffered ?? this.buffered,
      isScrubbing: isScrubbing ?? this.isScrubbing,
      scrubPos: scrubPos ?? this.scrubPos,
    );
  }
}

String _formatDur(Duration d) {
  final total = d.inSeconds.clamp(0, 86400 * 10);
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final mm = m.toString().padLeft(2, '0');
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}

/// 手绘 B 站 / YouTube 风格纤细进度条（带缓冲条、悬停变粗与悬停时间预览气泡）
class BiliSeekBar extends StatefulWidget {
  final double progress;
  final double buffered;
  final Duration duration;
  final bool isScrubbing;
  final ValueChanged<double> onScrubUpdate;
  final VoidCallback onScrubEnd;
  final VoidCallback? onScrubCancel;

  const BiliSeekBar({
    super.key,
    required this.progress,
    required this.buffered,
    required this.duration,
    required this.isScrubbing,
    required this.onScrubUpdate,
    required this.onScrubEnd,
    this.onScrubCancel,
  });

  @override
  State<BiliSeekBar> createState() => _BiliSeekBarState();
}

class _BiliSeekBarState extends State<BiliSeekBar> {
  double _width = 1.0;
  double? _hoverFrac;

  void _emit(double dx) {
    widget.onScrubUpdate((dx / _width).clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, box) {
        _width = box.maxWidth <= 0 ? 1.0 : box.maxWidth;
        final hoverFrac = isDesktopPlatform ? _hoverFrac : null;
        final showTooltip = hoverFrac != null && !widget.isScrubbing && widget.duration.inMilliseconds > 0;
        final hoverDur = showTooltip
            ? Duration(milliseconds: (hoverFrac * widget.duration.inMilliseconds).round())
            : Duration.zero;
        final bubbleLeft = showTooltip ? (hoverFrac * _width - 26).clamp(0.0, (_width - 52).clamp(0.0, _width)) : 0.0;

        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onHover: (e) {
            final next = (e.localPosition.dx / _width).clamp(0.0, 1.0);
            if (_hoverFrac == null || (next - _hoverFrac!).abs() > 0.004) {
              setState(() => _hoverFrac = next);
            }
          },
          onExit: (_) {
            if (_hoverFrac != null) setState(() => _hoverFrac = null);
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) {
              _emit(d.localPosition.dx);
              widget.onScrubEnd();
            },
            onHorizontalDragStart: (d) => _emit(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => _emit(d.localPosition.dx),
            onHorizontalDragEnd: (_) => widget.onScrubEnd(),
            onHorizontalDragCancel: () {
              if (widget.onScrubCancel != null) {
                widget.onScrubCancel!.call();
              } else {
                widget.onScrubEnd();
              }
            },
            child: SizedBox(
              height: isDesktopPlatform ? 26 : 34,
              width: double.infinity,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _SeekBarPainter(
                        progress: widget.progress.clamp(0.0, 1.0),
                        buffered: widget.buffered.clamp(0.0, 1.0),
                        hoverFrac: hoverFrac,
                        isScrubbing: widget.isScrubbing,
                      ),
                    ),
                  ),
                  if (showTooltip)
                    Positioned(
                      left: bubbleLeft,
                      top: -26,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xE6111420),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: const Color(0x33FFFFFF), width: 0.7),
                          ),
                          child: Text(
                            _formatDur(hoverDur),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SeekBarPainter extends CustomPainter {
  final double progress;
  final double buffered;
  final double? hoverFrac;
  final bool isScrubbing;

  const _SeekBarPainter({
    required this.progress,
    required this.buffered,
    required this.hoverFrac,
    required this.isScrubbing,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final isHovering = hoverFrac != null;
    final trackH = isScrubbing ? 4.8 : (isHovering ? 4.2 : 3.0);
    final cy = size.height / 2.0;
    final radius = isScrubbing ? 7.5 : (isHovering ? 6.5 : 5.0);
    final usable = (size.width - radius * 2).clamp(1.0, double.infinity);
    final sx = radius;
    final rRectRadius = Radius.circular(trackH / 2);

    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(sx, cy - trackH / 2, usable, trackH), rRectRadius),
      Paint()..color = const Color(0x4DFFFFFF),
    );
    if (buffered > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(sx, cy - trackH / 2, usable * buffered, trackH), rRectRadius),
        Paint()..color = const Color(0x88FFFFFF),
      );
    }
    if (hoverFrac != null && !isScrubbing) {
      final hx = sx + usable * hoverFrac!;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(sx, cy - trackH / 2, (hx - sx).clamp(0.0, usable), trackH),
          rRectRadius,
        ),
        Paint()..color = const Color(0x38FFFFFF),
      );
    }
    final activeW = usable * progress;
    if (activeW > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(sx, cy - trackH / 2, activeW, trackH), rRectRadius),
        Paint()..color = SakuraColors.pink,
      );
    }
    final cx = sx + activeW;
    if (isScrubbing || isHovering) {
      canvas.drawCircle(Offset(cx, cy), radius + 4, Paint()..color = const Color(0x4DFF5C8D));
    }
    canvas.drawCircle(Offset(cx, cy), radius, Paint()..color = Colors.white);
    canvas.drawCircle(Offset(cx, cy), radius - 1.8, Paint()..color = SakuraColors.pink);
  }

  @override
  bool shouldRepaint(covariant _SeekBarPainter old) =>
      old.progress != progress ||
      old.buffered != buffered ||
      old.hoverFrac != hoverFrac ||
      old.isScrubbing != isScrubbing;
}

/// 跨三端（Android / iOS / Windows）高性能 B 站风格 media_kit (libmpv) 播放器：
/// - 进度条与时间采用 ValueNotifier 局部刷新 + Video RepaintBoundary，控制栏隐藏时零 UI 重建
/// - 双击左侧快退 / 双击右侧快进（支持 5/10/15/30s 自定义步长与 950ms 连击累加 + 弧形涟漪反馈）
/// - 双击中间：移动端播放/暂停（带中心图标反馈）、Windows 切换全屏
/// - 移动端：单击显隐、长按 2.0x 倍速、左右滑精细 Seek、左滑亮度、右滑音量、锁屏、沉浸横屏
/// - Windows：鼠标移动显控、滚轮调音量、键盘快捷键（Space / ← / → / ↑ / ↓ / F / Esc / N）
class BiliMediaKitPlayer extends StatefulWidget {
  final Player player;
  final VideoController videoController;
  final String title;
  final String episodeName;
  final String statusText;
  final bool isLoading;
  final bool isFullscreen;
  final bool isTheaterMode;
  final List<EpisodeItem> episodes;
  final int currentEpisodeId;
  final List<PlayStreamSource> sources;
  final int currentSourceIdx;
  final bool hasNextEpisode;
  final bool interpolationEnabled;
  final InterpolationMode interpolationMode;
  final Anime4kMode anime4kMode;
  final double sourceFps;
  final bool isFollowed;
  final String? resumeBannerText;
  final int doubleTapStepSec;
  final bool allowBackgroundAudio;
  final VoidCallback onToggleFullscreen;
  final VoidCallback? onToggleTheaterMode;
  final VoidCallback onBack;
  final ValueChanged<int> onSelectEpisode;
  final VoidCallback onNextEpisode;
  final ValueChanged<int> onSelectSource;
  final VoidCallback onReload;
  final VoidCallback? onToggleFollow;
  final VoidCallback? onRestartFromBeginning;
  final VoidCallback? onDismissResumeBanner;
  final void Function(bool enabled, InterpolationMode mode) onChangeInterpolation;
  final ValueChanged<Anime4kMode> onChangeAnime4k;
  final ValueChanged<int>? onChangeDoubleTapStep;
  final ValueChanged<bool>? onChangeAllowBackgroundAudio;
  final ValueChanged<bool>? onLockChanged;
  final bool Function()? isSessionOwner;

  const BiliMediaKitPlayer({
    super.key,
    required this.player,
    required this.videoController,
    required this.title,
    required this.episodeName,
    required this.statusText,
    required this.isLoading,
    required this.isFullscreen,
    this.isTheaterMode = false,
    required this.episodes,
    required this.currentEpisodeId,
    required this.sources,
    required this.currentSourceIdx,
    required this.hasNextEpisode,
    required this.interpolationEnabled,
    required this.interpolationMode,
    required this.anime4kMode,
    required this.sourceFps,
    this.isFollowed = false,
    this.resumeBannerText,
    this.doubleTapStepSec = 5,
    this.allowBackgroundAudio = false,
    required this.onToggleFullscreen,
    this.onToggleTheaterMode,
    required this.onBack,
    required this.onSelectEpisode,
    required this.onNextEpisode,
    required this.onSelectSource,
    required this.onReload,
    this.onToggleFollow,
    this.onRestartFromBeginning,
    this.onDismissResumeBanner,
    required this.onChangeInterpolation,
    required this.onChangeAnime4k,
    this.onChangeDoubleTapStep,
    this.onChangeAllowBackgroundAudio,
    this.onLockChanged,
    this.isSessionOwner,
  });

  @override
  State<BiliMediaKitPlayer> createState() => _BiliMediaKitPlayerState();
}

class _BiliMediaKitPlayerState extends State<BiliMediaKitPlayer> with WidgetsBindingObserver {
  final FocusNode _focusNode = FocusNode();
  VoidCallback? _activeSheetRefresh;

  // 高频进度数据独立 ValueNotifier，避免每秒触发数十次整树 setState
  late final ValueNotifier<_ProgressSnapshot> _progressNotifier;
  int _lastPositionEmitMs = 0;
  int _lastBufferEmitMs = 0;
  int _lastHoverShowMs = 0;
  Offset _lastHoverPos = Offset.zero;

  bool _controlsVisible = true;
  bool _isLocked = false;
  _PanelMode _panel = _PanelMode.none;
  Timer? _hideTimer;

  bool _isPlaying = false;
  bool _isBuffering = true;
  bool _appliedSystemFullscreen = false;
  double _speed = 1.0;
  late final VolumeMemoryState _volState;
  int _resizeIdx = 0; // 0: 适应 1: 铺满 2: 拉伸
  bool _volumePopoverOpen = false;
  Timer? _volumeHudTimer;
  String? _toastText;
  Timer? _toastTimer;
  late final HoldForward2xController _hold2xController;

  // 双击左右 / A·D·方向键快进快退与连击累加状态（默认 5 秒，对标 B 站 / YouTube，可持久化）
  late int _doubleTapStepSec;
  double _lastTapDx = 0;
  double _lastDoubleTapDx = 0;
  _DoubleTapZone _doubleTapZone = _DoubleTapZone.none;
  int _doubleTapAccumSec = 0;
  Duration? _doubleTapPendingTarget;
  Timer? _doubleTapFeedbackTimer;
  Timer? _seekCommitTimer;
  final SeekGuardState _seekGuard = SeekGuardState();
  bool _shadersSuspendedForHighRate = false;

  // 双击中间播放/暂停瞬时反馈图标
  IconData? _centerTapIcon;
  Timer? _centerIconTimer;

  bool _isLongPress2x = false;
  _DragMode _dragMode = _DragMode.none;
  bool _panIgnoredEdge = false;
  double _dragStartX = 0;
  double _dragDx = 0;
  double _dragDy = 0;
  Duration _dragStartPos = Duration.zero;
  Duration _dragSeekTarget = Duration.zero;
  Duration _dragSeekDelta = Duration.zero;
  double _dragStartVol = 100.0;
  double _dragStartBrightness = 0.5;
  double _hudPercent = 0.5;
  double _hardwareBrightness = 0.5;
  bool _brightnessModified = false;
  double? _androidSystemVol;
  String _clockText = '';
  Timer? _clockTimer;

  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _doubleTapStepSec = widget.doubleTapStepSec;
    final st = widget.player.state;
    _isPlaying = st.playing;
    _isBuffering = st.buffering;
    _speed = st.rate > 0 ? st.rate : 1.0;
    _shadersSuspendedForHighRate = shouldSuspendHeavyShadersForRate(_speed);
    _volState = VolumeMemoryState(initialVolume: st.volume);
    if (!isDesktopPlatform) {
      _syncMobileHardwareMetrics();
    }
    _syncClockTimer();
    _hold2xController = HoldForward2xController(
      holdThreshold: const Duration(milliseconds: 260),
      onShortForward: () => _triggerRelativeSeek(_doubleTapStepSec),
      onEnterHold2x: () {
        if (!mounted) return;
        setState(() => _isLongPress2x = true);
        _applyPlaybackRate(2.0);
      },
      onExitHold2x: () {
        if (!mounted) return;
        setState(() => _isLongPress2x = false);
        _applyPlaybackRate(_speed);
      },
    );
    _progressNotifier = ValueNotifier(
      _ProgressSnapshot(
        position: st.position,
        duration: st.duration,
        buffered: st.buffer,
      ),
    );

    if (isDesktopPlatform) {
      HardwareKeyboard.instance.addHandler(_onHardwareKey);
    }
    if (widget.isFullscreen) {
      _applySystemFullscreen(true);
    }

    final s = widget.player.stream;
    _subs.addAll([
      s.playing.listen((v) {
        if (mounted && _isPlaying != v) {
          setState(() => _isPlaying = v);
        }
      }),
      s.buffering.listen((v) {
        if (mounted && _isBuffering != v) {
          setState(() => _isBuffering = v);
        }
      }),
      s.position.listen((v) {
        if (!mounted) return;
        final cur = _progressNotifier.value;
        if (cur.isScrubbing || _dragMode == _DragMode.seek) return;
        // 连续快进/快退防抖提交期间或刚 seek 后的保护窗口内，拦截 libmpv 旧帧时间戳防止进度条跳回原位
        if (_seekCommitTimer?.isActive == true || _seekGuard.shouldIgnoreStreamPosition(v)) {
          return;
        }
        // 非拖动时 180ms 节流，降低 UI 线程重绘频率同时保持进度条顺滑
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - _lastPositionEmitMs < 180 && (v - cur.position).inMilliseconds.abs() < 900) {
          return;
        }
        _lastPositionEmitMs = now;
        _progressNotifier.value = cur.copyWith(position: v);
      }),
      s.duration.listen((v) {
        if (!mounted) return;
        final cur = _progressNotifier.value;
        if (cur.duration != v) {
          _progressNotifier.value = cur.copyWith(duration: v);
        }
      }),
      s.buffer.listen((v) {
        if (!mounted) return;
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - _lastBufferEmitMs < 350) return;
        _lastBufferEmitMs = now;
        final cur = _progressNotifier.value;
        if ((v - cur.buffered).inMilliseconds.abs() >= 400) {
          _progressNotifier.value = cur.copyWith(buffered: v);
        }
      }),
      s.volume.listen((v) {
        if (mounted && (_volState.volume - v).abs() > 0.5) {
          setState(() => _volState.setVolume(v));
        }
      }),
      s.rate.listen((r) {
        if (!mounted || _isLongPress2x) return;
        if ((r - _speed).abs() > 0.01) {
          setState(() => _speed = r);
        }
        final nextSuspend = shouldSuspendHeavyShadersForRate(r);
        if (nextSuspend != _shadersSuspendedForHighRate) {
          _shadersSuspendedForHighRate = nextSuspend;
          LocalHlsProxy.instance.setHighSpeedMode(nextSuspend);
          unawaited(
            applyMpvEnhancements(
              widget.player,
              videoController: widget.videoController,
              interpolationEnabled: widget.interpolationEnabled,
              interpolationMode: widget.interpolationMode,
              anime4kMode: widget.anime4kMode,
              playbackRate: r,
            ),
          );
        }
      }),
    ]);
    _resetAutoHide();
  }

  @override
  void didUpdateWidget(covariant BiliMediaKitPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.doubleTapStepSec != widget.doubleTapStepSec) {
      _doubleTapStepSec = widget.doubleTapStepSec;
    }
    if (oldWidget.currentEpisodeId != widget.currentEpisodeId) {
      _seekCommitTimer?.cancel();
      _seekGuard.clear();
      _doubleTapPendingTarget = null;
      _doubleTapZone = _DoubleTapZone.none;
      _doubleTapAccumSec = 0;
    }
    if (oldWidget.isFullscreen != widget.isFullscreen) {
      _panel = _PanelMode.none;
      if (!widget.isFullscreen && _isLocked) {
        _isLocked = false;
        widget.onLockChanged?.call(false);
      }
      _applySystemFullscreen(widget.isFullscreen);
      _syncClockTimer();
    }
    if (_activeSheetRefresh != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _activeSheetRefresh?.call();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _hold2xController.cancel();
      if (_isLongPress2x) {
        if (mounted) {
          setState(() => _isLongPress2x = false);
        } else {
          _isLongPress2x = false;
        }
        _applyPlaybackRate(_speed);
      }
    }
  }

  Future<void> _syncMobileHardwareMetrics() async {
    final b = await MobileDeviceBridge.instance.getBrightness();
    final sv = await MobileDeviceBridge.instance.getSystemVolume();
    if (!mounted) return;
    _hardwareBrightness = b;
    if (sv != null) {
      _androidSystemVol = sv;
    }
  }

  String _formatNowClock() {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  void _syncClockTimer() {
    _clockTimer?.cancel();
    if (!isDesktopPlatform && widget.isFullscreen) {
      _clockText = _formatNowClock();
      _clockTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (!mounted) return;
        final next = _formatNowClock();
        if (next != _clockText) {
          setState(() => _clockText = next);
        }
      });
    } else {
      _clockText = '';
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _activeSheetRefresh = null;
    if (isDesktopPlatform) {
      HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    }
    _hold2xController.dispose();
    _hideTimer?.cancel();
    _doubleTapFeedbackTimer?.cancel();
    _seekCommitTimer?.cancel();
    _centerIconTimer?.cancel();
    _volumeHudTimer?.cancel();
    _toastTimer?.cancel();
    _clockTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    _progressNotifier.dispose();
    _focusNode.dispose();
    final isOwner = widget.isSessionOwner?.call() ?? true;
    if (isOwner) {
      if (_brightnessModified) {
        MobileDeviceBridge.instance.resetBrightness();
      }
      if (_appliedSystemFullscreen) {
        _applySystemFullscreen(false);
      }
    }
    super.dispose();
  }

  Future<void> _applySystemFullscreen(bool full) async {
    if (!full && !_appliedSystemFullscreen) return;
    _appliedSystemFullscreen = full;
    if (Platform.isWindows) {
      await DesktopWindowBridge.instance.setNativeFullscreen(full);
    } else if (Platform.isAndroid || Platform.isIOS) {
      if (full) {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
        await MobileDeviceBridge.instance.setOrientation(MobileOrientationMode.landscape);
      } else {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        SystemChrome.setSystemUIOverlayStyle(
          const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarIconBrightness: Brightness.light,
          ),
        );
        final isTablet = mounted && MediaQuery.sizeOf(context).shortestSide >= 600;
        await MobileDeviceBridge.instance.setOrientation(
          isTablet ? MobileOrientationMode.auto : MobileOrientationMode.portrait,
        );
      }
    }
  }

  void _resetAutoHide() {
    _hideTimer?.cancel();
    if (!_controlsVisible) return;
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted &&
          _isPlaying &&
          _panel == _PanelMode.none &&
          !_volumePopoverOpen &&
          !_progressNotifier.value.isScrubbing) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _showControls() {
    if (!_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
    _resetAutoHide();
  }

  /// 统一提交跳转并开启旧时间戳回弹屏蔽保护窗口，同时通知本地代理提前预热目标时间点分片
  void _commitSeek(Duration target) {
    _seekGuard.markSeek(target);
    _progressNotifier.value = _progressNotifier.value.copyWith(position: target);
    LocalHlsProxy.instance.hintSeekPosition(target);
    widget.player.seek(target);
  }

  /// 统一设置播放倍速：
  /// 高倍速（>= 1.45x，含 1.5x / 2.0x 与长按 2.0x）自动暂避重负载 Anime4K CNN 着色器与 60 帧插帧，
  /// 切回常速（<= 1.25x）立即毫秒级热恢复，彻底解决三端（尤其 iOS）开 Anime4K 倍速卡顿问题。
  void _applyPlaybackRate(double rate) {
    final nextSuspend = shouldSuspendHeavyShadersForRate(rate);
    LocalHlsProxy.instance.setHighSpeedMode(nextSuspend);
    widget.player.setRate(rate);
    if (nextSuspend != _shadersSuspendedForHighRate) {
      _shadersSuspendedForHighRate = nextSuspend;
      unawaited(
        applyMpvEnhancements(
          widget.player,
          videoController: widget.videoController,
          interpolationEnabled: widget.interpolationEnabled,
          interpolationMode: widget.interpolationMode,
          anime4kMode: widget.anime4kMode,
          playbackRate: rate,
        ),
      );
    }
  }

  /// 执行相对快进/快退（支持 950ms 窗口内连击精准累加 + 160ms 防抖合并 seek，彻底消灭并发打断与回弹）
  void _triggerRelativeSeek(int deltaSec) {
    final snap = _progressNotifier.value;
    final zone = deltaSec < 0 ? _DoubleTapZone.left : _DoubleTapZone.right;
    final sameZone = _doubleTapZone == zone && _doubleTapPendingTarget != null;

    final basePos = sameZone
        ? _doubleTapPendingTarget!
        : (_seekGuard.pendingTarget ?? snap.position);
    final rawTarget = basePos + Duration(seconds: deltaSec);
    final maxDur = snap.duration;
    Duration clamped;
    if (rawTarget.isNegative) {
      clamped = Duration.zero;
    } else if (maxDur > Duration.zero && rawTarget > maxDur) {
      clamped = maxDur;
    } else {
      clamped = rawTarget;
    }

    _doubleTapPendingTarget = clamped;
    _seekGuard.markSeek(clamped);
    _progressNotifier.value = snap.copyWith(position: clamped);

    // 160ms 防抖合并多次连击为单次精准 seek，避免连点时 libmpv 队列互相打断取消回退
    _seekCommitTimer?.cancel();
    _seekCommitTimer = Timer(const Duration(milliseconds: 160), () {
      if (!mounted) return;
      final target = _doubleTapPendingTarget;
      if (target != null) {
        _seekGuard.markSeek(target);
        LocalHlsProxy.instance.hintSeekPosition(target);
        widget.player.seek(target);
      }
    });

    final nextAccum = sameZone ? (_doubleTapAccumSec + deltaSec.abs()) : deltaSec.abs();
    setState(() {
      _doubleTapZone = zone;
      _doubleTapAccumSec = nextAccum;
    });

    _doubleTapFeedbackTimer?.cancel();
    _doubleTapFeedbackTimer = Timer(const Duration(milliseconds: 950), () {
      if (mounted) {
        setState(() {
          _doubleTapZone = _DoubleTapZone.none;
          _doubleTapAccumSec = 0;
          _doubleTapPendingTarget = null;
        });
      }
    });
  }

  void _showCenterIconFeedback(IconData icon) {
    setState(() => _centerTapIcon = icon);
    _centerIconTimer?.cancel();
    _centerIconTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) setState(() => _centerTapIcon = null);
    });
  }

  BoxFit get _videoFit {
    switch (_resizeIdx) {
      case 1:
        return BoxFit.cover;
      case 2:
        return BoxFit.fill;
      default:
        return BoxFit.contain;
    }
  }

  String get _resizeLabel => switch (_resizeIdx) {
        1 => '铺满',
        2 => '拉伸',
        _ => '适应',
      };

  void _showToast(String msg) {
    if (!mounted) return;
    setState(() => _toastText = msg);
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _toastText = null);
    });
  }

  void _applyVolume(double v, {bool showHud = true}) {
    final next = _volState.setVolume(v);
    widget.player.setVolume(next);
    if (mounted) setState(() {});
    if (showHud) _showVolumeHud(next);
  }

  void _toggleMute({bool showHud = true}) {
    final next = _volState.toggleMute();
    widget.player.setVolume(next);
    if (mounted) setState(() {});
    if (showHud) _showVolumeHud(next);
  }

  void _stepSpeed(int direction) {
    var idx = _speedOptions.indexWhere((s) => (s - _speed).abs() < 0.02);
    if (idx < 0) idx = 2; // 1.0x
    final nextIdx = (idx + direction).clamp(0, _speedOptions.length - 1);
    final nextSpeed = _speedOptions[nextIdx];
    setState(() => _speed = nextSpeed);
    _applyPlaybackRate(nextSpeed);
    _showToast('播放倍速 ${nextSpeed}x');
  }

  /// 全局硬件键盘监听：即使刚点击过选集/追番等右侧控件，快捷键依旧 100% 灵敏生效
  bool _onHardwareKey(KeyEvent event) {
    if (!mounted) return false;
    // 若当前路由不在栈顶或焦点正位于文本输入框，交由系统处理
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    final focusedWidget = FocusManager.instance.primaryFocus?.context?.widget;
    if (focusedWidget is EditableText) return false;
    // 组合修饰键（Ctrl/Alt/Meta）不拦截
    final hw = HardwareKeyboard.instance;
    if (hw.isControlPressed || hw.isAltPressed || hw.isMetaPressed) return false;

    final key = event.logicalKey;
    final phys = event.physicalKey;

    bool isKey(LogicalKeyboardKey l, PhysicalKeyboardKey p) => key == l || phys == p;

    // D 键 / 右方向键 →：短按快进，长按 (>=260ms) 2.0x 倍速播放，松开即恢复原速
    final isD = isKey(LogicalKeyboardKey.keyD, PhysicalKeyboardKey.keyD);
    final isRight = isKey(LogicalKeyboardKey.arrowRight, PhysicalKeyboardKey.arrowRight);
    if (isD || isRight) {
      final token = isD ? PhysicalKeyboardKey.keyD : PhysicalKeyboardKey.arrowRight;
      if (event is KeyDownEvent) {
        _hold2xController.onKeyDown(token);
        return true;
      }
      if (event is KeyRepeatEvent) {
        return true;
      }
      if (event is KeyUpEvent) {
        _hold2xController.onKeyUp(token);
        return true;
      }
      return false;
    }

    if (event is! KeyDownEvent) return false;

    if (isKey(LogicalKeyboardKey.space, PhysicalKeyboardKey.space) ||
        isKey(LogicalKeyboardKey.keyK, PhysicalKeyboardKey.keyK)) {
      final willPlay = !_isPlaying;
      widget.player.playOrPause();
      _showCenterIconFeedback(willPlay ? Icons.play_arrow_rounded : Icons.pause_rounded);
      _showControls();
      return true;
    }
    if (isKey(LogicalKeyboardKey.keyA, PhysicalKeyboardKey.keyA) ||
        isKey(LogicalKeyboardKey.arrowLeft, PhysicalKeyboardKey.arrowLeft)) {
      _triggerRelativeSeek(-_doubleTapStepSec);
      return true;
    }
    if (isKey(LogicalKeyboardKey.arrowUp, PhysicalKeyboardKey.arrowUp)) {
      _applyVolume(_volState.volume + 5.0);
      return true;
    }
    if (isKey(LogicalKeyboardKey.arrowDown, PhysicalKeyboardKey.arrowDown)) {
      _applyVolume(_volState.volume - 5.0);
      return true;
    }
    if (isKey(LogicalKeyboardKey.keyM, PhysicalKeyboardKey.keyM)) {
      _toggleMute();
      return true;
    }
    if (isKey(LogicalKeyboardKey.keyF, PhysicalKeyboardKey.keyF)) {
      widget.onToggleFullscreen();
      return true;
    }
    if (isKey(LogicalKeyboardKey.keyT, PhysicalKeyboardKey.keyT) && widget.onToggleTheaterMode != null) {
      widget.onToggleTheaterMode!.call();
      return true;
    }
    if (isKey(LogicalKeyboardKey.escape, PhysicalKeyboardKey.escape)) {
      if (_panel != _PanelMode.none) {
        setState(() => _panel = _PanelMode.none);
        return true;
      }
      if (widget.isFullscreen) {
        widget.onToggleFullscreen();
        return true;
      }
      if (widget.isTheaterMode && widget.onToggleTheaterMode != null) {
        widget.onToggleTheaterMode!.call();
        return true;
      }
      return false;
    }
    if (isKey(LogicalKeyboardKey.keyN, PhysicalKeyboardKey.keyN) && widget.hasNextEpisode) {
      widget.onNextEpisode();
      return true;
    }
    if (isKey(LogicalKeyboardKey.bracketLeft, PhysicalKeyboardKey.bracketLeft)) {
      _stepSpeed(-1);
      return true;
    }
    if (isKey(LogicalKeyboardKey.bracketRight, PhysicalKeyboardKey.bracketRight)) {
      _stepSpeed(1);
      return true;
    }

    // YouTube 同款数字键 0~9 快速按百分比定位（0% ~ 90%）
    final digitIndex = _digitKeyToPercent(key, phys);
    if (digitIndex != null) {
      final dur = _progressNotifier.value.duration;
      if (dur.inMilliseconds > 0) {
        final target = Duration(milliseconds: (dur.inMilliseconds * (digitIndex / 10.0)).round());
        _commitSeek(target);
        _showToast('跳转至 ${digitIndex * 10}% (${_formatDur(target)})');
        return true;
      }
    }
    return false;
  }

  int? _digitKeyToPercent(LogicalKeyboardKey key, PhysicalKeyboardKey phys) {
    if (key == LogicalKeyboardKey.digit0 || key == LogicalKeyboardKey.numpad0 || phys == PhysicalKeyboardKey.digit0) return 0;
    if (key == LogicalKeyboardKey.digit1 || key == LogicalKeyboardKey.numpad1 || phys == PhysicalKeyboardKey.digit1) return 1;
    if (key == LogicalKeyboardKey.digit2 || key == LogicalKeyboardKey.numpad2 || phys == PhysicalKeyboardKey.digit2) return 2;
    if (key == LogicalKeyboardKey.digit3 || key == LogicalKeyboardKey.numpad3 || phys == PhysicalKeyboardKey.digit3) return 3;
    if (key == LogicalKeyboardKey.digit4 || key == LogicalKeyboardKey.numpad4 || phys == PhysicalKeyboardKey.digit4) return 4;
    if (key == LogicalKeyboardKey.digit5 || key == LogicalKeyboardKey.numpad5 || phys == PhysicalKeyboardKey.digit5) return 5;
    if (key == LogicalKeyboardKey.digit6 || key == LogicalKeyboardKey.numpad6 || phys == PhysicalKeyboardKey.digit6) return 6;
    if (key == LogicalKeyboardKey.digit7 || key == LogicalKeyboardKey.numpad7 || phys == PhysicalKeyboardKey.digit7) return 7;
    if (key == LogicalKeyboardKey.digit8 || key == LogicalKeyboardKey.numpad8 || phys == PhysicalKeyboardKey.digit8) return 8;
    if (key == LogicalKeyboardKey.digit9 || key == LogicalKeyboardKey.numpad9 || phys == PhysicalKeyboardKey.digit9) return 9;
    return null;
  }

  void _showVolumeHud(double vol) {
    setState(() {
      _dragMode = _DragMode.volume;
      _hudPercent = vol / 100.0;
    });
    _volumeHudTimer?.cancel();
    _volumeHudTimer = Timer(const Duration(milliseconds: 950), () {
      if (mounted && _dragMode == _DragMode.volume) {
        setState(() => _dragMode = _DragMode.none);
      }
    });
  }

  void _openPanel(_PanelMode mode) {
    _resetAutoHide();
    final useRightDrawer = widget.isFullscreen || isDesktopPlatform;
    if (useRightDrawer) {
      setState(() => _panel = mode);
    } else {
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: SakuraColors.surface,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        builder: (sheetCtx) => StatefulBuilder(
          builder: (_, setSheetState) {
            _activeSheetRefresh = () {
              if (sheetCtx.mounted) {
                setSheetState(() {});
              }
            };
            return SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
                child: _buildPanelContent(
                  mode: mode,
                  onClose: () => Navigator.of(sheetCtx).pop(),
                  onRefreshPanel: () {
                    if (sheetCtx.mounted) setSheetState(() {});
                  },
                ),
              ),
            );
          },
        ),
      ).whenComplete(() {
        _activeSheetRefresh = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final enhanceActive = widget.interpolationEnabled || widget.anime4kMode != Anime4kMode.off;
    final safePad = (!isDesktopPlatform && widget.isFullscreen)
        ? MediaQuery.paddingOf(context)
        : EdgeInsets.zero;

    return Focus(
      focusNode: _focusNode,
      autofocus: isDesktopPlatform,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth <= 0 ? 1.0 : constraints.maxWidth;
          final h = constraints.maxHeight <= 0 ? 1.0 : constraints.maxHeight;
          final isCompactMobile = !isDesktopPlatform && !widget.isFullscreen && w < 440;

          return MouseRegion(
            onHover: (event) {
              if (!isDesktopPlatform) return;
              // 高回报率鼠标节流防抖：移动 >= 4px 且距上次触发 >= 280ms 才刷新显控，避免每秒数百次重建 Timer
              if ((event.localPosition - _lastHoverPos).distanceSquared < 16) return;
              _lastHoverPos = event.localPosition;
              final now = DateTime.now().millisecondsSinceEpoch;
              if (_controlsVisible && now - _lastHoverShowMs < 280) return;
              _lastHoverShowMs = now;
              _showControls();
            },
            child: Container(
              color: Colors.black,
              child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // 1. media_kit libmpv 视频渲染层（RepaintBoundary 隔绝上层控制栏重绘）
                    RepaintBoundary(
                      child: Video(
                        controller: widget.videoController,
                        controls: NoVideoControls,
                        fit: _videoFit,
                        fill: Colors.black,
                      ),
                    ),

                    // 2. 全套三区双击 + B 站手势层（支持双击激活后同侧单击连击累加）
                    GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTapUp: (details) {
                        _lastTapDx = details.localPosition.dx;
                      },
                      onTap: () {
                        if (isDesktopPlatform) _focusNode.requestFocus();
                        if (_panel != _PanelMode.none) {
                          setState(() => _panel = _PanelMode.none);
                          return;
                        }
                        // 双击快进/快退激活窗口内，在同侧继续单击直接累加秒数（对标 YouTube / B 站连击体验）
                        if (!_isLocked && _doubleTapZone != _DoubleTapZone.none) {
                          final leftBound = w * 0.35;
                          final rightBound = w * 0.65;
                          if (_doubleTapZone == _DoubleTapZone.left && _lastTapDx < leftBound) {
                            if (!isDesktopPlatform) HapticFeedback.selectionClick();
                            _triggerRelativeSeek(-_doubleTapStepSec);
                            return;
                          }
                          if (_doubleTapZone == _DoubleTapZone.right && _lastTapDx > rightBound) {
                            if (!isDesktopPlatform) HapticFeedback.selectionClick();
                            _triggerRelativeSeek(_doubleTapStepSec);
                            return;
                          }
                        }
                        setState(() => _controlsVisible = !_controlsVisible);
                        if (_controlsVisible) _resetAutoHide();
                      },
                      onDoubleTapDown: (details) {
                        _lastDoubleTapDx = details.localPosition.dx;
                      },
                      onDoubleTap: () {
                        if (_isLocked) return;
                        if (isDesktopPlatform) _focusNode.requestFocus();
                        final leftBound = w * 0.35;
                        final rightBound = w * 0.65;
                        if (_lastDoubleTapDx < leftBound) {
                          // 双击左侧 1/3：快退（支持连击累加）
                          if (!isDesktopPlatform) HapticFeedback.selectionClick();
                          _triggerRelativeSeek(-_doubleTapStepSec);
                        } else if (_lastDoubleTapDx > rightBound) {
                          // 双击右侧 1/3：快进（支持连击累加）
                          if (!isDesktopPlatform) HapticFeedback.selectionClick();
                          _triggerRelativeSeek(_doubleTapStepSec);
                        } else {
                          // 双击中间 1/3：桌面切换全屏，移动端播放/暂停
                          if (isDesktopPlatform) {
                            widget.onToggleFullscreen();
                          } else {
                            HapticFeedback.lightImpact();
                            final willPlay = !_isPlaying;
                            widget.player.playOrPause();
                            _showCenterIconFeedback(
                              willPlay ? Icons.play_arrow_rounded : Icons.pause_rounded,
                            );
                          }
                        }
                      },
                      onLongPressStart: (_) {
                        // 桌面端鼠标长按不触发 2.0x，避免拖动/选中误触导致倍速锁死
                        if (isDesktopPlatform || _isLocked || !_isPlaying) return;
                        HapticFeedback.lightImpact();
                        setState(() => _isLongPress2x = true);
                        _applyPlaybackRate(2.0);
                      },
                      onLongPressEnd: (_) {
                        if (!_isLongPress2x) return;
                        setState(() => _isLongPress2x = false);
                        _applyPlaybackRate(_speed);
                      },
                      onLongPressCancel: () {
                        if (!_isLongPress2x) return;
                        setState(() => _isLongPress2x = false);
                        _applyPlaybackRate(_speed);
                      },
                      onPanStart: (d) {
                        if (_isLocked || _panel != _PanelMode.none || isDesktopPlatform) return;
                        // 全面屏左右 20dp 边缘保留给系统侧滑返回手势，避免手势冲突
                        final dx = d.localPosition.dx;
                        if (dx < 20.0 || dx > w - 20.0) {
                          _panIgnoredEdge = true;
                          return;
                        }
                        _panIgnoredEdge = false;
                        _dragStartX = dx;
                        _dragDx = 0;
                        _dragDy = 0;
                        _dragMode = _DragMode.none;
                        _dragStartPos = _progressNotifier.value.position;
                        _dragStartBrightness = _hardwareBrightness;
                        _dragStartVol = Platform.isAndroid && _androidSystemVol != null
                            ? (_androidSystemVol! * 100.0)
                            : _volState.volume;
                        _syncMobileHardwareMetrics();
                      },
                      onPanUpdate: (d) {
                        if (_panIgnoredEdge || _isLocked || _panel != _PanelMode.none || isDesktopPlatform) return;
                        _dragDx += d.delta.dx;
                        _dragDy += d.delta.dy;
                        if (_dragMode == _DragMode.none) {
                          if (_dragDx.abs() > 14 || _dragDy.abs() > 14) {
                            if (_dragDx.abs() > _dragDy.abs()) {
                              _dragMode = _DragMode.seek;
                            } else if (_dragStartX < w / 2) {
                              _dragMode = _DragMode.brightness;
                            } else {
                              _dragMode = _DragMode.volume;
                            }
                          }
                        }
                        if (_dragMode == _DragMode.seek) {
                          final deltaMs = ((_dragDx / w) * 90000).round();
                          final maxMs = _progressNotifier.value.duration.inMilliseconds.clamp(1, 86400 * 10000);
                          final targetMs = (_dragStartPos.inMilliseconds + deltaMs).clamp(0, maxMs);
                          setState(() {
                            _dragSeekTarget = Duration(milliseconds: targetMs);
                            _dragSeekDelta = _dragSeekTarget - _dragStartPos;
                          });
                        } else if (_dragMode == _DragMode.brightness) {
                          final next = (_dragStartBrightness - _dragDy / (h * 0.72)).clamp(0.01, 1.0);
                          _hardwareBrightness = next;
                          _brightnessModified = true;
                          MobileDeviceBridge.instance.setBrightness(next);
                          setState(() => _hudPercent = next);
                        } else if (_dragMode == _DragMode.volume) {
                          final next = (_dragStartVol - (_dragDy / (h * 0.72)) * 100.0).clamp(0.0, 100.0);
                          if (Platform.isAndroid) {
                            _androidSystemVol = next / 100.0;
                            MobileDeviceBridge.instance.setSystemVolume(_androidSystemVol!);
                            if (_volState.volume < 99.0) {
                              _volState.setVolume(100.0);
                              widget.player.setVolume(100.0);
                            }
                          } else {
                            _volState.setVolume(next);
                            widget.player.setVolume(next);
                          }
                          setState(() => _hudPercent = next / 100.0);
                        }
                      },
                      onPanEnd: (_) {
                        _panIgnoredEdge = false;
                        if (_dragMode == _DragMode.seek) {
                          _commitSeek(_dragSeekTarget);
                        }
                        if (_dragMode != _DragMode.none) {
                          setState(() => _dragMode = _DragMode.none);
                        }
                      },
                      onPanCancel: () {
                        _panIgnoredEdge = false;
                        if (_dragMode != _DragMode.none) {
                          setState(() => _dragMode = _DragMode.none);
                        }
                      },
                    ),

                    // 2.5 双击左/右弧形光晕涟漪快退/快进反馈
                    if (_doubleTapZone != _DoubleTapZone.none)
                      _buildDoubleTapSeekOverlay(w),

                    // 2.8 双击中间播放/暂停瞬时圆章反馈
                    if (_centerTapIcon != null)
                      IgnorePointer(
                        child: Center(
                          child: Container(
                            width: 56,
                            height: 56,
                            decoration: const BoxDecoration(
                              color: Color(0x99000000),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(_centerTapIcon, color: Colors.white, size: 32),
                          ),
                        ),
                      ),

                    // 3. 长按 D / → / 移动端长按 2.0x 倍速胶囊
                    if (_isLongPress2x)
                      Positioned(
                        top: 20,
                        left: 0,
                        right: 0,
                        child: IgnorePointer(
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xCC111420),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: const Color(0x88FF5C8D), width: 1),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.fast_forward_rounded, color: SakuraColors.pink, size: 17),
                                  SizedBox(width: 5),
                                  Text('2.0x 倍速播放中', style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                    // 3.5 快捷键轻提示（倍速档位 / 百分比跳转等）
                    if (_toastText != null && !_isLongPress2x)
                      Positioned(
                        top: 20,
                        left: 0,
                        right: 0,
                        child: IgnorePointer(
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xCC111420),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: const Color(0x33FFFFFF), width: 0.8),
                              ),
                              child: Text(
                                _toastText!,
                                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ),
                      ),

                    // 4. 手势/拖动 HUD（仅监听进度条拖动或手势拖动）
                    ValueListenableBuilder<_ProgressSnapshot>(
                      valueListenable: _progressNotifier,
                      builder: (_, snap, __) {
                        if (_dragMode == _DragMode.none && !snap.isScrubbing) {
                          return const SizedBox.shrink();
                        }
                        return IgnorePointer(
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                              decoration: BoxDecoration(
                                color: const Color(0xCC12141C),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: _buildHud(snap),
                            ),
                          ),
                        );
                      },
                    ),

                    // 5. 律动波浪缓冲提示 + 底部流动光条（零转圈）
                    if ((widget.isLoading || _isBuffering) &&
                        _dragMode == _DragMode.none &&
                        !_progressNotifier.value.isScrubbing &&
                        _doubleTapZone == _DoubleTapZone.none) ...[
                      const Positioned(left: 0, right: 0, bottom: 0, child: SakuraFlowBar()),
                      IgnorePointer(
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xA811131B),
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SakuraPulseWave(),
                                const SizedBox(width: 10),
                                Text(
                                  widget.statusText.isNotEmpty ? widget.statusText : '正在缓冲...',
                                  style: const TextStyle(color: Color(0xFFF0F2F7), fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],

                    // 6. 移动端全屏防误触锁屏按钮（避让刘海/灵动岛安全区）
                    if (!isDesktopPlatform && widget.isFullscreen && _controlsVisible && _panel == _PanelMode.none)
                      Positioned(
                        left: 16 + safePad.left,
                        top: 0,
                        bottom: 0,
                        child: Center(
                          child: IconButton(
                            onPressed: () {
                              HapticFeedback.lightImpact();
                              final nextLock = !_isLocked;
                              setState(() => _isLocked = nextLock);
                              widget.onLockChanged?.call(nextLock);
                              _showToast(nextLock ? '屏幕已锁定' : '已解除锁屏');
                              _resetAutoHide();
                            },
                            style: IconButton.styleFrom(
                              backgroundColor: const Color(0x99000000),
                              minimumSize: const Size(42, 42),
                            ),
                            icon: Icon(
                              _isLocked ? Icons.lock : Icons.lock_open,
                              color: _isLocked ? SakuraColors.pink : Colors.white,
                              size: 20,
                            ),
                          ),
                        ),
                      ),

                    // 7. 顶底渐变控制栏（RepaintBoundary 隔绝与视频纹理合成层）
                    RepaintBoundary(
                      child: AnimatedOpacity(
                        opacity: (_controlsVisible && !_isLocked && _panel == _PanelMode.none) ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 180),
                        child: IgnorePointer(
                          ignoring: !(_controlsVisible && !_isLocked && _panel == _PanelMode.none),
                          child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            // 顶栏（自动避让横屏刘海/灵动岛安全区）
                            Container(
                              padding: EdgeInsets.fromLTRB(
                                (widget.isFullscreen ? 14 : 4) + safePad.left,
                                (widget.isFullscreen ? 10 : 4) + safePad.top,
                                (widget.isFullscreen ? 14 : 6) + safePad.right,
                                14,
                              ),
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [Color(0xCC000000), Color(0x44000000), Colors.transparent],
                                ),
                              ),
                              child: Row(
                                children: [
                                  IconButton(
                                    onPressed: () {
                                      if (widget.isFullscreen) {
                                        widget.onToggleFullscreen();
                                      } else if (widget.isTheaterMode && widget.onToggleTheaterMode != null) {
                                        widget.onToggleTheaterMode!.call();
                                      } else {
                                        widget.onBack();
                                      }
                                    },
                                    icon: const Icon(Icons.arrow_back, color: Colors.white, size: 20),
                                  ),
                                  Expanded(
                                    child: Text(
                                      widget.episodeName.isNotEmpty
                                          ? '${widget.title} · ${widget.episodeName}'
                                          : (widget.title.isNotEmpty ? widget.title : '樱花TV'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: widget.isFullscreen ? 15 : 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  if (widget.onToggleFollow != null)
                                    MouseRegion(
                                      cursor: SystemMouseCursors.click,
                                      child: GestureDetector(
                                        onTap: () {
                                          widget.onToggleFollow?.call();
                                          _resetAutoHide();
                                        },
                                        child: Container(
                                          margin: const EdgeInsets.only(right: 6),
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: widget.isFollowed ? const Color(0x55FF5C8D) : const Color(0x55000000),
                                            borderRadius: BorderRadius.circular(14),
                                            border: Border.all(
                                              color: widget.isFollowed ? SakuraColors.pink : const Color(0x44FFFFFF),
                                              width: 0.8,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                widget.isFollowed ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                                color: widget.isFollowed ? SakuraColors.pink : Colors.white,
                                                size: 13,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                widget.isFollowed ? '已追番' : '追番',
                                                style: TextStyle(
                                                  color: widget.isFollowed ? SakuraColors.pink : Colors.white,
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (enhanceActive)
                                    GestureDetector(
                                      onTap: () => _openPanel(_PanelMode.enhance),
                                      child: Container(
                                        margin: const EdgeInsets.only(right: 6),
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: const Color(0x44FF5C8D),
                                          borderRadius: BorderRadius.circular(4),
                                          border: Border.all(color: const Color(0x88FF5C8D), width: 0.7),
                                        ),
                                        child: Text(
                                          [
                                            if (widget.interpolationEnabled) '60帧',
                                            if (widget.anime4kMode != Anime4kMode.off) 'A4K',
                                          ].join('·'),
                                          style: const TextStyle(
                                            color: SakuraColors.pink,
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ),
                                  GestureDetector(
                                    onTap: () {
                                      setState(() => _resizeIdx = (_resizeIdx + 1) % 3);
                                      _resetAutoHide();
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: const Color(0x55000000),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(_resizeLabel, style: const TextStyle(color: Colors.white, fontSize: 11)),
                                    ),
                                  ),
                                  if (!isDesktopPlatform && widget.isFullscreen && _clockText.isNotEmpty)
                                    Container(
                                      margin: const EdgeInsets.only(right: 6),
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: const Color(0x55000000),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(
                                        _clockText,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: [FontFeature.tabularFigures()],
                                        ),
                                      ),
                                    ),
                                  IconButton(
                                    onPressed: () {
                                      widget.onReload();
                                      _resetAutoHide();
                                    },
                                    icon: const Icon(Icons.refresh, color: Colors.white, size: 18),
                                  ),
                                ],
                              ),
                            ),

                            // 底栏（进度条与时间通过 ValueListenableBuilder 局部刷新，不重建视频与顶部）
                            Container(
                              padding: EdgeInsets.fromLTRB(
                                (widget.isFullscreen ? 18 : 10) + safePad.left,
                                10,
                                (widget.isFullscreen ? 18 : 10) + safePad.right,
                                (widget.isFullscreen ? 10 : 4) + safePad.bottom,
                              ),
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [Colors.transparent, Color(0x55000000), Color(0xD9000000)],
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  RepaintBoundary(
                                    child: ValueListenableBuilder<_ProgressSnapshot>(
                                      valueListenable: _progressNotifier,
                                      builder: (_, snap, __) {
                                        final disp = snap.isScrubbing ? snap.scrubPos : snap.position;
                                        final safeMs = snap.duration.inMilliseconds.clamp(1, 86400 * 10000);
                                        return BiliSeekBar(
                                          progress: disp.inMilliseconds / safeMs,
                                          buffered: snap.buffered.inMilliseconds / safeMs,
                                          duration: snap.duration,
                                          isScrubbing: snap.isScrubbing,
                                          onScrubUpdate: (frac) {
                                            _progressNotifier.value = snap.copyWith(
                                              isScrubbing: true,
                                              scrubPos: Duration(milliseconds: (frac * safeMs).round()),
                                            );
                                            _resetAutoHide();
                                          },
                                          onScrubEnd: () {
                                            final latest = _progressNotifier.value;
                                            if (!latest.isScrubbing) return;
                                            _seekGuard.markSeek(latest.scrubPos);
                                            LocalHlsProxy.instance.hintSeekPosition(latest.scrubPos);
                                            widget.player.seek(latest.scrubPos);
                                            _progressNotifier.value = latest.copyWith(
                                              position: latest.scrubPos,
                                              isScrubbing: false,
                                            );
                                            _resetAutoHide();
                                          },
                                          onScrubCancel: () {
                                            final latest = _progressNotifier.value;
                                            if (latest.isScrubbing) {
                                              _progressNotifier.value = latest.copyWith(isScrubbing: false);
                                            }
                                            _resetAutoHide();
                                          },
                                        );
                                      },
                                    ),
                                  ),
                                  Row(
                                    children: [
                                      IconButton(
                                        constraints: BoxConstraints(
                                          minWidth: isDesktopPlatform ? 32 : 38,
                                          minHeight: isDesktopPlatform ? 32 : 38,
                                        ),
                                        padding: EdgeInsets.zero,
                                        onPressed: () {
                                          if (!isDesktopPlatform) HapticFeedback.selectionClick();
                                          widget.player.playOrPause();
                                          _resetAutoHide();
                                        },
                                        icon: Icon(
                                          _isPlaying ? Icons.pause : Icons.play_arrow,
                                          color: Colors.white,
                                          size: 22,
                                        ),
                                      ),
                                      if (widget.hasNextEpisode && !isCompactMobile)
                                        IconButton(
                                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                          padding: EdgeInsets.zero,
                                          onPressed: () {
                                            if (!isDesktopPlatform) HapticFeedback.selectionClick();
                                            widget.onNextEpisode();
                                            _resetAutoHide();
                                          },
                                          icon: const Icon(Icons.skip_next, color: Colors.white, size: 20),
                                        ),
                                      const SizedBox(width: 2),
                                      Expanded(
                                        child: ValueListenableBuilder<_ProgressSnapshot>(
                                          valueListenable: _progressNotifier,
                                          builder: (_, snap, __) {
                                            final disp = snap.isScrubbing ? snap.scrubPos : snap.position;
                                            return Align(
                                              alignment: Alignment.centerLeft,
                                              child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                alignment: Alignment.centerLeft,
                                                child: Text(
                                                  '${_formatDur(disp)} / ${_formatDur(snap.duration)}',
                                                  maxLines: 1,
                                                  style: TextStyle(
                                                    color: const Color(0xEEFFFFFF),
                                                    fontSize: isCompactMobile ? 10.5 : 11,
                                                    fontFeatures: const [FontFeature.tabularFigures()],
                                                  ),
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      _barButton(
                                        '画质',
                                        active: enhanceActive,
                                        compact: isCompactMobile,
                                        onTap: () => _openPanel(_PanelMode.enhance),
                                      ),
                                      _barButton(
                                        _speed == 1.0 ? '倍速' : '${_speed}x',
                                        active: _speed != 1.0,
                                        compact: isCompactMobile,
                                        onTap: () => _openPanel(_PanelMode.speed),
                                      ),
                                      if (widget.sources.isNotEmpty)
                                        _barButton(
                                          widget.sources.length > 1 ? '线路${widget.currentSourceIdx + 1}' : '线路',
                                          active: false,
                                          compact: isCompactMobile,
                                          onTap: () => _openPanel(_PanelMode.sources),
                                        ),
                                      if ((widget.isFullscreen || widget.isTheaterMode) && widget.episodes.isNotEmpty)
                                        _barButton(
                                          '选集',
                                          active: false,
                                          compact: isCompactMobile,
                                          onTap: () => _openPanel(_PanelMode.episodes),
                                        ),
                                      if (isDesktopPlatform)
                                        _BiliVolumeControl(
                                          volume: _volState.volume,
                                          onChanged: (v) {
                                            _applyVolume(v, showHud: false);
                                            _resetAutoHide();
                                          },
                                          onToggleMute: () {
                                            _toggleMute(showHud: false);
                                            _resetAutoHide();
                                          },
                                          onPopoverChanged: (open) {
                                            _volumePopoverOpen = open;
                                            if (open) {
                                              _hideTimer?.cancel();
                                            } else {
                                              _resetAutoHide();
                                            }
                                          },
                                        ),
                                      if (isDesktopPlatform && widget.onToggleTheaterMode != null)
                                        IconButton(
                                          tooltip: widget.isTheaterMode ? '退出窗口全屏 (T)' : '窗口全屏 / 剧场模式 (T)',
                                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                          padding: EdgeInsets.zero,
                                          onPressed: () {
                                            widget.onToggleTheaterMode!.call();
                                            _resetAutoHide();
                                          },
                                          icon: Icon(
                                            widget.isTheaterMode ? Icons.vertical_split_rounded : Icons.crop_landscape_rounded,
                                            color: widget.isTheaterMode && !widget.isFullscreen ? SakuraColors.pink : Colors.white,
                                            size: 19,
                                          ),
                                        ),
                                      IconButton(
                                        tooltip: widget.isFullscreen ? '退出视频全屏 (F)' : '视频全屏 (F)',
                                        constraints: BoxConstraints(
                                          minWidth: isDesktopPlatform ? 32 : 38,
                                          minHeight: isDesktopPlatform ? 32 : 38,
                                        ),
                                        padding: EdgeInsets.zero,
                                        onPressed: () {
                                          if (!isDesktopPlatform) HapticFeedback.selectionClick();
                                          widget.onToggleFullscreen();
                                          _resetAutoHide();
                                        },
                                        icon: Icon(
                                          widget.isFullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                                          color: widget.isFullscreen ? SakuraColors.pink : Colors.white,
                                          size: 21,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    ),

                    // 7.5 B 站风格续播轻提示胶囊（左下角，不遮挡底栏）
                    if (widget.resumeBannerText != null && widget.resumeBannerText!.isNotEmpty && _panel == _PanelMode.none)
                      Positioned(
                        left: 14,
                        bottom: 66,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xD9141620),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0x33FFFFFF), width: 0.8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.onDismissResumeBanner != null) ...[
                                MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: GestureDetector(
                                    onTap: widget.onDismissResumeBanner,
                                    child: const Icon(Icons.close, color: SakuraColors.textSecondary, size: 14),
                                  ),
                                ),
                                const SizedBox(width: 7),
                              ],
                              Text(
                                widget.resumeBannerText!,
                                style: const TextStyle(color: Colors.white, fontSize: 12),
                              ),
                              if (widget.onRestartFromBeginning != null) ...[
                                const SizedBox(width: 10),
                                MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: GestureDetector(
                                    onTap: widget.onRestartFromBeginning,
                                    child: const Text(
                                      '从头播放',
                                      style: TextStyle(
                                        color: SakuraColors.pink,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),

                    // 8. 全屏 / Windows 桌面端右侧半透明侧边抽屉（适配安全区）
                    if (_panel != _PanelMode.none)
                      Positioned(
                        top: 0,
                        bottom: 0,
                        right: 0,
                        width: 296 + safePad.right,
                        child: Container(
                          color: const Color(0xEB11131B),
                          padding: EdgeInsets.fromLTRB(
                            14,
                            14 + safePad.top,
                            14 + safePad.right,
                            14 + safePad.bottom,
                          ),
                          child: _buildPanelContent(
                            mode: _panel,
                            onClose: () => setState(() => _panel = _PanelMode.none),
                            onRefreshPanel: () => setState(() {}),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
        },
      ),
    );
  }

  /// 双击左/右快退/快进半透明弧形涟漪反馈层
  Widget _buildDoubleTapSeekOverlay(double totalWidth) {
    final isLeft = _doubleTapZone == _DoubleTapZone.left;
    final zoneWidth = (totalWidth * 0.42).clamp(116.0, 260.0);
    return IgnorePointer(
      child: Align(
        alignment: isLeft ? Alignment.centerLeft : Alignment.centerRight,
        child: Container(
          width: zoneWidth,
          height: double.infinity,
          decoration: BoxDecoration(
            color: const Color(0x42000000),
            borderRadius: isLeft
                ? const BorderRadius.horizontal(right: Radius.elliptical(140, 260))
                : const BorderRadius.horizontal(left: Radius.elliptical(140, 260)),
            gradient: RadialGradient(
              center: isLeft ? Alignment.centerLeft : Alignment.centerRight,
              radius: 1.15,
              colors: const [Color(0x4DFF5C8D), Color(0x22000000), Colors.transparent],
            ),
          ),
          alignment: Alignment.center,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: isLeft
                    ? const [
                        Icon(Icons.fast_rewind_rounded, color: SakuraColors.pink, size: 28),
                        Icon(Icons.chevron_left_rounded, color: Colors.white70, size: 22),
                      ]
                    : const [
                        Icon(Icons.chevron_right_rounded, color: Colors.white70, size: 22),
                        Icon(Icons.fast_forward_rounded, color: SakuraColors.pink, size: 28),
                      ],
              ),
              const SizedBox(height: 4),
              Text(
                isLeft ? '快退 $_doubleTapAccumSec 秒' : '快进 $_doubleTapAccumSec 秒',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _barButton(
    String text, {
    required bool active,
    bool compact = false,
    required VoidCallback onTap,
  }) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (!isDesktopPlatform) HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: compact ? 5.5 : 7, vertical: isDesktopPlatform ? 4 : 8),
          child: Text(
            text,
            style: TextStyle(
              color: active ? SakuraColors.pink : Colors.white,
              fontSize: compact ? 11.5 : 12,
              fontWeight: active ? FontWeight.bold : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHud(_ProgressSnapshot snap) {
    if (snap.isScrubbing) {
      return Text(
        '${_formatDur(snap.scrubPos)} / ${_formatDur(snap.duration)}',
        style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
      );
    }
    if (_dragMode == _DragMode.seek) {
      final sign = _dragSeekDelta.isNegative ? '-' : '+';
      final sec = _dragSeekDelta.inSeconds.abs();
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${_formatDur(_dragSeekTarget)} / ${_formatDur(snap.duration)}',
            style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
          ),
          Text('$sign${sec}s', style: const TextStyle(color: SakuraColors.pink, fontSize: 12)),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          _dragMode == _DragMode.brightness
              ? Icons.brightness_6
              : (_hudPercent <= 0.001
                  ? Icons.volume_off_rounded
                  : (_hudPercent < 0.5 ? Icons.volume_down_rounded : Icons.volume_up_rounded)),
          color: SakuraColors.pink,
          size: 20,
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 108,
          height: 4,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: _hudPercent.clamp(0.0, 1.0),
              backgroundColor: const Color(0x55FFFFFF),
              valueColor: const AlwaysStoppedAnimation(SakuraColors.pink),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          _dragMode == _DragMode.volume && _hudPercent <= 0.001 ? '静音' : '${(_hudPercent * 100).round()}%',
          style: const TextStyle(color: Colors.white, fontSize: 12),
        ),
      ],
    );
  }

  Widget _buildPanelContent({
    required _PanelMode mode,
    required VoidCallback onClose,
    required VoidCallback onRefreshPanel,
  }) {
    final title = switch (mode) {
      _PanelMode.speed => '播放倍速',
      _PanelMode.sources => '切换播放线路（自动保留进度）',
      _PanelMode.episodes => '选集 (${widget.episodes.length})',
      _PanelMode.enhance => '画质与播放增强引擎 (libmpv)',
      _PanelMode.none => '',
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
            IconButton(
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              padding: EdgeInsets.zero,
              onPressed: onClose,
              icon: const Icon(Icons.close, color: SakuraColors.textSecondary, size: 18),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (mode == _PanelMode.speed)
          Row(
            children: _speedOptions.map((sp) {
              final on = sp == _speed;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: GestureDetector(
                    onTap: () {
                      setState(() => _speed = sp);
                      _applyPlaybackRate(sp);
                      onClose();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: on ? SakuraColors.pinkSoft : const Color(0x22FFFFFF),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: on ? SakuraColors.pink : Colors.transparent),
                      ),
                      child: Text(
                        '${sp}x',
                        style: TextStyle(
                          color: on ? SakuraColors.pink : Colors.white,
                          fontSize: 12,
                          fontWeight: on ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        if (mode == _PanelMode.sources)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: widget.sources.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, idx) {
                final src = widget.sources[idx];
                final on = idx == widget.currentSourceIdx;
                return GestureDetector(
                  onTap: () {
                    widget.onSelectSource(idx);
                    onClose();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: on ? SakuraColors.pinkSoft : const Color(0x18FFFFFF),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: on ? SakuraColors.pink : Colors.transparent),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '线路 ${idx + 1} · ${src.label}',
                              style: TextStyle(
                                color: on ? SakuraColors.pink : Colors.white,
                                fontSize: 13,
                                fontWeight: on ? FontWeight.bold : FontWeight.normal,
                              ),
                            ),
                            Text(
                              '清晰度 ${src.quality}P · 节点 ${src.tag}',
                              style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 11),
                            ),
                          ],
                        ),
                        if (on)
                          const Text('当前', style: TextStyle(color: SakuraColors.pink, fontSize: 11, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        if (mode == _PanelMode.episodes)
          Expanded(
            child: GridView.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                childAspectRatio: 2.3,
              ),
              itemCount: widget.episodes.length,
              itemBuilder: (_, i) {
                final ep = widget.episodes[i];
                final on = ep.episodeId == widget.currentEpisodeId;
                return GestureDetector(
                  onTap: () {
                    widget.onSelectEpisode(ep.episodeId);
                    onClose();
                  },
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: on ? SakuraColors.pinkSoft : const Color(0x22FFFFFF),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: on ? SakuraColors.pink : Colors.transparent),
                    ),
                    child: Text(
                      ep.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: on ? SakuraColors.pink : Colors.white, fontSize: 11),
                    ),
                  ),
                );
              },
            ),
          ),
        if (mode == _PanelMode.enhance)
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Text(
                      '所有画质与交互配置修改后均自动保存为默认设置；1.5x/2.0x 高倍速时自动暂避重负载超分与插帧，切回常速自动恢复。',
                      style: TextStyle(color: SakuraColors.textSecondary, fontSize: 11),
                    ),
                  ),
                  // 60帧平滑插帧卡片（仅 Android 原生 SurfaceView vo=gpu 支持 GPU 插帧；
                  // Windows/macOS/Linux/iOS 走离屏 vo=libmpv 原生硬解直通，避免精简 FFmpeg 缺滤镜踢轨黑屏或高刷屏 2x 加速）
                  if (Platform.isAndroid) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0x18FFFFFF),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('60 帧平滑插帧 (GPU)', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                                    const SizedBox(height: 2),
                                    Text(
                                      widget.sourceFps > 1
                                          ? '源视频 ${widget.sourceFps.toStringAsFixed(1)}fps -> 实时渲染 ${widget.interpolationEnabled ? '60' : widget.sourceFps.toStringAsFixed(1)}fps'
                                          : '实时时间轴帧插值，消除 24fps 顿挫',
                                      style: TextStyle(
                                        color: widget.interpolationEnabled ? SakuraColors.pink : SakuraColors.textSecondary,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Switch(
                                value: widget.interpolationEnabled,
                                activeThumbColor: Colors.white,
                                activeTrackColor: SakuraColors.pink,
                                onChanged: (v) {
                                  widget.onChangeInterpolation(v, widget.interpolationMode);
                                  onRefreshPanel();
                                },
                              ),
                            ],
                          ),
                          if (widget.interpolationEnabled) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: InterpolationMode.values.map((m) {
                                final on = m == widget.interpolationMode;
                                return Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 3),
                                    child: GestureDetector(
                                      onTap: () {
                                        widget.onChangeInterpolation(true, m);
                                        onRefreshPanel();
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(vertical: 8),
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: on ? SakuraColors.pinkSoft : const Color(0x1AFFFFFF),
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: on ? SakuraColors.pink : Colors.transparent),
                                        ),
                                        child: Text(
                                          m.label,
                                          style: TextStyle(
                                            color: on ? SakuraColors.pink : Colors.white,
                                            fontSize: 11,
                                            fontWeight: on ? FontWeight.bold : FontWeight.normal,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0x18FFFFFF),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            Platform.isIOS
                                ? 'iOS VideoToolbox 原生硬解已开启'
                                : '桌面端原生硬解与音频主时钟同步已开启',
                            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            Platform.isIOS
                                ? '当前使用 Apple 零拷贝硬解直通与音频主时钟同步，保障流畅播放与低发热。'
                                : '当前使用 Direct3D/ANGLE 硬件加速直通与 audio 同步，保障原速流畅播放且不触发高刷加速。',
                            style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  // Anime4K GLSL 实时超分卡片
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0x18FFFFFF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Anime4K 实时超分着色器 (GLSL)', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 3),
                        Text(widget.anime4kMode.desc, style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 11)),
                        const SizedBox(height: 8),
                        Row(
                          children: Anime4kMode.values.map((m) {
                            final on = m == widget.anime4kMode;
                            return Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 2.5),
                                child: GestureDetector(
                                  onTap: () {
                                    widget.onChangeAnime4k(m);
                                    onRefreshPanel();
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 8),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: on ? SakuraColors.pinkSoft : const Color(0x1AFFFFFF),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: on ? SakuraColors.pink : Colors.transparent),
                                    ),
                                    child: Text(
                                      m.label,
                                      style: TextStyle(
                                        color: on ? SakuraColors.pink : Colors.white,
                                        fontSize: 11,
                                        fontWeight: on ? FontWeight.bold : FontWeight.normal,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  // 双击快进/快退步长配置
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0x18FFFFFF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('双击左/右区域快退与快进步长', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 3),
                        const Text('支持连续双击累加秒数；双击中间区域暂停/播放（桌面端全屏）', style: TextStyle(color: SakuraColors.textSecondary, fontSize: 11)),
                        const SizedBox(height: 8),
                        Row(
                          children: _doubleTapStepOptions.map((sec) {
                            final on = sec == _doubleTapStepSec;
                            return Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 3),
                                child: GestureDetector(
                                  onTap: () {
                                    setState(() => _doubleTapStepSec = sec);
                                    widget.onChangeDoubleTapStep?.call(sec);
                                    onRefreshPanel();
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 8),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: on ? SakuraColors.pinkSoft : const Color(0x1AFFFFFF),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: on ? SakuraColors.pink : Colors.transparent),
                                    ),
                                    child: Text(
                                      '$sec秒',
                                      style: TextStyle(
                                        color: on ? SakuraColors.pink : Colors.white,
                                        fontSize: 11,
                                        fontWeight: on ? FontWeight.bold : FontWeight.normal,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                  if (!isDesktopPlatform && widget.onChangeAllowBackgroundAudio != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0x18FFFFFF),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('切后台继续播放音频', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                                SizedBox(height: 2),
                                Text(
                                  '默认关闭：切换应用或锁屏时自动暂停并立即保存观看进度',
                                  style: TextStyle(color: SakuraColors.textSecondary, fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: widget.allowBackgroundAudio,
                            activeThumbColor: Colors.white,
                            activeTrackColor: SakuraColors.pink,
                            onChanged: (v) {
                              widget.onChangeAllowBackgroundAudio?.call(v);
                              onRefreshPanel();
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (isDesktopPlatform) ...[
                    const SizedBox(height: 12),
                    Text(
                      '桌面快捷键：Space/K 暂停播放 · A/← 后退 ${_doubleTapStepSec}s · 短按 D/→ 快进 ${_doubleTapStepSec}s · 长按 D/→ 2.0x 倍速 · ↑/↓ 音量 · M 静音 · [/] 倍速 · 0~9 跳转 · T 窗口全屏 · F 视频全屏 · N 下一集',
                      style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 11, height: 1.45),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// B 站同款底部控制栏音量按钮 + 悬浮弹出竖向音量滑块：
/// - 单击图标：静音 / 恢复静音前音量
/// - 鼠标悬停图标或弹出的竖向音量条：显示带数字百分比与可拖拽滑块的玻璃胶囊，
///   且仅在悬停于此区域时滚轮上下滚动才精细调整音量（±5%）
class _BiliVolumeControl extends StatefulWidget {
  final double volume;
  final ValueChanged<double> onChanged;
  final VoidCallback onToggleMute;
  final ValueChanged<bool> onPopoverChanged;

  const _BiliVolumeControl({
    required this.volume,
    required this.onChanged,
    required this.onToggleMute,
    required this.onPopoverChanged,
  });

  @override
  State<_BiliVolumeControl> createState() => _BiliVolumeControlState();
}

class _BiliVolumeControlState extends State<_BiliVolumeControl> {
  final LayerLink _layerLink = LayerLink();
  OverlayEntry? _entry;
  Timer? _closeTimer;
  bool _hoverIcon = false;
  bool _hoverPopup = false;
  bool _dragging = false;

  IconData get _icon {
    if (widget.volume <= 0.01) return Icons.volume_off_rounded;
    if (widget.volume < 50.0) return Icons.volume_down_rounded;
    return Icons.volume_up_rounded;
  }

  @override
  void didUpdateWidget(covariant _BiliVolumeControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_entry != null && (oldWidget.volume - widget.volume).abs() > 0.05) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _entry?.markNeedsBuild();
      });
    }
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    _removeOverlay(notify: false);
    super.dispose();
  }

  void _openOverlay() {
    _closeTimer?.cancel();
    if (_entry != null) {
      _entry!.markNeedsBuild();
      return;
    }
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;

    _entry = OverlayEntry(
      builder: (_) => Positioned(
        width: 44,
        child: CompositedTransformFollower(
          link: _layerLink,
          showWhenUnlinked: false,
          targetAnchor: Alignment.topCenter,
          followerAnchor: Alignment.bottomCenter,
          offset: const Offset(0, -4),
          child: Material(
            color: Colors.transparent,
            child: MouseRegion(
              onEnter: (_) {
                _hoverPopup = true;
                _closeTimer?.cancel();
              },
              onExit: (_) {
                _hoverPopup = false;
                _scheduleClose();
              },
              child: Listener(
                onPointerSignal: _onWheel,
                child: Container(
                  width: 44,
                  padding: const EdgeInsets.fromLTRB(0, 10, 0, 12),
                  decoration: BoxDecoration(
                    color: const Color(0xEC131624),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0x33FFFFFF), width: 0.9),
                    boxShadow: const [
                      BoxShadow(color: Color(0x77000000), blurRadius: 14, offset: Offset(0, 6)),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${widget.volume.round()}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 8),
                      _VerticalVolumeSlider(
                        value: (widget.volume / 100.0).clamp(0.0, 1.0),
                        onDragStateChanged: (d) {
                          _dragging = d;
                          if (!d) _scheduleClose();
                        },
                        onChanged: (frac) {
                          widget.onChanged((frac * 100.0).clamp(0.0, 100.0));
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(_entry!);
    widget.onPopoverChanged(true);
  }

  void _scheduleClose() {
    _closeTimer?.cancel();
    _closeTimer = Timer(const Duration(milliseconds: 180), () {
      if (!_hoverIcon && !_hoverPopup && !_dragging) {
        _removeOverlay(notify: true);
      }
    });
  }

  void _removeOverlay({required bool notify}) {
    if (_entry != null) {
      _entry!.remove();
      _entry = null;
      if (notify) widget.onPopoverChanged(false);
    }
  }

  void _onWheel(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      final delta = event.scrollDelta.dy < 0 ? 5.0 : -5.0;
      widget.onChanged((widget.volume + delta).clamp(0.0, 100.0));
    }
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _layerLink,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          _hoverIcon = true;
          _openOverlay();
        },
        onExit: (_) {
          _hoverIcon = false;
          _scheduleClose();
        },
        child: Listener(
          onPointerSignal: _onWheel,
          child: IconButton(
            tooltip: widget.volume <= 0.01 ? '取消静音 (M)' : '静音 (M) · 悬停调节音量',
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            onPressed: widget.onToggleMute,
            icon: Icon(
              _icon,
              color: widget.volume <= 0.01 ? SakuraColors.pink : Colors.white,
              size: 19,
            ),
          ),
        ),
      ),
    );
  }
}

class _VerticalVolumeSlider extends StatelessWidget {
  final double value;
  final ValueChanged<double> onChanged;
  final ValueChanged<bool> onDragStateChanged;

  const _VerticalVolumeSlider({
    required this.value,
    required this.onChanged,
    required this.onDragStateChanged,
  });

  static const double _trackHeight = 96.0;

  void _updateFromLocalY(double dy) {
    final frac = (1.0 - (dy / _trackHeight)).clamp(0.0, 1.0);
    onChanged(frac);
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => _updateFromLocalY(d.localPosition.dy),
        onVerticalDragStart: (d) {
          onDragStateChanged(true);
          _updateFromLocalY(d.localPosition.dy);
        },
        onVerticalDragUpdate: (d) => _updateFromLocalY(d.localPosition.dy),
        onVerticalDragEnd: (_) => onDragStateChanged(false),
        onVerticalDragCancel: () => onDragStateChanged(false),
        child: SizedBox(
          width: 32,
          height: _trackHeight,
          child: CustomPaint(
            painter: _VerticalVolumePainter(value: value),
          ),
        ),
      ),
    );
  }
}

class _VerticalVolumePainter extends CustomPainter {
  final double value;
  const _VerticalVolumePainter({required this.value});

  @override
  void paint(Canvas canvas, Size size) {
    const trackW = 4.0;
    const thumbR = 5.5;
    final cx = size.width / 2;
    const topY = thumbR;
    final bottomY = size.height - thumbR;
    final usable = (bottomY - topY).clamp(1.0, double.infinity);

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(cx - trackW / 2, topY, cx + trackW / 2, bottomY),
        const Radius.circular(trackW / 2),
      ),
      Paint()..color = const Color(0x44FFFFFF),
    );

    final fillTop = bottomY - usable * value;
    if (bottomY > fillTop) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(cx - trackW / 2, fillTop, cx + trackW / 2, bottomY),
          const Radius.circular(trackW / 2),
        ),
        Paint()..color = SakuraColors.pink,
      );
    }

    canvas.drawCircle(Offset(cx, fillTop), thumbR + 2.5, Paint()..color = const Color(0x44FF5C8D));
    canvas.drawCircle(Offset(cx, fillTop), thumbR, Paint()..color = Colors.white);
    canvas.drawCircle(Offset(cx, fillTop), thumbR - 1.8, Paint()..color = SakuraColors.pink);
  }

  @override
  bool shouldRepaint(covariant _VerticalVolumePainter old) => (old.value - value).abs() > 0.001;
}

/// 同步 iOS / Windows 离屏渲染纹理尺寸：
/// media_kit_video 默认将离屏 FBO 死锁在视频原始分辨率（OUTPUT == MAIN），会导致 Anime4K_Upscale_CNN_x2
/// 的 `//!WHEN OUTPUT.w MAIN.w / 1.200 >` 条件为假而被 libmpv 直接跳过；
/// 开启超分时动态放大离屏纹理（如 720p -> 1080p、1080p -> 1440p），关闭或高倍速暂避时自动归还原生尺寸。
Future<void> syncSuperResTextureSize(
  Player player,
  VideoController? videoController, {
  required Anime4kMode anime4kMode,
  double playbackRate = 1.0,
}) async {
  if (videoController == null) return;
  if (!(Platform.isIOS || Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
    return;
  }
  final effectiveAnime4k = shouldSuspendHeavyShadersForRate(playbackRate) ? Anime4kMode.off : anime4kMode;
  try {
    if (effectiveAnime4k == Anime4kMode.off) {
      await videoController.setSize(width: null, height: null);
      return;
    }
    final vp = player.state.videoParams;
    final rawW = vp.dw ?? vp.w ?? 0;
    final rawH = vp.dh ?? vp.h ?? 0;
    if (rawW <= 0 || rawH <= 0) return;
    final rot = vp.rotate ?? 0;
    final srcW = (rot == 90 || rot == 270) ? rawH : rawW;
    final srcH = (rot == 90 || rot == 270) ? rawW : rawH;
    final target = computeSuperResOutputSize(srcW, srcH, isMobile: Platform.isIOS);
    if (target == null) {
      await videoController.setSize(width: null, height: null);
      return;
    }
    await videoController.setSize(width: target.width, height: target.height);
  } catch (_) {}
}

/// 辅助函数：将硬解、秒播缓存、秒跳 Seek、三端安全 60 帧插帧与 Anime4K 着色器写入 libmpv
///
/// 关键平台差异：
/// - iOS: media_kit_libs_ios_video 使用精简 libmpv + OpenGL ES 3.0 (TextureHW.swift)，
///   保留原生 hwdec=auto (VideoToolbox)、严守 video-sync=audio 且不下发 lavfi 滤镜；
///   开启 Anime4K 时通过 VideoController.setSize 动态提高离屏 FBO 分辨率以真正激活 2x CNN 超分网络。
/// - Windows: 使用 vo=libmpv 离屏渲染，严守 video-sync=audio + 动态超分 FBO 尺寸。
/// - Android: 使用原生 SurfaceView (vo=gpu)，60 帧插帧走 video-sync=display-vdrop（不改变音频速度）+ GPU interpolation。
Future<void> applyMpvEnhancements(
  Player player, {
  VideoController? videoController,
  required bool interpolationEnabled,
  required InterpolationMode interpolationMode,
  required Anime4kMode anime4kMode,
  double playbackRate = 1.0,
}) async {
  final platform = player.platform;
  if (platform is! NativePlayer) return;

  Future<void> safeSet(String k, String v) async {
    try {
      await platform.setProperty(k, v);
    } catch (_) {}
  }

  // 高倍速（>= 1.45x）时帧率翻倍，自动暂避 Anime4K CNN 着色器与 60 帧插帧并允许解码级丢帧，
  // 保障三端（尤其 iOS OpenGL ES 与移动 GPU）2.0x 真正丝滑不掉速，切回常速自动无缝恢复。
  final suspendHeavy = shouldSuspendHeavyShadersForRate(playbackRate);
  final effectiveAnime4k = suspendHeavy ? Anime4kMode.off : anime4kMode;
  final effectiveInterp = !suspendHeavy && interpolationEnabled;

  // 1) iOS 独立纯净安全管线（不破坏 NativeVideoController 的 VideoToolbox / EAGLContext）
  if (Platform.isIOS) {
    await safeSet('tls-verify', 'no');
    await safeSet('cache', 'yes');
    await safeSet('cache-pause-initial', 'no');
    await safeSet('cache-pause-wait', '1');
    await safeSet('demuxer-max-bytes', '64MiB');
    await safeSet('demuxer-max-back-bytes', '24MiB');
    await safeSet('demuxer-readahead-secs', '90');
    await safeSet('cache-secs', '90');
    await safeSet('network-timeout', '15');
    await safeSet('stream-lavf-o', 'reconnect=1,reconnect_streamed=1,reconnect_delay_max=2');
    await safeSet('hls-bitrate', 'max');
    // 启用精确帧 Seek + 跳过非目标中间帧，彻底修复 TS 分片关键帧间隔 > 5s 时双击快进弹回原位问题
    await safeSet('hr-seek', 'yes');
    await safeSet('hr-seek-framedrop', 'yes');
    await safeSet('framedrop', suspendHeavy ? 'decoder+vo' : 'vo');
    await safeSet('video-sync', 'audio');
    await safeSet('video-timing-offset', '0');
    await safeSet('interpolation', 'no');
    await safeSet('vf', '');
    if (effectiveAnime4k == Anime4kMode.off) {
      await safeSet('glsl-shaders', '');
      await syncSuperResTextureSize(player, videoController, anime4kMode: Anime4kMode.off, playbackRate: playbackRate);
    } else {
      await safeSet('fbo-format', 'rgba16hf');
      await safeSet('cscale', 'bilinear');
      await safeSet('dscale', 'mitchell');
      final chain = await Anime4kShaders.buildShaderChain(effectiveAnime4k);
      await safeSet('glsl-shaders', chain);
      await syncSuperResTextureSize(player, videoController, anime4kMode: effectiveAnime4k, playbackRate: playbackRate);
    }
    return;
  }

  // 2) Windows / Android / 桌面端管线
  final isOffscreenVo = Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  // GLSL 着色器运行在 GPU 管线，无需 auto-copy-safe 强制回拷 CPU 内存，大幅降低 Anime4K 性能开销与发热
  await safeSet('hwdec', 'auto-safe');
  await safeSet('tls-verify', 'no');
  await safeSet('cache', 'yes');
  await safeSet('cache-pause-initial', 'no');
  await safeSet('cache-pause-wait', '1');
  await safeSet('demuxer-max-bytes', isOffscreenVo ? '160MiB' : '96MiB');
  await safeSet('demuxer-max-back-bytes', isOffscreenVo ? '48MiB' : '32MiB');
  await safeSet('demuxer-readahead-secs', isOffscreenVo ? '180' : '120');
  await safeSet('cache-secs', isOffscreenVo ? '180' : '120');
  await safeSet('network-timeout', '15');
  await safeSet('stream-lavf-o', 'reconnect=1,reconnect_streamed=1,reconnect_delay_max=2');
  await safeSet('hls-bitrate', 'max');
  // 启用精确帧 Seek + 丢弃过渡中间帧，修复三端双击/键盘快进 5 秒反而跳回分片起点的问题
  await safeSet('hr-seek', 'yes');
  await safeSet('hr-seek-framedrop', 'yes');
  await safeSet('framedrop', suspendHeavy ? 'decoder+vo' : 'vo');
  await safeSet('vd-lavc-fast', 'yes');
  await safeSet('vd-lavc-threads', '0');

  if (isOffscreenVo) {
    // Windows/macOS/Linux 使用 vo=libmpv 离屏纹理渲染，且 media_kit 内置精简 FFmpeg
    // 未编译 framerate 滤镜（下发 lavfi=[framerate=...] 会导致视频轨被直接踢掉黑屏），
    // 故严守 video-sync=audio + 清空 vf，保障 100% 稳定原速出画。
    await safeSet('interpolation', 'no');
    await safeSet('video-sync', 'audio');
    await safeSet('video-timing-offset', '0');
    await safeSet('vf', '');
  } else {
    await safeSet('vf', '');
    if (effectiveInterp) {
      await safeSet('video-sync', 'display-vdrop');
      await safeSet('interpolation', 'yes');
      await safeSet('tscale', interpolationMode.tscale);
    } else {
      await safeSet('interpolation', 'no');
      await safeSet('video-sync', 'audio');
    }
  }

  if (effectiveAnime4k == Anime4kMode.off) {
    await safeSet('glsl-shaders', '');
    await syncSuperResTextureSize(player, videoController, anime4kMode: Anime4kMode.off, playbackRate: playbackRate);
  } else {
    if (Platform.isAndroid) {
      await safeSet('fbo-format', 'rgba16hf');
    }
    await safeSet('cscale', 'bilinear');
    await safeSet('dscale', 'mitchell');
    final chain = await Anime4kShaders.buildShaderChain(effectiveAnime4k);
    await safeSet('glsl-shaders', chain);
    await syncSuperResTextureSize(player, videoController, anime4kMode: effectiveAnime4k, playbackRate: playbackRate);
  }
}
