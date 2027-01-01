import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import '../models/models.dart';
import '../services/user_library_store.dart';
import '../services/yhdmtv_repository.dart';
import '../state/app_state.dart';
import '../widgets/home_hero_spotlight.dart';
import '../widgets/sakura_widgets.dart';
import 'my_library_tab.dart';
import 'player_detail_page.dart';

/// 响应式三端主壳：
/// - Windows / 宽屏（>= 840px）：左侧常驻 NavigationRail 侧边导航栏 + 宽屏多列网格
/// - Android / iOS 移动端：底部 Material 3 NavigationBar + IndexedStack 保持全部 Tab 状态与滚动位置
class MainShellPage extends StatefulWidget {
  final SakuraAppState appState;

  const MainShellPage({super.key, required this.appState});

  @override
  State<MainShellPage> createState() => _MainShellPageState();
}

class _MainShellPageState extends State<MainShellPage> {
  SakuraAppState get vm => widget.appState;
  // 懒挂载 Tab 集合：启动只构建首页，减少首帧 60%+ Widget 与动画节点，访问后常驻保持滚动位置
  final Set<int> _mountedTabs = {0};
  final ScrollController _homeScrollCtrl = ScrollController();
  final ScrollController _libraryScrollCtrl = ScrollController();
  final ScrollController _rankScrollCtrl = ScrollController();
  DateTime? _lastBackPressedAt;

  @override
  void initState() {
    super.initState();
    vm.ensureHomeLoaded();
  }

  @override
  void dispose() {
    _homeScrollCtrl.dispose();
    _libraryScrollCtrl.dispose();
    _rankScrollCtrl.dispose();
    super.dispose();
  }

  void _scrollCurrentTabToTop(int idx) {
    final ctrl = switch (idx) {
      0 => _homeScrollCtrl,
      1 => _libraryScrollCtrl,
      2 => _rankScrollCtrl,
      _ => null,
    };
    if (ctrl != null && ctrl.hasClients && ctrl.offset > 0) {
      ctrl.animateTo(
        0,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _openAnime(
    int vid,
    int cid, {
    int episodeId = 0,
    int? positionMs,
    String title = '',
    String cover = '',
    String coverFallback = '',
  }) {
    Navigator.of(context).push(
      adaptivePageRoute(
        PlayerDetailPage(
          vodId: vid,
          categoryId: cid,
          initialEpisodeId: episodeId,
          initialPositionMs: positionMs,
          initialTitle: title,
          initialCover: cover,
          initialCoverFallback: coverFallback,
        ),
      ),
    );
  }

  void _openSearch() {
    Navigator.of(context).push(adaptivePageRoute(SearchPage(appState: vm)));
  }

  void _openTopic(int tid) {
    Navigator.of(context).push(adaptivePageRoute(TopicDetailPage(topicId: tid)));
  }

  void _openNews(int nid) {
    Navigator.of(context).push(adaptivePageRoute(NewsDetailPage(newsId: nid)));
  }

  void _jumpCategory(int catId) {
    vm.selectLibraryFilter(categoryId: catId, yearId: 0);
    vm.setMainTab(1);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: vm,
      builder: (_, __) {
        final width = MediaQuery.of(context).size.width;
        final isWide = width >= 840;
        _mountedTabs.add(vm.mainTab);

        final pages = IndexedStack(
          index: vm.mainTab,
          children: [
            _HomeTab(
              vm: vm,
              scrollController: _homeScrollCtrl,
              onOpenSearch: _openSearch,
              onOpenAnime: _openAnime,
              onJumpCategory: _jumpCategory,
              onJumpDiscover: () => vm.setMainTab(3),
              onJumpHistory: vm.openHistoryTab,
            ),
            _mountedTabs.contains(1)
                ? _LibraryTab(
                    vm: vm,
                    scrollController: _libraryScrollCtrl,
                    onOpenSearch: _openSearch,
                    onOpenAnime: _openAnime,
                  )
                : const SizedBox.shrink(),
            _mountedTabs.contains(2)
                ? _RankTab(
                    vm: vm,
                    scrollController: _rankScrollCtrl,
                    onOpenAnime: _openAnime,
                  )
                : const SizedBox.shrink(),
            _mountedTabs.contains(3)
                ? _DiscoverTab(vm: vm, onOpenAnime: _openAnime, onOpenTopic: _openTopic, onOpenNews: _openNews)
                : const SizedBox.shrink(),
            _mountedTabs.contains(4)
                ? MyLibraryTab(
                    vm: vm,
                    onOpenAnime: _openAnime,
                    onJumpHome: () => vm.setMainTab(0),
                    onJumpLibrary: () => vm.setMainTab(1),
                  )
                : const SizedBox.shrink(),
          ],
        );

        if (isWide) {
          final historyActive = vm.mainTab == 4 && vm.mySubTab == 1;
          // Windows 桌面 / 平板宽屏侧边栏布局（对标 B 站桌面客户端：追番主导航 + 历史播放快捷入口）
          return Scaffold(
            backgroundColor: SakuraColors.bg,
            body: Row(
              children: [
                NavigationRail(
                  selectedIndex: vm.mainTab,
                  onDestinationSelected: (idx) {
                    if (idx == 4) {
                      vm.openFollowTab();
                    } else {
                      vm.setMainTab(idx);
                    }
                  },
                  backgroundColor: SakuraColors.surface,
                  indicatorColor: SakuraColors.pinkSoft,
                  labelType: NavigationRailLabelType.all,
                  minWidth: 78,
                  leading: Padding(
                    padding: const EdgeInsets.only(top: 16, bottom: 20),
                    child: Column(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(color: const Color(0x44FF5C8D), width: 1),
                            boxShadow: const [
                              BoxShadow(color: Color(0x4DFF5C8D), blurRadius: 14, offset: Offset(0, 4)),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.asset(
                              'assets/icon/app_icon.png',
                              width: 44,
                              height: 44,
                              fit: BoxFit.cover,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        ),
                        const SizedBox(height: 7),
                        const Text(
                          '樱花TV',
                          style: TextStyle(
                            color: SakuraColors.textPrimary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  trailing: Expanded(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Tooltip(
                              message: '历史播放',
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: vm.openHistoryTab,
                                  child: Container(
                                    width: 56,
                                    padding: const EdgeInsets.symmetric(vertical: 7),
                                    decoration: BoxDecoration(
                                      color: historyActive ? SakuraColors.pinkSoft : Colors.transparent,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.history_rounded,
                                          size: 22,
                                          color: historyActive ? SakuraColors.pink : SakuraColors.textSecondary,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '历史',
                                          style: TextStyle(
                                            color: historyActive ? SakuraColors.pink : SakuraColors.textSecondary,
                                            fontSize: 11,
                                            fontWeight: historyActive ? FontWeight.bold : FontWeight.normal,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            IconButton(
                              tooltip: '搜索番剧',
                              onPressed: _openSearch,
                              icon: const Icon(Icons.search, color: SakuraColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  selectedIconTheme: const IconThemeData(color: SakuraColors.pink),
                  unselectedIconTheme: const IconThemeData(color: SakuraColors.textSecondary),
                  selectedLabelTextStyle: const TextStyle(color: SakuraColors.pink, fontSize: 11, fontWeight: FontWeight.bold),
                  unselectedLabelTextStyle: const TextStyle(color: SakuraColors.textSecondary, fontSize: 11),
                  destinations: const [
                    NavigationRailDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: Text('首页')),
                    NavigationRailDestination(icon: Icon(Icons.grid_view_outlined), selectedIcon: Icon(Icons.grid_view), label: Text('片库')),
                    NavigationRailDestination(icon: Icon(Icons.whatshot_outlined), selectedIcon: Icon(Icons.whatshot), label: Text('热榜')),
                    NavigationRailDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore), label: Text('发现')),
                    NavigationRailDestination(icon: Icon(Icons.subscriptions_outlined), selectedIcon: Icon(Icons.subscriptions), label: Text('追番')),
                  ],
                ),
                const VerticalDivider(width: 1, thickness: 1, color: SakuraColors.divider),
                Expanded(child: pages),
              ],
            ),
          );
        }

        // Android / iOS 移动端底部导航栏布局（支持点击当前 Tab 平滑回顶 + Android 双击防误退）
        return PopScope(
          canPop: !Platform.isAndroid,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop || !Platform.isAndroid) return;
            if (vm.mainTab != 0) {
              vm.setMainTab(0);
              return;
            }
            final now = DateTime.now();
            if (_lastBackPressedAt == null || now.difference(_lastBackPressedAt!) > const Duration(seconds: 2)) {
              _lastBackPressedAt = now;
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  const SnackBar(
                    content: Text('再按一次返回退出樱花TV'),
                    duration: Duration(milliseconds: 1800),
                  ),
                );
            } else {
              SystemNavigator.pop();
            }
          },
          child: Scaffold(
            backgroundColor: SakuraColors.bg,
            body: SafeArea(bottom: false, child: pages),
            bottomNavigationBar: DecoratedBox(
              decoration: const BoxDecoration(
                color: SakuraColors.surface,
                border: Border(top: BorderSide(color: SakuraColors.divider, width: 0.7)),
              ),
              child: NavigationBar(
                selectedIndex: vm.mainTab,
                onDestinationSelected: (idx) {
                  HapticFeedback.selectionClick();
                  if (idx == vm.mainTab) {
                    _scrollCurrentTabToTop(idx);
                  } else {
                    vm.setMainTab(idx);
                  }
                },
                backgroundColor: SakuraColors.surface,
                indicatorColor: SakuraColors.pinkSoft,
                height: 62,
                destinations: const [
                  NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home, color: SakuraColors.pink), label: '首页'),
                  NavigationDestination(icon: Icon(Icons.grid_view_outlined), selectedIcon: Icon(Icons.grid_view, color: SakuraColors.pink), label: '片库'),
                  NavigationDestination(icon: Icon(Icons.whatshot_outlined), selectedIcon: Icon(Icons.whatshot, color: SakuraColors.pink), label: '热榜'),
                  NavigationDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore, color: SakuraColors.pink), label: '发现'),
                  NavigationDestination(icon: Icon(Icons.subscriptions_outlined), selectedIcon: Icon(Icons.subscriptions, color: SakuraColors.pink), label: '追番'),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

int _responsiveGridCols(double width) {
  if (width >= 1200) return 6;
  if (width >= 960) return 5;
  if (width >= 680) return 4;
  return 3;
}

// =============================================================================
// Tab 1: 首页
// =============================================================================

class _HomeTab extends StatelessWidget {
  final SakuraAppState vm;
  final ScrollController scrollController;
  final VoidCallback onOpenSearch;
  final OpenAnimeWithProgress onOpenAnime;
  final ValueChanged<int> onJumpCategory;
  final VoidCallback onJumpDiscover;
  final VoidCallback onJumpHistory;

  const _HomeTab({
    required this.vm,
    required this.scrollController,
    required this.onOpenSearch,
    required this.onOpenAnime,
    required this.onJumpCategory,
    required this.onJumpDiscover,
    required this.onJumpHistory,
  });

  @override
  Widget build(BuildContext context) {
    final data = vm.homeData;
    final isWide = MediaQuery.of(context).size.width >= 840;
    final horizontalPad = isWide ? 20.0 : 14.0;

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(horizontalPad, 12, horizontalPad, 10),
          child: Row(
            children: [
              if (!isWide) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.asset(
                    'assets/icon/app_icon.png',
                    width: 28,
                    height: 28,
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
                const SizedBox(width: 8),
                const Text('樱花TV', style: TextStyle(color: SakuraColors.pink, fontSize: 19, fontWeight: FontWeight.w800)),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: onOpenSearch,
                    child: Container(
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: SakuraColors.surface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: SakuraColors.divider, width: 1),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.search_rounded, color: SakuraColors.pink, size: 18),
                          SizedBox(width: 10),
                          Text('搜索番剧、国漫、剧场版...', style: TextStyle(color: SakuraColors.textSecondary, fontSize: 13)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: data == null
              ? (vm.homeError != null
                  ? CenterErrorView(message: vm.homeError!, onRetry: () => vm.ensureHomeLoaded(forceRefresh: true))
                  : const HomeSkeleton())
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final contentWidth = constraints.maxWidth;
                    final posterCols = contentWidth >= 1420
                        ? 7
                        : contentWidth >= 1120
                            ? 6
                            : contentWidth >= 840
                                ? 5
                                : contentWidth >= 560
                                    ? 4
                                    : 3;
                    final continueCols = contentWidth >= 1220
                        ? 5
                        : contentWidth >= 900
                            ? 4
                            : contentWidth >= 600
                                ? 3
                                : 2;
                    final continueItems = vm.libraryStore.histories.take(continueCols).toList();

                    return RefreshIndicator(
                      color: SakuraColors.pink,
                      backgroundColor: SakuraColors.surface,
                      onRefresh: () => vm.ensureHomeLoaded(forceRefresh: true),
                      child: CustomScrollView(
                        controller: scrollController,
                        key: const PageStorageKey('home_scroll'),
                        scrollCacheExtent: const ScrollCacheExtent.pixels(720),
                        physics: isIosPlatform
                            ? const BouncingScrollPhysics()
                            : const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          if (data.banners.isNotEmpty)
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(horizontalPad, 4, horizontalPad, 0),
                              sliver: SliverToBoxAdapter(
                                child: HomeHeroSpotlight(
                                  banners: data.banners,
                                  isWide: isWide && contentWidth >= 780,
                                  onOpenBanner: (b) => onOpenAnime(
                                    b.id,
                                    b.categoryId,
                                    title: b.title,
                                    cover: b.imageUrl,
                                  ),
                                ),
                              ),
                            ),
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(horizontalPad, 16, horizontalPad, 4),
                            sliver: SliverToBoxAdapter(
                              child: isWide
                                  ? Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        _chip('今日更新', highlight: true, onTap: onJumpDiscover, inWrap: true),
                                        for (final cat in SiteConstants.categories)
                                          _chip(
                                            cat.name,
                                            highlight: false,
                                            onTap: () => onJumpCategory(cat.id),
                                            inWrap: true,
                                          ),
                                      ],
                                    )
                                  : SizedBox(
                                      height: 34,
                                      child: ListView(
                                        scrollDirection: Axis.horizontal,
                                        children: [
                                          _chip('今日更新', highlight: true, onTap: onJumpDiscover),
                                          for (final cat in SiteConstants.categories)
                                            _chip(cat.name, highlight: false, onTap: () => onJumpCategory(cat.id)),
                                        ],
                                      ),
                                    ),
                            ),
                          ),
                          if (continueItems.isNotEmpty) ...[
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(horizontalPad, 18, horizontalPad, 10),
                              sliver: SliverToBoxAdapter(
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Row(
                                      children: [
                                        Icon(Icons.history_rounded, color: SakuraColors.pink, size: 19),
                                        SizedBox(width: 7),
                                        Text(
                                          '继续观看',
                                          style: TextStyle(
                                            color: SakuraColors.textPrimary,
                                            fontSize: 16.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ],
                                    ),
                                    _sectionActionPill('全部历史 >', onJumpHistory),
                                  ],
                                ),
                              ),
                            ),
                            SliverPadding(
                              padding: EdgeInsets.symmetric(horizontal: horizontalPad),
                              sliver: SliverGrid(
                                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: continueCols,
                                  mainAxisExtent: isWide ? 168 : 154,
                                  crossAxisSpacing: 14,
                                  mainAxisSpacing: 14,
                                ),
                                delegate: SliverChildBuilderDelegate(
                                  (_, i) {
                                    final h = continueItems[i];
                                    return _ContinueWatchCard(
                                      item: h,
                                      onTap: () => onOpenAnime(
                                        h.vodId,
                                        h.categoryId,
                                        episodeId: h.episodeId,
                                        positionMs: h.isFinished ? 0 : h.positionMs,
                                        title: h.title,
                                        cover: h.cover,
                                        coverFallback: h.coverFallback,
                                      ),
                                      onRemove: () => vm.libraryStore.removeHistory(h.vodId, h.categoryId),
                                    );
                                  },
                                  childCount: continueItems.length,
                                ),
                              ),
                            ),
                          ],
                          for (final sec in data.sections)
                            if (sec.items.isNotEmpty) ...[
                              SliverPadding(
                                padding: EdgeInsets.fromLTRB(horizontalPad, 22, horizontalPad, 12),
                                sliver: SliverToBoxAdapter(
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Row(
                                        children: [
                                          Container(
                                            width: 3.5,
                                            height: 17,
                                            decoration: BoxDecoration(
                                              gradient: SakuraColors.pinkGradient,
                                              borderRadius: BorderRadius.circular(2),
                                            ),
                                          ),
                                          const SizedBox(width: 9),
                                          Text(
                                            sec.title,
                                            style: const TextStyle(
                                              color: SakuraColors.textPrimary,
                                              fontSize: 17,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (sec.categoryId != null)
                                        _sectionActionPill('查看更多 >', () => onJumpCategory(sec.categoryId!)),
                                    ],
                                  ),
                                ),
                              ),
                              SliverPadding(
                                padding: EdgeInsets.symmetric(horizontal: horizontalPad),
                                sliver: SliverGrid(
                                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: posterCols,
                                    childAspectRatio: 0.60,
                                    crossAxisSpacing: isWide ? 14 : 10,
                                    mainAxisSpacing: isWide ? 16 : 12,
                                  ),
                                  delegate: SliverChildBuilderDelegate(
                                    (_, i) {
                                      final it = sec.items[i];
                                      return AnimePosterCard(
                                        item: it,
                                        onTap: () => onOpenAnime(
                                          it.id,
                                          it.categoryId,
                                          title: it.title,
                                          cover: it.cover,
                                          coverFallback: it.coverFallback,
                                        ),
                                      );
                                    },
                                    childCount: math.min(sec.items.length, posterCols * 2),
                                  ),
                                ),
                              ),
                            ],
                          const SliverPadding(padding: EdgeInsets.only(bottom: 28)),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _sectionActionPill(String label, VoidCallback onTap) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4.5),
          decoration: BoxDecoration(
            color: SakuraColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: SakuraColors.divider, width: 0.9),
          ),
          child: Text(label, style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 11.5)),
        ),
      ),
    );
  }

  Widget _chip(
    String label, {
    required bool highlight,
    required VoidCallback onTap,
    bool inWrap = false,
  }) {
    final pill = MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: highlight ? SakuraColors.pinkSoft : SakuraColors.surface,
            borderRadius: BorderRadius.circular(17),
            border: Border.all(
              color: highlight ? SakuraColors.pink : SakuraColors.divider,
              width: 0.9,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: highlight ? SakuraColors.pink : SakuraColors.textPrimary,
              fontSize: 12.5,
              fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
    if (inWrap) {
      return UnconstrainedBox(child: pill);
    }
    return Padding(padding: const EdgeInsets.only(right: 8), child: pill);
  }
}

class _ContinueWatchCard extends StatefulWidget {
  final WatchHistoryItem item;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _ContinueWatchCard({
    required this.item,
    required this.onTap,
    required this.onRemove,
  });

  @override
  State<_ContinueWatchCard> createState() => _ContinueWatchCardState();
}

class _ContinueWatchCardState extends State<_ContinueWatchCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final h = widget.item;
    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          onLongPress: isDesktopPlatform
              ? null
              : () {
                  HapticFeedback.mediumImpact();
                  showModalBottomSheet<void>(
                    context: context,
                    backgroundColor: SakuraColors.surface,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                    ),
                    builder: (sheetCtx) => SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              h.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 15, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 10),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.play_arrow_rounded, color: SakuraColors.pink),
                              title: Text('继续观看 ${h.episodeName}', style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 14)),
                              onTap: () {
                                Navigator.of(sheetCtx).pop();
                                widget.onTap();
                              },
                            ),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.delete_outline_rounded, color: SakuraColors.textSecondary),
                              title: const Text('从继续观看移除', style: TextStyle(color: SakuraColors.textPrimary, fontSize: 14)),
                              onTap: () {
                                Navigator.of(sheetCtx).pop();
                                widget.onRemove();
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _hovered ? SakuraColors.pink : SakuraColors.divider,
                      width: _hovered ? 1.4 : 1,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        SakuraCoverImage(
                          url: h.cover,
                          fallbackUrl: h.coverFallback,
                          memCacheWidth: 460,
                        ),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x22000000), Color(0xCC0D0E14)],
                            ),
                          ),
                        ),
                        if (_hovered)
                          Positioned(
                            top: 5,
                            right: 5,
                            child: GestureDetector(
                              onTap: widget.onRemove,
                              child: Container(
                                width: 22,
                                height: 22,
                                decoration: const BoxDecoration(
                                  color: Color(0xB8000000),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.close, color: Colors.white, size: 13),
                              ),
                            ),
                          ),
                        Positioned(
                          left: 7,
                          right: 7,
                          bottom: 7,
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  h.episodeName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                h.isFinished ? '已看完' : formatWatchTimeMs(h.positionMs),
                                style: const TextStyle(color: Color(0xFFE5E7F0), fontSize: 10),
                              ),
                            ],
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: LinearProgressIndicator(
                            value: h.durationMs > 0 ? h.progressRatio : 0.08,
                            minHeight: 3,
                            backgroundColor: const Color(0x55FFFFFF),
                            valueColor: const AlwaysStoppedAnimation(SakuraColors.pink),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                h.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _hovered ? SakuraColors.pink : SakuraColors.textPrimary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '上次看到 · ${formatRelativeWatchedAt(h.watchedAtMs)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 10.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// Tab 2: 片库筛选
// =============================================================================

class _LibraryTab extends StatelessWidget {
  final SakuraAppState vm;
  final ScrollController scrollController;
  final VoidCallback onOpenSearch;
  final OpenAnimeWithProgress onOpenAnime;

  const _LibraryTab({
    required this.vm,
    required this.scrollController,
    required this.onOpenSearch,
    required this.onOpenAnime,
  });

  @override
  Widget build(BuildContext context) {
    final slice = vm.currentLibrarySlice;
    final cols = _responsiveGridCols(MediaQuery.of(context).size.width);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('全部片库', style: TextStyle(color: SakuraColors.textPrimary, fontSize: 18, fontWeight: FontWeight.bold)),
              IconButton(onPressed: onOpenSearch, icon: const Icon(Icons.search, color: SakuraColors.textPrimary)),
            ],
          ),
        ),
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            children: SiteConstants.categories.map((cat) {
              final on = cat.id == vm.selectedCategory;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => vm.selectLibraryFilter(categoryId: cat.id),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: on ? SakuraColors.pink : SakuraColors.cardBg,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        cat.name,
                        style: TextStyle(
                          color: on ? Colors.white : SakuraColors.textSecondary,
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
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 30,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            children: SiteConstants.years.map((y) {
              final on = y.id == vm.selectedYear;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => vm.selectLibraryFilter(yearId: y.id),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: on ? SakuraColors.pinkSoft : SakuraColors.surface,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(y.name, style: TextStyle(color: on ? SakuraColors.pink : SakuraColors.textSecondary, fontSize: 12)),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: slice == null
              ? (vm.libraryError != null
                  ? CenterErrorView(message: vm.libraryError!, onRetry: () => vm.ensureLibraryLoaded(forceRefresh: true))
                  : PosterGridSkeleton(crossAxisCount: cols))
              : RefreshIndicator(
                  color: SakuraColors.pink,
                  backgroundColor: SakuraColors.surface,
                  onRefresh: () => vm.ensureLibraryLoaded(forceRefresh: true),
                  child: CustomScrollView(
                    controller: scrollController,
                    key: const PageStorageKey('library_scroll'),
                    scrollCacheExtent: const ScrollCacheExtent.pixels(640),
                    physics: isIosPlatform ? const BouncingScrollPhysics() : const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                        sliver: SliverGrid(
                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: cols,
                            childAspectRatio: 0.60,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 14,
                          ),
                          delegate: SliverChildBuilderDelegate(
                            (_, i) {
                              final it = slice.items[i];
                              return AnimePosterCard(
                                item: it,
                                onTap: () => onOpenAnime(
                                  it.id,
                                  it.categoryId,
                                  title: it.title,
                                  cover: it.cover,
                                  coverFallback: it.coverFallback,
                                ),
                              );
                            },
                            childCount: slice.items.length,
                          ),
                        ),
                      ),
                          if (slice.page < slice.totalPages)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 16),
                                child: Center(
                                  child: ElevatedButton(
                                    onPressed: vm.libraryLoadingMore ? null : vm.loadMoreLibrary,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: SakuraColors.cardBg,
                                      foregroundColor: SakuraColors.pink,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                                    ),
                                    child: Text(vm.libraryLoadingMore ? '正在加载...' : '加载下一页 (${slice.page} / ${slice.totalPages})'),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
        ),
      ],
    );
  }
}

// =============================================================================
// Tab 3: 热榜
// =============================================================================

class _RankTab extends StatelessWidget {
  final SakuraAppState vm;
  final ScrollController scrollController;
  final OpenAnimeWithProgress onOpenAnime;

  const _RankTab({
    required this.vm,
    required this.scrollController,
    required this.onOpenAnime,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: Text('动漫热榜', style: TextStyle(color: SakuraColors.textPrimary, fontSize: 18, fontWeight: FontWeight.bold)),
        ),
        Expanded(
          child: vm.rankItems.isEmpty && vm.rankLoading
              ? const ListCardSkeleton()
              : vm.rankItems.isEmpty && vm.rankError != null
                  ? CenterErrorView(message: vm.rankError!, onRetry: () => vm.ensureRankLoaded(forceRefresh: true))
                  : RefreshIndicator(
                      color: SakuraColors.pink,
                      backgroundColor: SakuraColors.surface,
                      onRefresh: () => vm.ensureRankLoaded(forceRefresh: true),
                      child: ListView.separated(
                        controller: scrollController,
                        key: const PageStorageKey('rank_scroll'),
                        scrollCacheExtent: const ScrollCacheExtent.pixels(640),
                        physics: isIosPlatform ? const BouncingScrollPhysics() : const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(14),
                        itemCount: vm.rankItems.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (_, i) {
                          final r = vm.rankItems[i];
                          final badgeColor = switch (r.rank) {
                            1 => const Color(0xFFFF4D4F),
                            2 => const Color(0xFFFF8F1F),
                            3 => const Color(0xFFE6B800),
                            _ => const Color(0xCC222636),
                          };
                          return MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              onTap: () => onOpenAnime(
                                r.id,
                                r.categoryId,
                                title: r.title,
                                cover: r.cover,
                                coverFallback: r.coverFallback,
                              ),
                              child: Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(color: SakuraColors.surface, borderRadius: BorderRadius.circular(12)),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 78,
                                      height: 108,
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            SakuraCoverImage(url: r.cover, fallbackUrl: r.coverFallback, memCacheWidth: 260),
                                            Positioned(
                                              top: 0,
                                              left: 0,
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: badgeColor,
                                                  borderRadius: const BorderRadius.only(bottomRight: Radius.circular(6)),
                                                ),
                                                child: Text('TOP ${r.rank}', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 15, fontWeight: FontWeight.bold)),
                                          const SizedBox(height: 5),
                                          Row(
                                            children: [
                                              if (r.categoryName.isNotEmpty)
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                  decoration: BoxDecoration(color: SakuraColors.pinkSoft, borderRadius: BorderRadius.circular(4)),
                                                  child: Text(r.categoryName, style: const TextStyle(color: SakuraColors.pink, fontSize: 11)),
                                                ),
                                              if (r.note.isNotEmpty) ...[
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                  decoration: BoxDecoration(color: SakuraColors.cardBg, borderRadius: BorderRadius.circular(4)),
                                                  child: Text(r.note, style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 11)),
                                                ),
                                              ],
                                            ],
                                          ),
                                          if (r.heatReason.isNotEmpty) ...[
                                            const SizedBox(height: 5),
                                            Text(r.heatReason, style: const TextStyle(color: Color(0xFFFFB86C), fontSize: 12, fontWeight: FontWeight.w500)),
                                          ],
                                          if (r.metaSummary.isNotEmpty) ...[
                                            const SizedBox(height: 4),
                                            Text(r.metaSummary, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 11)),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }
}

// =============================================================================
// Tab 4: 发现（今日更新 / 系列专题 / 动漫资讯）
// =============================================================================

class _DiscoverTab extends StatelessWidget {
  final SakuraAppState vm;
  final OpenAnimeWithProgress onOpenAnime;
  final ValueChanged<int> onOpenTopic;
  final ValueChanged<int> onOpenNews;

  const _DiscoverTab({
    required this.vm,
    required this.onOpenAnime,
    required this.onOpenTopic,
    required this.onOpenNews,
  });

  @override
  Widget build(BuildContext context) {
    const titles = ['今日更新', '系列专题', '动漫资讯'];
    final cols = _responsiveGridCols(MediaQuery.of(context).size.width);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          child: Row(
            children: List.generate(titles.length, (idx) {
              final on = idx == vm.discoverSubTab;
              return Padding(
                padding: const EdgeInsets.only(right: 10),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => vm.setDiscoverSubTab(idx),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                      decoration: BoxDecoration(
                        color: on ? SakuraColors.pink : SakuraColors.cardBg,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Text(
                        titles[idx],
                        style: TextStyle(color: on ? Colors.white : SakuraColors.textSecondary, fontSize: 14, fontWeight: on ? FontWeight.bold : FontWeight.normal),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: vm.discoverSubTab,
            children: [
              // 今日更新
              vm.todayItems.isEmpty && vm.todayLoading
                  ? PosterGridSkeleton(crossAxisCount: cols)
                  : vm.todayItems.isEmpty && vm.todayError != null
                      ? CenterErrorView(message: vm.todayError!, onRetry: () => vm.ensureTodayLoaded(forceRefresh: true))
                      : RefreshIndicator(
                          color: SakuraColors.pink,
                          backgroundColor: SakuraColors.surface,
                          onRefresh: () => vm.ensureTodayLoaded(forceRefresh: true),
                          child: GridView.builder(
                            key: const PageStorageKey('today_scroll'),
                            scrollCacheExtent: const ScrollCacheExtent.pixels(640),
                            physics: isIosPlatform ? const BouncingScrollPhysics() : const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.all(14),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: cols,
                              childAspectRatio: 0.60,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 14,
                            ),
                            itemCount: vm.todayItems.length,
                            itemBuilder: (_, i) {
                              final it = vm.todayItems[i];
                              return AnimePosterCard(
                                item: it,
                                onTap: () => onOpenAnime(
                                  it.id,
                                  it.categoryId,
                                  title: it.title,
                                  cover: it.cover,
                                  coverFallback: it.coverFallback,
                                ),
                              );
                            },
                          ),
                        ),
              // 系列专题
              vm.topicItems.isEmpty && vm.topicLoading
                  ? const ListCardSkeleton()
                  : vm.topicItems.isEmpty && vm.topicError != null
                      ? CenterErrorView(message: vm.topicError!, onRetry: () => vm.ensureTopicsLoaded(forceRefresh: true))
                      : RefreshIndicator(
                          color: SakuraColors.pink,
                          backgroundColor: SakuraColors.surface,
                          onRefresh: () => vm.ensureTopicsLoaded(forceRefresh: true),
                          child: ListView.separated(
                            key: const PageStorageKey('topics_scroll'),
                            physics: isIosPlatform ? const BouncingScrollPhysics() : const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.all(14),
                            itemCount: vm.topicItems.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (_, i) {
                              final t = vm.topicItems[i];
                              return MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  onTap: () => onOpenTopic(t.id),
                                  child: Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(color: SakuraColors.surface, borderRadius: BorderRadius.circular(12)),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(child: Text(t.title, style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 15, fontWeight: FontWeight.bold))),
                                            if (t.workCount != null)
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                decoration: BoxDecoration(color: SakuraColors.pinkSoft, borderRadius: BorderRadius.circular(10)),
                                                child: Text('${t.workCount} 部作品', style: const TextStyle(color: SakuraColors.pink, fontSize: 11)),
                                              ),
                                          ],
                                        ),
                                        if (t.description.isNotEmpty) ...[
                                          const SizedBox(height: 6),
                                          Text(t.description, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12, height: 1.45)),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
              // 动漫资讯
              vm.newsItems.isEmpty && vm.newsLoading
                  ? const ListCardSkeleton()
                  : vm.newsItems.isEmpty && vm.newsError != null
                      ? CenterErrorView(message: vm.newsError!, onRetry: () => vm.ensureNewsLoaded(forceRefresh: true))
                      : RefreshIndicator(
                          color: SakuraColors.pink,
                          backgroundColor: SakuraColors.surface,
                          onRefresh: () => vm.ensureNewsLoaded(forceRefresh: true),
                          child: ListView.separated(
                            key: const PageStorageKey('news_scroll'),
                            physics: isIosPlatform ? const BouncingScrollPhysics() : const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.all(14),
                            itemCount: vm.newsItems.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (_, i) {
                              final n = vm.newsItems[i];
                              return MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: GestureDetector(
                                  onTap: () => onOpenNews(n.id),
                                  child: Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(color: SakuraColors.surface, borderRadius: BorderRadius.circular(12)),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(n.title, style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 14, fontWeight: FontWeight.w600, height: 1.4)),
                                        const SizedBox(height: 6),
                                        Row(
                                          children: [
                                            if (n.publishedAt.isNotEmpty)
                                              Text(n.publishedAt, style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 11)),
                                            if (n.views != null) ...[
                                              const SizedBox(width: 12),
                                              Text('${n.views} 阅读', style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 11)),
                                            ],
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
            ],
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// 独立页面：搜索页 / 专题详情 / 资讯详情
// =============================================================================

class SearchPage extends StatefulWidget {
  final SakuraAppState appState;
  const SearchPage({super.key, required this.appState});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  late final TextEditingController _ctrl = TextEditingController(text: widget.appState.searchQuery);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submitSearch(String raw) {
    final q = raw.trim();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus();
    UserLibraryStore.instance.addSearchHistory(q);
    widget.appState.doSearch(q);
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.appState;
    return ListenableBuilder(
      listenable: Listenable.merge([vm, UserLibraryStore.instance]),
      builder: (_, __) {
        final res = vm.searchResult;
        final recent = UserLibraryStore.instance.searchHistory;
        final hot = (vm.homeData?.hotKeywords.isNotEmpty == true)
            ? vm.homeData!.hotKeywords
            : const ['凡人修仙传', '吞噬星空', '斗破苍穹', '完美世界', '海贼王', '名侦探柯南', '鬼灭之刃', '仙逆'];

        return Scaffold(
          backgroundColor: SakuraColors.bg,
          body: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 8, 8, 8),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.arrow_back, color: SakuraColors.textPrimary),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _ctrl,
                          autofocus: !isDesktopPlatform && widget.appState.searchQuery.isEmpty,
                          style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 14),
                          textInputAction: TextInputAction.search,
                          onChanged: (_) => setState(() {}),
                          onSubmitted: _submitSearch,
                          decoration: InputDecoration(
                            hintText: '输入番剧名称（如 凡人修仙传 / 鬼灭）',
                            hintStyle: const TextStyle(color: SakuraColors.textSecondary, fontSize: 13),
                            filled: true,
                            fillColor: SakuraColors.surface,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: const BorderSide(color: SakuraColors.divider)),
                            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: const BorderSide(color: SakuraColors.pink)),
                            suffixIcon: _ctrl.text.isNotEmpty
                                ? IconButton(
                                    onPressed: () {
                                      _ctrl.clear();
                                      vm.clearSearch();
                                      setState(() {});
                                    },
                                    icon: const Icon(Icons.close, color: SakuraColors.textSecondary, size: 18),
                                  )
                                : null,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => _submitSearch(_ctrl.text),
                        child: const Text('搜索', style: TextStyle(color: SakuraColors.pink, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: vm.searchLoading
                      ? const ListCardSkeleton(count: 4)
                      : vm.searchError != null
                          ? CenterErrorView(message: vm.searchError!, onRetry: () => _submitSearch(_ctrl.text))
                          : res == null
                              ? SingleChildScrollView(
                                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                                  padding: const EdgeInsets.all(14),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      if (recent.isNotEmpty) ...[
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            const Text('最近搜索', style: TextStyle(color: SakuraColors.textPrimary, fontSize: 14, fontWeight: FontWeight.bold)),
                                            TextButton.icon(
                                              onPressed: UserLibraryStore.instance.clearSearchHistory,
                                              style: TextButton.styleFrom(
                                                foregroundColor: SakuraColors.textSecondary,
                                                padding: const EdgeInsets.symmetric(horizontal: 6),
                                                minimumSize: const Size(0, 28),
                                              ),
                                              icon: const Icon(Icons.delete_outline, size: 15),
                                              label: const Text('清空', style: TextStyle(fontSize: 12)),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: recent.map((kw) {
                                            return Container(
                                              decoration: BoxDecoration(
                                                color: SakuraColors.surface,
                                                borderRadius: BorderRadius.circular(16),
                                                border: Border.all(color: SakuraColors.divider, width: 0.8),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  GestureDetector(
                                                    onTap: () {
                                                      _ctrl.text = kw;
                                                      _submitSearch(kw);
                                                    },
                                                    child: Padding(
                                                      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                                                      child: Text(kw, style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 12)),
                                                    ),
                                                  ),
                                                  GestureDetector(
                                                    onTap: () => UserLibraryStore.instance.removeSearchHistory(kw),
                                                    child: const Padding(
                                                      padding: EdgeInsets.fromLTRB(2, 6, 8, 6),
                                                      child: Icon(Icons.close, size: 13, color: SakuraColors.textSecondary),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            );
                                          }).toList(),
                                        ),
                                        const SizedBox(height: 18),
                                      ],
                                      const Text('大家都在搜', style: TextStyle(color: SakuraColors.textPrimary, fontSize: 14, fontWeight: FontWeight.bold)),
                                      const SizedBox(height: 10),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: hot.map((kw) {
                                          return MouseRegion(
                                            cursor: SystemMouseCursors.click,
                                            child: GestureDetector(
                                              onTap: () {
                                                _ctrl.text = kw;
                                                _submitSearch(kw);
                                              },
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                                decoration: BoxDecoration(color: SakuraColors.cardBg, borderRadius: BorderRadius.circular(16)),
                                                child: Text(kw, style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 12)),
                                              ),
                                            ),
                                          );
                                        }).toList(),
                                      ),
                                    ],
                                  ),
                                )
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                                      child: Text(
                                        '共找到 ${res.total} 部作品${res.elapsedMs != null ? ' · 耗时 ${res.elapsedMs}ms' : ''}',
                                        style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12),
                                      ),
                                    ),
                                    Expanded(
                                      child: ListView.separated(
                                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                                        scrollCacheExtent: const ScrollCacheExtent.pixels(640),
                                        padding: const EdgeInsets.all(14),
                                        itemCount: vm.searchItems.length + (res.page < res.totalPages ? 1 : 0),
                                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                                        itemBuilder: (_, i) {
                                          if (i == vm.searchItems.length) {
                                            return Center(
                                              child: TextButton(
                                                onPressed: vm.searchLoadingMore
                                                    ? null
                                                    : () => vm.doSearch(vm.searchQuery, page: res.page + 1, append: true),
                                                child: Text(
                                                  vm.searchLoadingMore ? '正在加载...' : '加载更多 (${res.page}/${res.totalPages})',
                                                  style: const TextStyle(color: SakuraColors.pink),
                                                ),
                                              ),
                                            );
                                          }
                                          final it = vm.searchItems[i];
                                          return MouseRegion(
                                            cursor: SystemMouseCursors.click,
                                            child: GestureDetector(
                                              onTap: () => Navigator.of(context).push(
                                                adaptivePageRoute(
                                                  PlayerDetailPage(
                                                    vodId: it.id,
                                                    categoryId: it.categoryId,
                                                    initialTitle: it.title,
                                                    initialCover: it.cover,
                                                    initialCoverFallback: it.coverFallback,
                                                  ),
                                                ),
                                              ),
                                              child: Container(
                                                padding: const EdgeInsets.all(10),
                                                decoration: BoxDecoration(color: SakuraColors.surface, borderRadius: BorderRadius.circular(12)),
                                                child: Row(
                                                  children: [
                                                    SizedBox(
                                                      width: 80,
                                                      height: 112,
                                                      child: ClipRRect(
                                                        borderRadius: BorderRadius.circular(8),
                                                        child: SakuraCoverImage(url: it.cover, fallbackUrl: it.coverFallback, memCacheWidth: 260),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 12),
                                                    Expanded(
                                                      child: Column(
                                                        crossAxisAlignment: CrossAxisAlignment.start,
                                                        children: [
                                                          Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 15, fontWeight: FontWeight.bold)),
                                                          const SizedBox(height: 5),
                                                          Text(
                                                            [it.categoryName, it.year, it.region, it.note].where((e) => e.isNotEmpty).join(' · '),
                                                            style: const TextStyle(color: SakuraColors.pink, fontSize: 11),
                                                          ),
                                                          if (it.intro.isNotEmpty) ...[
                                                            const SizedBox(height: 5),
                                                            Text(it.intro, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12, height: 1.4)),
                                                          ],
                                                        ],
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class TopicDetailPage extends StatefulWidget {
  final int topicId;
  const TopicDetailPage({super.key, required this.topicId});

  @override
  State<TopicDetailPage> createState() => _TopicDetailPageState();
}

class _TopicDetailPageState extends State<TopicDetailPage> {
  TopicDetail? _detail;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
    });
    try {
      final d = await YhdmtvRepository.instance.getTopicDetail(widget.topicId);
      if (mounted) setState(() { _detail = d; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  Future<void> _loadMore() async {
    final cur = _detail;
    if (cur == null || _loadingMore || cur.page >= cur.totalPages) return;
    setState(() => _loadingMore = true);
    try {
      final next = await YhdmtvRepository.instance.getTopicDetail(widget.topicId, page: cur.page + 1);
      if (!mounted) return;
      final seen = <String>{for (final it in cur.items) '${it.id}_${it.categoryId}'};
      final merged = [...cur.items];
      for (final it in next.items) {
        if (seen.add('${it.id}_${it.categoryId}')) merged.add(it);
      }
      setState(() {
        _detail = TopicDetail(
          id: cur.id,
          title: cur.title.isNotEmpty ? cur.title : next.title,
          description: cur.description.isNotEmpty ? cur.description : next.description,
          page: next.page,
          totalPages: next.totalPages,
          items: merged,
        );
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cols = _responsiveGridCols(MediaQuery.of(context).size.width);
    final bottomSafe = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      backgroundColor: SakuraColors.bg,
      appBar: AppBar(
        backgroundColor: SakuraColors.bg,
        foregroundColor: SakuraColors.textPrimary,
        title: Text(_detail?.title ?? '专题合集', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      ),
      body: _loading
          ? PosterGridSkeleton(crossAxisCount: cols)
          : (_error != null || _detail == null)
              ? CenterErrorView(message: _error ?? '专题数据为空', onRetry: _load)
              : CustomScrollView(
                  physics: isIosPlatform ? const BouncingScrollPhysics() : const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    if (_detail!.description.isNotEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
                          child: Text(_detail!.description, style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12, height: 1.5)),
                        ),
                      ),
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(14, 14, 14, _detail!.page < _detail!.totalPages ? 8 : (18 + bottomSafe)),
                      sliver: SliverGrid(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          childAspectRatio: 0.60,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 14,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (_, i) {
                            final it = _detail!.items[i];
                            return AnimePosterCard(
                              item: it,
                              onTap: () => Navigator.of(context).push(
                                adaptivePageRoute(
                                  PlayerDetailPage(
                                    vodId: it.id,
                                    categoryId: it.categoryId,
                                    initialTitle: it.title,
                                    initialCover: it.cover,
                                    initialCoverFallback: it.coverFallback,
                                  ),
                                ),
                              ),
                            );
                          },
                          childCount: _detail!.items.length,
                        ),
                      ),
                    ),
                    if (_detail!.page < _detail!.totalPages)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(14, 8, 14, 20 + bottomSafe),
                          child: Center(
                            child: ElevatedButton(
                              onPressed: _loadingMore ? null : _loadMore,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: SakuraColors.cardBg,
                                foregroundColor: SakuraColors.pink,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                              ),
                              child: Text(_loadingMore ? '正在加载...' : '加载下一页 (${_detail!.page} / ${_detail!.totalPages})'),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
    );
  }
}

class NewsDetailPage extends StatefulWidget {
  final int newsId;
  const NewsDetailPage({super.key, required this.newsId});

  @override
  State<NewsDetailPage> createState() => _NewsDetailPageState();
}

class _NewsDetailPageState extends State<NewsDetailPage> {
  NewsDetail? _detail;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await YhdmtvRepository.instance.getNewsDetail(widget.newsId);
      if (mounted) setState(() { _detail = d; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: SakuraColors.bg,
      appBar: AppBar(
        backgroundColor: SakuraColors.bg,
        foregroundColor: SakuraColors.textPrimary,
        title: const Text('动漫资讯', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      ),
      body: _loading
          ? const ListCardSkeleton(count: 4)
          : (_error != null || _detail == null)
              ? CenterErrorView(message: _error ?? '资讯数据为空', onRetry: _load)
              : ListView(
                  physics: isIosPlatform ? const BouncingScrollPhysics() : const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(16, 16, 16, 20 + MediaQuery.paddingOf(context).bottom),
                  children: [
                    Text(_detail!.title, style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 18, fontWeight: FontWeight.bold, height: 1.4)),
                    if (_detail!.publishedAt.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(_detail!.publishedAt, style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12)),
                    ],
                    if (_detail!.mentionedVods.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const Text('文中关联番剧（点击直达观看）', style: TextStyle(color: SakuraColors.pink, fontSize: 13, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 175,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _detail!.mentionedVods.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 10),
                          itemBuilder: (_, i) {
                            final v = _detail!.mentionedVods[i];
                            return SizedBox(
                              width: 100,
                              child: AnimePosterCard(
                                item: v,
                                onTap: () => Navigator.of(context).push(
                                  adaptivePageRoute(
                                    PlayerDetailPage(
                                      vodId: v.id,
                                      categoryId: v.categoryId,
                                      initialTitle: v.title,
                                      initialCover: v.cover,
                                      initialCoverFallback: v.coverFallback,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    for (final p in _detail!.paragraphs) ...[
                      Text(p, style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 14, height: 1.65)),
                      const SizedBox(height: 12),
                    ],
                  ],
                ),
    );
  }
}
