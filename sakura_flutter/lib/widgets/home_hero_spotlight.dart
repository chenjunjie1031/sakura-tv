import 'dart:async';
import 'package:flutter/material.dart';
import '../models/models.dart';
import 'sakura_widgets.dart';

/// B 站 / 旗舰桌面客户端同款首页 Hero 轮播焦点舞台：
/// - 宽屏桌面端（>= 840px）：左 70% 高清大剧照焦点舞台 + 右 30% 精选目录（悬停即刻切换大剧照，点击直接播放）
/// - 移动端竖屏（< 840px）：单张完整圆角轮播舞台 + 左右切换与底部指示点，彻底告别半张裁切
class HomeHeroSpotlight extends StatefulWidget {
  final List<BannerItem> banners;
  final bool isWide;
  final ValueChanged<BannerItem> onOpenBanner;

  const HomeHeroSpotlight({
    super.key,
    required this.banners,
    required this.isWide,
    required this.onOpenBanner,
  });

  @override
  State<HomeHeroSpotlight> createState() => _HomeHeroSpotlightState();
}

class _HomeHeroSpotlightState extends State<HomeHeroSpotlight> {
  int _index = 0;
  bool _hovered = false;
  bool _userDraggingMobile = false;
  Timer? _autoTimer;
  late final PageController _mobilePageCtrl;

  List<BannerItem> get _items => widget.banners.take(6).toList();

  @override
  void initState() {
    super.initState();
    _mobilePageCtrl = PageController(initialPage: 0);
    _startAutoPlay();
  }

  @override
  void didUpdateWidget(covariant HomeHeroSpotlight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_index >= _items.length && _items.isNotEmpty) {
      _index = 0;
      if (_mobilePageCtrl.hasClients) {
        _mobilePageCtrl.jumpToPage(0);
      }
    } else if (oldWidget.isWide != widget.isWide && !widget.isWide && _items.isNotEmpty) {
      final targetPage = _index.clamp(0, _items.length - 1);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _mobilePageCtrl.hasClients) {
          _mobilePageCtrl.jumpToPage(targetPage);
        }
      });
    }
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _mobilePageCtrl.dispose();
    super.dispose();
  }

  void _startAutoPlay() {
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _hovered || _userDraggingMobile || _items.length <= 1) return;
      final next = (_index + 1) % _items.length;
      if (!widget.isWide && _mobilePageCtrl.hasClients) {
        _mobilePageCtrl.animateToPage(
          next,
          duration: const Duration(milliseconds: 360),
          curve: Curves.easeOutCubic,
        );
      } else {
        setState(() => _index = next);
      }
    });
  }

  void _selectIndex(int i) {
    if (i < 0 || i >= _items.length) return;
    if (!widget.isWide && _mobilePageCtrl.hasClients) {
      _mobilePageCtrl.animateToPage(
        i,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
      return;
    }
    if (_index != i) {
      setState(() => _index = i);
    }
  }

  void _step(int delta) {
    if (_items.isEmpty) return;
    setState(() => _index = (_index + delta + _items.length) % _items.length);
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (items.isEmpty) return const SizedBox.shrink();
    final current = items[_index.clamp(0, items.length - 1)];

    if (!widget.isWide) {
      return _buildMobileStage(items, current);
    }

    return RepaintBoundary(
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Container(
          height: 300,
          decoration: BoxDecoration(
            color: SakuraColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _hovered ? const Color(0x66FF5C8D) : SakuraColors.divider,
              width: 1,
            ),
            boxShadow: const [
              BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 8)),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: [
              // 左侧主焦点大剧照（占 70%）
              Expanded(
                flex: 7,
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => widget.onOpenBanner(current),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 320),
                          switchInCurve: Curves.easeOut,
                          switchOutCurve: Curves.easeIn,
                          child: SizedBox.expand(
                            key: ValueKey('${current.id}_${current.imageUrl}'),
                            child: SakuraCoverImage(
                              url: current.imageUrl,
                              memCacheWidth: 1280,
                            ),
                          ),
                        ),
                        // 电影感左下+右侧柔和融合暗幕
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x180B0D14), Color(0x440B0D14), Color(0xEA0B0D14)],
                              stops: [0.0, 0.48, 1.0],
                            ),
                          ),
                        ),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [Color(0x660B0D14), Colors.transparent, Color(0xAA131622)],
                              stops: [0.0, 0.55, 1.0],
                            ),
                          ),
                        ),
                        // 左下角剧集信息 + 立即播放按钮
                        Positioned(
                          left: 24,
                          right: 24,
                          bottom: 22,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      gradient: SakuraColors.pinkGradient,
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      current.categoryName.isNotEmpty ? current.categoryName : '精选番剧',
                                      style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                  if (current.note.isNotEmpty) ...[
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: const Color(0xB80B0D14),
                                        borderRadius: BorderRadius.circular(5),
                                        border: Border.all(color: const Color(0x33FFFFFF), width: 0.7),
                                      ),
                                      child: Text(
                                        current.note,
                                        style: const TextStyle(color: Colors.white, fontSize: 10.5),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 9),
                              Text(
                                current.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.2,
                                  shadows: [Shadow(color: Color(0x88000000), blurRadius: 8)],
                                ),
                              ),
                              if (current.desc.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 540),
                                  child: Text(
                                    current.desc,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Color(0xFFD6DCEB), fontSize: 12.5, height: 1.4),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 14),
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                    decoration: BoxDecoration(
                                      gradient: SakuraColors.pinkGradient,
                                      borderRadius: BorderRadius.circular(20),
                                      boxShadow: const [
                                        BoxShadow(color: Color(0x55FF5C8D), blurRadius: 12, offset: Offset(0, 4)),
                                      ],
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.play_arrow_rounded, color: Colors.white, size: 19),
                                        SizedBox(width: 4),
                                        Text(
                                          '立即播放',
                                          style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Spacer(),
                                  if (items.length > 1) ...[
                                    _arrowButton(Icons.chevron_left_rounded, () => _step(-1)),
                                    const SizedBox(width: 8),
                                    _arrowButton(Icons.chevron_right_rounded, () => _step(1)),
                                  ],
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

              // 右侧 B 站同款精选推荐目录（占 30%，悬停即切左侧大剧照）
              Container(
                width: 280,
                decoration: const BoxDecoration(
                  color: SakuraColors.surface,
                  border: Border(left: BorderSide(color: SakuraColors.divider)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                      child: Row(
                        children: [
                          Container(
                            width: 3,
                            height: 13,
                            decoration: BoxDecoration(
                              gradient: SakuraColors.pinkGradient,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(width: 7),
                          const Text(
                            '精选推荐',
                            style: TextStyle(color: SakuraColors.textPrimary, fontSize: 13, fontWeight: FontWeight.w700),
                          ),
                          const Spacer(),
                          Text(
                            '${_index + 1} / ${items.length}',
                            style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        children: List.generate(items.length, (i) {
                          final it = items[i];
                          final active = i == _index;
                          return Expanded(
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              onEnter: (_) => _selectIndex(i),
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => widget.onOpenBanner(it),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14),
                                  decoration: BoxDecoration(
                                    color: active ? const Color(0x26FF5C8D) : Colors.transparent,
                                    border: Border(
                                      left: BorderSide(
                                        color: active ? SakuraColors.pink : Colors.transparent,
                                        width: 3,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              it.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: active ? SakuraColors.pinkLight : SakuraColors.textPrimary,
                                                fontSize: 12.5,
                                                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                                              ),
                                            ),
                                            if (it.note.isNotEmpty || it.categoryName.isNotEmpty)
                                              Text(
                                                [it.categoryName, it.note].where((e) => e.isNotEmpty).join(' · '),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: active ? const Color(0xCCFFD2E0) : SakuraColors.textSecondary,
                                                  fontSize: 10.5,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      if (active)
                                        const Icon(Icons.play_circle_filled_rounded, color: SakuraColors.pink, size: 17),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _arrowButton(IconData icon, VoidCallback onTap) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: const Color(0xA80B0D14),
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0x44FFFFFF), width: 0.8),
          ),
          child: Icon(icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }

  Widget _buildMobileStage(List<BannerItem> items, BannerItem current) {
    return RepaintBoundary(
      child: Container(
        height: 194,
        decoration: BoxDecoration(
          color: SakuraColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: SakuraColors.divider, width: 0.8),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n is ScrollStartNotification && n.dragDetails != null) {
                  _userDraggingMobile = true;
                } else if (n is ScrollEndNotification) {
                  _userDraggingMobile = false;
                }
                return false;
              },
              child: PageView.builder(
                controller: _mobilePageCtrl,
                physics: isIosPlatform ? const BouncingScrollPhysics() : const PageScrollPhysics(),
                itemCount: items.length,
                onPageChanged: (i) {
                  if (mounted && _index != i) {
                    setState(() => _index = i);
                  }
                },
                itemBuilder: (_, i) {
                  final b = items[i];
                  return GestureDetector(
                    onTap: () => widget.onOpenBanner(b),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        SakuraCoverImage(url: b.imageUrl, memCacheWidth: 960),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x14000000), Color(0x440B0D14), Color(0xEB0B0D14)],
                              stops: [0.0, 0.5, 1.0],
                            ),
                          ),
                        ),
                        Positioned(
                          left: 12,
                          right: 12,
                          bottom: 24,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (b.categoryName.isNotEmpty)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        gradient: SakuraColors.pinkGradient,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        b.categoryName,
                                        style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                  if (b.note.isNotEmpty) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0x99000000),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(b.note, style: const TextStyle(color: Colors.white, fontSize: 10)),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 5),
                              Text(
                                b.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  shadows: [Shadow(color: Color(0x88000000), blurRadius: 6)],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            if (items.length > 1)
              Positioned(
                left: 0,
                right: 0,
                bottom: 8,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(items.length, (i) {
                    final on = i == _index;
                    return GestureDetector(
                      onTap: () => _selectIndex(i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        height: 4,
                        width: on ? 18 : 5,
                        decoration: BoxDecoration(
                          color: on ? SakuraColors.pink : const Color(0x66FFFFFF),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    );
                  }),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
