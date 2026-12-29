import 'dart:async';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';
import '../models/models.dart';
import '../services/anime4k_shaders.dart';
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

/// 手绘 B 站风格纤细小圆点进度条（带缓冲条 & 拖动放大）
class BiliSeekBar extends StatefulWidget {
  final double progress;
  final double buffered;
  final bool isScrubbing;
  final ValueChanged<double> onScrubUpdate;
  final VoidCallback onScrubEnd;

  const BiliSeekBar({
    super.key,
    required this.progress,
    required this.buffered,
    required this.isScrubbing,
    required this.onScrubUpdate,
    required this.onScrubEnd,
  });

  @override
  State<BiliSeekBar> createState() => _BiliSeekBarState();
}

class _BiliSeekBarState extends State<BiliSeekBar> {
  double _width = 1.0;

  void _emit(double dx) {
    widget.onScrubUpdate((dx / _width).clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, box) {
        _width = box.maxWidth <= 0 ? 1.0 : box.maxWidth;
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) {
              _emit(d.localPosition.dx);
              widget.onScrubEnd();
            },
            onHorizontalDragStart: (d) => _emit(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => _emit(d.localPosition.dx),
            onHorizontalDragEnd: (_) => widget.onScrubEnd(),
            onHorizontalDragCancel: widget.onScrubEnd,
            child: SizedBox(
              height: 24,
              width: double.infinity,
              child: CustomPaint(
                painter: _SeekBarPainter(
                  progress: widget.progress.clamp(0.0, 1.0),
                  buffered: widget.buffered.clamp(0.0, 1.0),
                  isScrubbing: widget.isScrubbing,
                ),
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
  final bool isScrubbing;

  const _SeekBarPainter({
    required this.progress,
    required this.buffered,
    required this.isScrubbing,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final trackH = isScrubbing ? 4.0 : 3.0;
    final cy = size.height / 2.0;
    final radius = isScrubbing ? 7.5 : 5.5;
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
    final activeW = usable * progress;
    if (activeW > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(sx, cy - trackH / 2, activeW, trackH), rRectRadius),
        Paint()..color = SakuraColors.pink,
      );
    }
    final cx = sx + activeW;
    if (isScrubbing) {
      canvas.drawCircle(Offset(cx, cy), radius + 4, Paint()..color = const Color(0x55FF5C8D));
    }
    canvas.drawCircle(Offset(cx, cy), radius, Paint()..color = Colors.white);
    canvas.drawCircle(Offset(cx, cy), radius - 1.8, Paint()..color = SakuraColors.pink);
  }

  @override
  bool shouldRepaint(covariant _SeekBarPainter old) =>
      old.progress != progress || old.buffered != buffered || old.isScrubbing != isScrubbing;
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
  final List<EpisodeItem> episodes;
  final int currentEpisodeId;
  final List<PlayStreamSource> sources;
  final int currentSourceIdx;
  final bool hasNextEpisode;
  final bool interpolationEnabled;
  final InterpolationMode interpolationMode;
  final Anime4kMode anime4kMode;
  final double sourceFps;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onBack;
  final ValueChanged<int> onSelectEpisode;
  final VoidCallback onNextEpisode;
  final ValueChanged<int> onSelectSource;
  final VoidCallback onReload;
  final void Function(bool enabled, InterpolationMode mode) onChangeInterpolation;
  final ValueChanged<Anime4kMode> onChangeAnime4k;

  const BiliMediaKitPlayer({
    super.key,
    required this.player,
    required this.videoController,
    required this.title,
    required this.episodeName,
    required this.statusText,
    required this.isLoading,
    required this.isFullscreen,
    required this.episodes,
    required this.currentEpisodeId,
    required this.sources,
    required this.currentSourceIdx,
    required this.hasNextEpisode,
    required this.interpolationEnabled,
    required this.interpolationMode,
    required this.anime4kMode,
    required this.sourceFps,
    required this.onToggleFullscreen,
    required this.onBack,
    required this.onSelectEpisode,
    required this.onNextEpisode,
    required this.onSelectSource,
    required this.onReload,
    required this.onChangeInterpolation,
    required this.onChangeAnime4k,
  });

  @override
  State<BiliMediaKitPlayer> createState() => _BiliMediaKitPlayerState();
}

class _BiliMediaKitPlayerState extends State<BiliMediaKitPlayer> {
  final FocusNode _focusNode = FocusNode();

  // 高频进度数据独立 ValueNotifier，避免每秒触发数十次整树 setState
  late final ValueNotifier<_ProgressSnapshot> _progressNotifier;
  int _lastPositionEmitMs = 0;
  int _lastBufferEmitMs = 0;

  bool _controlsVisible = true;
  bool _isLocked = false;
  _PanelMode _panel = _PanelMode.none;
  Timer? _hideTimer;

  bool _isPlaying = false;
  bool _isBuffering = true;
  double _speed = 1.0;
  double _volume = 100.0;
  int _resizeIdx = 0; // 0: 适应 1: 铺满 2: 拉伸

  // 双击左右快进/快退与连击累加状态
  int _doubleTapStepSec = 10;
  double _lastDoubleTapDx = 0;
  _DoubleTapZone _doubleTapZone = _DoubleTapZone.none;
  int _doubleTapAccumSec = 0;
  Duration? _doubleTapPendingTarget;
  Timer? _doubleTapFeedbackTimer;

  // 双击中间播放/暂停瞬时反馈图标
  IconData? _centerTapIcon;
  Timer? _centerIconTimer;

  bool _isLongPress2x = false;
  _DragMode _dragMode = _DragMode.none;
  double _dragStartX = 0;
  double _dragDx = 0;
  double _dragDy = 0;
  Duration _dragStartPos = Duration.zero;
  Duration _dragSeekTarget = Duration.zero;
  Duration _dragSeekDelta = Duration.zero;
  double _dragStartVol = 100.0;
  double _hudPercent = 0.5;
  double _virtualBrightness = 1.0;

  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    final st = widget.player.state;
    _isPlaying = st.playing;
    _isBuffering = st.buffering;
    _volume = st.volume;
    _progressNotifier = ValueNotifier(
      _ProgressSnapshot(
        position: st.position,
        duration: st.duration,
        buffered: st.buffer,
      ),
    );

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
      s.volume.listen((v) => _volume = v),
      s.rate.listen((r) {
        if (mounted && !_isLongPress2x && (r - _speed).abs() > 0.01) {
          setState(() => _speed = r);
        }
      }),
    ]);
    _resetAutoHide();
  }

  @override
  void didUpdateWidget(covariant BiliMediaKitPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isFullscreen != widget.isFullscreen) {
      _panel = _PanelMode.none;
      _applySystemFullscreen(widget.isFullscreen);
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _doubleTapFeedbackTimer?.cancel();
    _centerIconTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    _progressNotifier.dispose();
    _focusNode.dispose();
    _applySystemFullscreen(false);
    super.dispose();
  }

  Future<void> _applySystemFullscreen(bool full) async {
    if (Platform.isWindows) {
      try {
        await windowManager.setFullScreen(full);
      } catch (_) {}
    } else if (Platform.isAndroid || Platform.isIOS) {
      if (full) {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      } else {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      }
    }
  }

  void _resetAutoHide() {
    _hideTimer?.cancel();
    if (!_controlsVisible) return;
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _isPlaying && _panel == _PanelMode.none && !_progressNotifier.value.isScrubbing) {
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

  /// 执行相对快进/快退（支持 950ms 窗口内连击精准累加，不丢操作）
  void _triggerRelativeSeek(int deltaSec) {
    final snap = _progressNotifier.value;
    final zone = deltaSec < 0 ? _DoubleTapZone.left : _DoubleTapZone.right;
    final sameZone = _doubleTapZone == zone && _doubleTapPendingTarget != null;

    final basePos = sameZone ? _doubleTapPendingTarget! : snap.position;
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
    widget.player.seek(clamped);
    _progressNotifier.value = snap.copyWith(position: clamped);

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

  void _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      final willPlay = !_isPlaying;
      widget.player.playOrPause();
      _showCenterIconFeedback(willPlay ? Icons.play_arrow_rounded : Icons.pause_rounded);
      _showControls();
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _triggerRelativeSeek(_doubleTapStepSec);
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _triggerRelativeSeek(-_doubleTapStepSec);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      final v = (_volume + 10).clamp(0.0, 100.0);
      widget.player.setVolume(v);
      _showVolumeHud(v);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      final v = (_volume - 10).clamp(0.0, 100.0);
      widget.player.setVolume(v);
      _showVolumeHud(v);
    } else if (key == LogicalKeyboardKey.keyF) {
      widget.onToggleFullscreen();
    } else if (key == LogicalKeyboardKey.escape && widget.isFullscreen) {
      widget.onToggleFullscreen();
    } else if (key == LogicalKeyboardKey.keyN && widget.hasNextEpisode) {
      widget.onNextEpisode();
    }
  }

  void _showVolumeHud(double vol) {
    setState(() {
      _dragMode = _DragMode.volume;
      _hudPercent = vol / 100.0;
    });
    Future.delayed(const Duration(milliseconds: 900), () {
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
          builder: (_, setSheetState) => SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
              child: _buildPanelContent(
                mode: mode,
                onClose: () => Navigator.of(sheetCtx).pop(),
                onRefreshPanel: () => setSheetState(() {}),
              ),
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final enhanceActive = widget.interpolationEnabled || widget.anime4kMode != Anime4kMode.off;

    return KeyboardListener(
      focusNode: _focusNode,
      autofocus: isDesktopPlatform,
      onKeyEvent: _handleKeyEvent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth <= 0 ? 1.0 : constraints.maxWidth;
          final h = constraints.maxHeight <= 0 ? 1.0 : constraints.maxHeight;

          return Listener(
            onPointerSignal: (signal) {
              if (signal is PointerScrollEvent && isDesktopPlatform) {
                final delta = signal.scrollDelta.dy < 0 ? 6.0 : -6.0;
                final nextVol = (_volume + delta).clamp(0.0, 100.0);
                widget.player.setVolume(nextVol);
                _showVolumeHud(nextVol);
              }
            },
            child: MouseRegion(
              onHover: (_) {
                if (isDesktopPlatform) _showControls();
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

                    // 1.5 跨端屏幕亮度调节遮罩
                    if (_virtualBrightness < 0.99)
                      IgnorePointer(
                        child: Container(
                          color: Colors.black.withValues(alpha: (1.0 - _virtualBrightness).clamp(0.0, 0.72)),
                        ),
                      ),

                    // 2. 全套三区双击 + B 站手势层
                    GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () {
                        if (isDesktopPlatform) _focusNode.requestFocus();
                        if (_panel != _PanelMode.none) {
                          setState(() => _panel = _PanelMode.none);
                        } else {
                          setState(() => _controlsVisible = !_controlsVisible);
                          if (_controlsVisible) _resetAutoHide();
                        }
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
                          _triggerRelativeSeek(-_doubleTapStepSec);
                        } else if (_lastDoubleTapDx > rightBound) {
                          // 双击右侧 1/3：快进（支持连击累加）
                          _triggerRelativeSeek(_doubleTapStepSec);
                        } else {
                          // 双击中间 1/3：桌面切换全屏，移动端播放/暂停
                          if (isDesktopPlatform) {
                            widget.onToggleFullscreen();
                          } else {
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
                        setState(() => _isLongPress2x = true);
                        widget.player.setRate(2.0);
                      },
                      onLongPressEnd: (_) {
                        if (!_isLongPress2x) return;
                        setState(() => _isLongPress2x = false);
                        widget.player.setRate(_speed);
                      },
                      onLongPressCancel: () {
                        if (!_isLongPress2x) return;
                        setState(() => _isLongPress2x = false);
                        widget.player.setRate(_speed);
                      },
                      onPanStart: (d) {
                        if (_isLocked || _panel != _PanelMode.none || isDesktopPlatform) return;
                        _dragStartX = d.localPosition.dx;
                        _dragDx = 0;
                        _dragDy = 0;
                        _dragMode = _DragMode.none;
                        _dragStartPos = _progressNotifier.value.position;
                        _dragStartVol = _volume;
                      },
                      onPanUpdate: (d) {
                        if (_isLocked || _panel != _PanelMode.none || isDesktopPlatform) return;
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
                          final next = (_virtualBrightness - d.delta.dy / (h * 0.7)).clamp(0.25, 1.0);
                          setState(() {
                            _virtualBrightness = next;
                            _hudPercent = ((next - 0.25) / 0.75).clamp(0.0, 1.0);
                          });
                        } else if (_dragMode == _DragMode.volume) {
                          final next = (_dragStartVol - (_dragDy / (h * 0.7)) * 100.0).clamp(0.0, 100.0);
                          widget.player.setVolume(next);
                          setState(() => _hudPercent = next / 100.0);
                        }
                      },
                      onPanEnd: (_) {
                        if (_dragMode == _DragMode.seek) {
                          widget.player.seek(_dragSeekTarget);
                          _progressNotifier.value = _progressNotifier.value.copyWith(position: _dragSeekTarget);
                        }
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

                    // 3. 长按 2.0x 倍速胶囊
                    if (_isLongPress2x)
                      Positioned(
                        top: 16,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xB8000000),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.fast_forward, color: SakuraColors.pink, size: 16),
                                SizedBox(width: 4),
                                Text('2.0x 倍速播放中', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                              ],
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

                    // 6. 移动端全屏防误触锁屏按钮
                    if (!isDesktopPlatform && widget.isFullscreen && _controlsVisible && _panel == _PanelMode.none)
                      Positioned(
                        left: 18,
                        top: 0,
                        bottom: 0,
                        child: Center(
                          child: IconButton(
                            onPressed: () {
                              setState(() => _isLocked = !_isLocked);
                              _resetAutoHide();
                            },
                            style: IconButton.styleFrom(backgroundColor: const Color(0x88000000)),
                            icon: Icon(
                              _isLocked ? Icons.lock : Icons.lock_open,
                              color: _isLocked ? SakuraColors.pink : Colors.white,
                              size: 20,
                            ),
                          ),
                        ),
                      ),

                    // 7. 顶底渐变控制栏
                    AnimatedOpacity(
                      opacity: (_controlsVisible && !_isLocked && _panel == _PanelMode.none) ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 180),
                      child: IgnorePointer(
                        ignoring: !(_controlsVisible && !_isLocked && _panel == _PanelMode.none),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            // 顶栏
                            Container(
                              padding: EdgeInsets.fromLTRB(
                                widget.isFullscreen ? 14 : 4,
                                widget.isFullscreen ? 10 : 4,
                                widget.isFullscreen ? 14 : 6,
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
                                widget.isFullscreen ? 18 : 10,
                                12,
                                widget.isFullscreen ? 18 : 10,
                                widget.isFullscreen ? 12 : 6,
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
                                  ValueListenableBuilder<_ProgressSnapshot>(
                                    valueListenable: _progressNotifier,
                                    builder: (_, snap, __) {
                                      final disp = snap.isScrubbing ? snap.scrubPos : snap.position;
                                      final safeMs = snap.duration.inMilliseconds.clamp(1, 86400 * 10000);
                                      return BiliSeekBar(
                                        progress: disp.inMilliseconds / safeMs,
                                        buffered: snap.buffered.inMilliseconds / safeMs,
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
                                          widget.player.seek(latest.scrubPos);
                                          _progressNotifier.value = latest.copyWith(
                                            position: latest.scrubPos,
                                            isScrubbing: false,
                                          );
                                          _resetAutoHide();
                                        },
                                      );
                                    },
                                  ),
                                  Row(
                                    children: [
                                      IconButton(
                                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                        padding: EdgeInsets.zero,
                                        onPressed: () {
                                          widget.player.playOrPause();
                                          _resetAutoHide();
                                        },
                                        icon: Icon(
                                          _isPlaying ? Icons.pause : Icons.play_arrow,
                                          color: Colors.white,
                                          size: 22,
                                        ),
                                      ),
                                      if (widget.hasNextEpisode)
                                        IconButton(
                                          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                                          padding: EdgeInsets.zero,
                                          onPressed: () {
                                            widget.onNextEpisode();
                                            _resetAutoHide();
                                          },
                                          icon: const Icon(Icons.skip_next, color: Colors.white, size: 20),
                                        ),
                                      const SizedBox(width: 4),
                                      ValueListenableBuilder<_ProgressSnapshot>(
                                        valueListenable: _progressNotifier,
                                        builder: (_, snap, __) {
                                          final disp = snap.isScrubbing ? snap.scrubPos : snap.position;
                                          return Text(
                                            '${_formatDur(disp)} / ${_formatDur(snap.duration)}',
                                            style: const TextStyle(color: Color(0xEEFFFFFF), fontSize: 11),
                                          );
                                        },
                                      ),
                                      const Spacer(),
                                      _barButton(
                                        '画质',
                                        active: enhanceActive,
                                        onTap: () => _openPanel(_PanelMode.enhance),
                                      ),
                                      _barButton(
                                        _speed == 1.0 ? '倍速' : '${_speed}x',
                                        active: _speed != 1.0,
                                        onTap: () => _openPanel(_PanelMode.speed),
                                      ),
                                      if (widget.sources.isNotEmpty)
                                        _barButton(
                                          widget.sources.length > 1 ? '线路${widget.currentSourceIdx + 1}' : '线路',
                                          active: false,
                                          onTap: () => _openPanel(_PanelMode.sources),
                                        ),
                                      if (widget.isFullscreen && widget.episodes.isNotEmpty)
                                        _barButton(
                                          '选集',
                                          active: false,
                                          onTap: () => _openPanel(_PanelMode.episodes),
                                        ),
                                      IconButton(
                                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                        padding: EdgeInsets.zero,
                                        onPressed: () {
                                          widget.onToggleFullscreen();
                                          _resetAutoHide();
                                        },
                                        icon: Icon(
                                          widget.isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                                          color: Colors.white,
                                          size: 20,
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

                    // 8. 全屏 / Windows 桌面端右侧半透明侧边抽屉
                    if (_panel != _PanelMode.none)
                      Positioned(
                        top: 0,
                        bottom: 0,
                        right: 0,
                        width: 296,
                        child: Container(
                          color: const Color(0xEB11131B),
                          padding: const EdgeInsets.all(14),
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

  Widget _barButton(String text, {required bool active, required VoidCallback onTap}) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          child: Text(
            text,
            style: TextStyle(
              color: active ? SakuraColors.pink : Colors.white,
              fontSize: 12,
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
          _dragMode == _DragMode.brightness ? Icons.brightness_6 : Icons.volume_up,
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
        Text('${(_hudPercent * 100).round()}%', style: const TextStyle(color: Colors.white, fontSize: 12)),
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
                      widget.player.setRate(sp);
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
                  // 60帧平滑插帧卡片（iOS 走原生 VideoToolbox 直通，默认不注入 lavfi 防精简 libmpv 报错）
                  if (!Platform.isIOS) ...[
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
                      child: const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('iOS VideoToolbox 原生硬解已开启', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                          SizedBox(height: 3),
                          Text('当前使用 Apple 零拷贝硬解直通与音频主时钟同步，保障流畅播放与低发热。', style: TextStyle(color: SakuraColors.textSecondary, fontSize: 11)),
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
                  if (isDesktopPlatform) ...[
                    const SizedBox(height: 12),
                    Text(
                      '桌面快捷键：Space 暂停/播放 · ←/→ 快进退 ${_doubleTapStepSec}s · ↑/↓ 滚轮音量 · F 全屏 · N 下一集',
                      style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 11),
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

/// 辅助函数：将硬解、秒播缓存、秒跳 Seek、三端安全 60 帧插帧与 Anime4K 着色器写入 libmpv
///
/// 关键平台差异：
/// - iOS: media_kit_libs_ios_video 使用精简 libmpv + OpenGL ES 3.0 (TextureHW.swift)，
///   必须保留原生 hwdec=auto (VideoToolbox)、严守 video-sync=audio 且不下发 lavfi 滤镜，
///   默认关闭桌面级 Anime4K CNN GLSL，避免 OpenGL ES 着色器编译报错或误触发 cplayer error 断流。
/// - Windows: 使用 vo=libmpv 离屏渲染，严守 video-sync=audio（防止高刷屏 2x 加速），
///   60 帧插帧走内置 FFmpeg SIMD 滤镜 lavfi=[framerate=fps=60]。
/// - Android: 使用原生 SurfaceView (vo=gpu)，60 帧插帧走 video-sync=display-vdrop（不改变音频速度）+ GPU interpolation。
Future<void> applyMpvEnhancements(
  Player player, {
  required bool interpolationEnabled,
  required InterpolationMode interpolationMode,
  required Anime4kMode anime4kMode,
}) async {
  final platform = player.platform;
  if (platform is! NativePlayer) return;

  Future<void> safeSet(String k, String v) async {
    try {
      await platform.setProperty(k, v);
    } catch (_) {}
  }

  // 1) iOS 独立纯净安全管线（不破坏 NativeVideoController 的 VideoToolbox / EAGLContext）
  if (Platform.isIOS) {
    await safeSet('tls-verify', 'no');
    await safeSet('cache', 'yes');
    await safeSet('cache-pause-initial', 'no');
    await safeSet('demuxer-max-bytes', '32MiB');
    await safeSet('demuxer-max-back-bytes', '16MiB');
    await safeSet('demuxer-readahead-secs', '25');
    await safeSet('network-timeout', '15');
    await safeSet('hls-bitrate', 'max');
    await safeSet('hr-seek', 'no');
    await safeSet('framedrop', 'vo');
    await safeSet('video-sync', 'audio');
    await safeSet('video-timing-offset', '0');
    await safeSet('interpolation', 'no');
    await safeSet('vf', '');
    if (anime4kMode == Anime4kMode.off) {
      await safeSet('glsl-shaders', '');
    } else {
      final chain = await Anime4kShaders.buildShaderChain(anime4kMode);
      await safeSet('glsl-shaders', chain);
    }
    return;
  }

  // 2) Windows / Android 管线
  final isOffscreenVo = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
  final needsCopyHwdec = anime4kMode != Anime4kMode.off || (isOffscreenVo && interpolationEnabled);

  await safeSet('hwdec', needsCopyHwdec ? 'auto-copy-safe' : 'auto-safe');
  await safeSet('tls-verify', 'no');
  await safeSet('cache', 'yes');
  await safeSet('cache-pause-initial', 'no');
  await safeSet('demuxer-max-bytes', '48MiB');
  await safeSet('demuxer-max-back-bytes', '24MiB');
  await safeSet('demuxer-readahead-secs', '30');
  await safeSet('network-timeout', '15');
  await safeSet('hls-bitrate', 'max');
  await safeSet('hr-seek', 'no');
  await safeSet('framedrop', 'vo');
  await safeSet('vd-lavc-fast', 'yes');
  await safeSet('vd-lavc-threads', '0');

  if (isOffscreenVo) {
    await safeSet('interpolation', 'no');
    await safeSet('video-sync', 'audio');
    await safeSet('video-timing-offset', '0');
    if (interpolationEnabled) {
      final vf = interpolationMode == InterpolationMode.oversample
          ? 'lavfi=[framerate=fps=60:interp_start=64:interp_end=192:scene=12]'
          : 'lavfi=[framerate=fps=60:interp_start=0:interp_end=255:scene=12]';
      await safeSet('vf', vf);
    } else {
      await safeSet('vf', '');
    }
  } else {
    await safeSet('vf', '');
    if (interpolationEnabled) {
      await safeSet('video-sync', 'display-vdrop');
      await safeSet('interpolation', 'yes');
      await safeSet('tscale', interpolationMode.tscale);
    } else {
      await safeSet('interpolation', 'no');
      await safeSet('video-sync', 'audio');
    }
  }

  final chain = await Anime4kShaders.buildShaderChain(anime4kMode);
  await safeSet('glsl-shaders', chain);
}
