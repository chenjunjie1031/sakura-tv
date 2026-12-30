import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../models/models.dart';

class SakuraColors {
  static const bg = Color(0xFF0B0D14);
  static const surface = Color(0xFF131622);
  static const cardBg = Color(0xFF1A1F30);
  static const cardHover = Color(0xFF23293F);
  static const pink = Color(0xFFFF5C8D);
  static const pinkLight = Color(0xFFFF85AD);
  static const pinkDeep = Color(0xFFE63E73);
  static const pinkSoft = Color(0x2EFF5C8D);
  static const gold = Color(0xFFFFB84D);
  static const textPrimary = Color(0xFFF4F6FB);
  static const textSecondary = Color(0xFF9BA3B8);
  static const divider = Color(0xFF22283B);

  static const LinearGradient pinkGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFF7AA8), Color(0xFFFF4D82)],
  );
}

bool get isDesktopPlatform => Platform.isWindows || Platform.isMacOS || Platform.isLinux;
bool get isIosPlatform => Platform.isIOS;

/// 根据三端平台返回最贴合的页面路由（iOS 支持右滑手势 CupertinoPageRoute）
Route<T> adaptivePageRoute<T>(Widget page) {
  if (isIosPlatform) {
    return CupertinoPageRoute<T>(builder: (_) => page);
  }
  return MaterialPageRoute<T>(builder: (_) => page);
}

/// 跨端图片组件：无 Referer，自动内存+磁盘缓存 + 按需分辨率解码降内存，/cover/{id}-{hex}.jpg 404 时自动切兜底图
class SakuraCoverImage extends StatelessWidget {
  final String url;
  final String fallbackUrl;
  final BoxFit fit;
  final int? memCacheWidth;

  const SakuraCoverImage({
    super.key,
    required this.url,
    this.fallbackUrl = '',
    this.fit = BoxFit.cover,
    this.memCacheWidth = 420,
  });

  static const Map<String, String> _headers = {
    'User-Agent': SiteConstants.userAgent,
  };

  @override
  Widget build(BuildContext context) {
    if (url.isEmpty) {
      return Container(color: SakuraColors.cardBg);
    }
    return CachedNetworkImage(
      imageUrl: url,
      httpHeaders: _headers,
      fit: fit,
      memCacheWidth: memCacheWidth ?? 360,
      filterQuality: FilterQuality.medium,
      fadeInDuration: const Duration(milliseconds: 70),
      fadeOutDuration: Duration.zero,
      placeholder: (_, __) => Container(color: SakuraColors.cardBg),
      errorWidget: (_, __, ___) {
        if (fallbackUrl.isNotEmpty && fallbackUrl != url) {
          return CachedNetworkImage(
            imageUrl: fallbackUrl,
            httpHeaders: _headers,
            fit: fit,
            memCacheWidth: memCacheWidth ?? 360,
            filterQuality: FilterQuality.medium,
            fadeInDuration: const Duration(milliseconds: 70),
            fadeOutDuration: Duration.zero,
            placeholder: (_, __) => Container(color: SakuraColors.cardBg),
            errorWidget: (_, __, ___) => Container(
              color: SakuraColors.cardBg,
              alignment: Alignment.center,
              child: const Icon(Icons.broken_image_outlined, color: SakuraColors.textSecondary, size: 22),
            ),
          );
        }
        return Container(
          color: SakuraColors.cardBg,
          alignment: Alignment.center,
          child: const Icon(Icons.broken_image_outlined, color: SakuraColors.textSecondary, size: 22),
        );
      },
    );
  }
}

/// 番剧海报卡片（桌面端支持鼠标悬停边框高亮与指针手势，移动端支持点击波纹）
class AnimePosterCard extends StatefulWidget {
  final AnimeCard item;
  final VoidCallback onTap;

  const AnimePosterCard({super.key, required this.item, required this.onTap});

  @override
  State<AnimePosterCard> createState() => _AnimePosterCardState();
}

class _AnimePosterCardState extends State<AnimePosterCard> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          if (isDesktopPlatform) setState(() => _hovered = true);
        },
        onExit: (_) {
          if (_hovered) setState(() => _hovered = false);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) {
            if (!isDesktopPlatform) setState(() => _pressed = true);
          },
          onTapUp: (_) {
            if (_pressed) setState(() => _pressed = false);
          },
          onTapCancel: () {
            if (_pressed) setState(() => _pressed = false);
          },
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: _pressed ? 0.965 : 1.0,
            duration: const Duration(milliseconds: 90),
            curve: Curves.easeOut,
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: _hovered ? SakuraColors.pink : SakuraColors.divider,
                      width: _hovered ? 1.5 : 0.9,
                    ),
                    boxShadow: _hovered
                        ? const [BoxShadow(color: Color(0x38FF5C8D), blurRadius: 12, offset: Offset(0, 4))]
                        : const [BoxShadow(color: Color(0x28000000), blurRadius: 6, offset: Offset(0, 3))],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        SakuraCoverImage(
                          url: widget.item.cover,
                          fallbackUrl: widget.item.coverFallback,
                          memCacheWidth: 320,
                        ),
                        const Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height: 48,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.transparent, Color(0xD90B0D14)],
                              ),
                            ),
                          ),
                        ),
                        if (_hovered)
                          Center(
                            child: Container(
                              width: 36,
                              height: 36,
                              decoration: const BoxDecoration(
                                gradient: SakuraColors.pinkGradient,
                                shape: BoxShape.circle,
                                boxShadow: [BoxShadow(color: Color(0x66FF5C8D), blurRadius: 10)],
                              ),
                              child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22),
                            ),
                          ),
                        if (widget.item.categoryName.isNotEmpty)
                          Positioned(
                            top: 5,
                            left: 5,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xBF0E111B),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(color: const Color(0x22FFFFFF), width: 0.6),
                              ),
                              child: Text(
                                widget.item.categoryName,
                                style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w500),
                              ),
                            ),
                          ),
                        if (widget.item.note.isNotEmpty)
                          Positioned(
                            right: 6,
                            bottom: 5,
                            left: 6,
                            child: Text(
                              widget.item.note,
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w500),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _hovered ? SakuraColors.pink : SakuraColors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  height: 1.3,
                ),
              ),
            ],
          ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// 微光骨架屏 & 律动波浪（共享单 Ticker 驱动，全屏骨架零多动画开销）
// =============================================================================

class _ShimmerClockProvider extends InheritedWidget {
  final Animation<double> animation;
  const _ShimmerClockProvider({required this.animation, required super.child});

  static Animation<double>? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<_ShimmerClockProvider>()?.animation;
  }

  @override
  bool updateShouldNotify(covariant _ShimmerClockProvider oldWidget) => oldWidget.animation != animation;
}

class ShimmerScope extends StatefulWidget {
  final Widget child;
  const ShimmerScope({super.key, required this.child});

  @override
  State<ShimmerScope> createState() => _ShimmerScopeState();
}

class _ShimmerScopeState extends State<ShimmerScope> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1250),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: _ShimmerClockProvider(animation: _ctrl, child: widget.child),
    );
  }
}

class ShimmerBox extends StatelessWidget {
  final double? width;
  final double? height;
  final double radius;

  const ShimmerBox({super.key, this.width, this.height, this.radius = 8});

  @override
  Widget build(BuildContext context) {
    final shared = _ShimmerClockProvider.maybeOf(context);
    if (shared == null) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          color: const Color(0xFF1F2433),
        ),
      );
    }
    return AnimatedBuilder(
      animation: shared,
      builder: (_, __) {
        final v = shared.value * 2.0 - 0.5;
        return Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            gradient: LinearGradient(
              begin: Alignment(v - 0.6, -0.3),
              end: Alignment(v + 0.6, 0.3),
              colors: const [
                Color(0xFF1A1E2B),
                Color(0xFF282E42),
                Color(0xFF1A1E2B),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 5 柱樱花粉律动波浪（用于播放器缓冲提示，替代转圈）
class SakuraPulseWave extends StatefulWidget {
  final double barWidth;
  final double maxHeight;
  final Color color;

  const SakuraPulseWave({
    super.key,
    this.barWidth = 3.5,
    this.maxHeight = 18,
    this.color = SakuraColors.pink,
  });

  @override
  State<SakuraPulseWave> createState() => _SakuraPulseWaveState();
}

class _SakuraPulseWaveState extends State<SakuraPulseWave> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, __) {
          return SizedBox(
            height: widget.maxHeight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: List.generate(5, (i) {
                final phase = ((_ctrl.value + i * 0.16) % 1.0);
                final tri = phase < 0.5 ? (phase * 2.0) : ((1.0 - phase) * 2.0);
                final factor = 0.28 + 0.72 * tri;
                return Padding(
                  padding: EdgeInsets.only(right: i == 4 ? 0 : 4),
                  child: Container(
                    width: widget.barWidth,
                    height: widget.maxHeight * factor,
                    decoration: BoxDecoration(
                      color: widget.color,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                );
              }),
            ),
          );
        },
      ),
    );
  }
}

/// 播放器底部 2dp 樱花粉流动细光条
class SakuraFlowBar extends StatefulWidget {
  const SakuraFlowBar({super.key});

  @override
  State<SakuraFlowBar> createState() => _SakuraFlowBarState();
}

class _SakuraFlowBarState extends State<SakuraFlowBar> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1050),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, __) {
          final x = _ctrl.value * 1.7 - 0.35;
          return Container(
            height: 2,
            width: double.infinity,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                stops: [
                  (x - 0.25).clamp(0.0, 1.0),
                  x.clamp(0.0, 1.0),
                  (x + 0.25).clamp(0.0, 1.0),
                ],
                colors: const [Colors.transparent, SakuraColors.pink, Colors.transparent],
              ),
            ),
          );
        },
      ),
    );
  }
}

class HomeSkeleton extends StatelessWidget {
  const HomeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isWide = width >= 840;
    final cols = width >= 1200 ? 6 : isWide ? 5 : 3;
    final pad = isWide ? 20.0 : 14.0;

    return ShimmerScope(
      child: ListView(
        padding: EdgeInsets.fromLTRB(pad, 4, pad, 20),
        children: [
          if (isWide)
            SizedBox(
              height: 300,
              child: Row(
                children: [
                  const Expanded(child: ShimmerBox(height: 300, radius: 16)),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 280,
                    child: Column(
                      children: List.generate(
                        5,
                        (i) => Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(bottom: i == 4 ? 0 : 8),
                            child: const ShimmerBox(radius: 10),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            const ShimmerBox(height: 186, radius: 14),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: List.generate(
              isWide ? 8 : 4,
              (_) => const ShimmerBox(width: 78, height: 32, radius: 16),
            ),
          ),
          const SizedBox(height: 22),
          for (var r = 0; r < 2; r++) ...[
            const ShimmerBox(width: 104, height: 18, radius: 5),
            const SizedBox(height: 12),
            SizedBox(
              height: isWide ? 236 : 175,
              child: Row(
                children: List.generate(
                  cols,
                  (i) => Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: i == cols - 1 ? 0 : (isWide ? 14 : 10)),
                      child: const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: ShimmerBox(radius: 10)),
                          SizedBox(height: 6),
                          ShimmerBox(width: 96, height: 12, radius: 4),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
          ],
        ],
      ),
    );
  }
}

class PosterGridSkeleton extends StatelessWidget {
  final int crossAxisCount;
  const PosterGridSkeleton({super.key, this.crossAxisCount = 3});

  @override
  Widget build(BuildContext context) {
    return ShimmerScope(
      child: GridView.builder(
        padding: const EdgeInsets.all(14),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          childAspectRatio: 0.60,
          crossAxisSpacing: 12,
          mainAxisSpacing: 14,
        ),
        itemCount: crossAxisCount * 3,
        itemBuilder: (_, __) => const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: ShimmerBox(radius: 10)),
            SizedBox(height: 6),
            ShimmerBox(width: 90, height: 12, radius: 4),
          ],
        ),
      ),
    );
  }
}

class ListCardSkeleton extends StatelessWidget {
  final int count;
  const ListCardSkeleton({super.key, this.count = 5});

  @override
  Widget build(BuildContext context) {
    return ShimmerScope(
      child: ListView.separated(
        padding: const EdgeInsets.all(14),
        itemCount: count,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, __) => Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: SakuraColors.surface, borderRadius: BorderRadius.circular(12)),
          child: const Row(
            children: [
              ShimmerBox(width: 78, height: 108, radius: 8),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ShimmerBox(width: 160, height: 16, radius: 5),
                    SizedBox(height: 8),
                    ShimmerBox(width: 110, height: 14, radius: 4),
                    SizedBox(height: 10),
                    ShimmerBox(height: 12, radius: 4),
                    SizedBox(height: 6),
                    ShimmerBox(width: 180, height: 12, radius: 4),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DetailSkeleton extends StatelessWidget {
  const DetailSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return ShimmerScope(
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          const ShimmerBox(width: 210, height: 22, radius: 6),
          const SizedBox(height: 10),
          Row(
            children: List.generate(
              4,
              (i) => const Padding(
                padding: EdgeInsets.only(right: 6),
                child: ShimmerBox(width: 58, height: 20, radius: 4),
              ),
            ),
          ),
          const SizedBox(height: 12),
          const ShimmerBox(height: 12, radius: 4),
          const SizedBox(height: 6),
          const ShimmerBox(height: 12, radius: 4),
          const SizedBox(height: 6),
          const ShimmerBox(width: 200, height: 12, radius: 4),
          const SizedBox(height: 18),
          const ShimmerBox(width: 100, height: 18, radius: 5),
          const SizedBox(height: 10),
          for (var r = 0; r < 2; r++) ...[
            Row(
              children: List.generate(
                4,
                (i) => Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: i == 3 ? 0 : 8),
                    child: const ShimmerBox(height: 36, radius: 8),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}

class CenterErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const CenterErrorView({super.key, required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 14),
            ElevatedButton(
              onPressed: onRetry,
              style: ElevatedButton.styleFrom(
                backgroundColor: SakuraColors.pink,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              ),
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}
