import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/yhdmtv_repository.dart';
import '../state/app_state.dart';
import '../widgets/sakura_widgets.dart';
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

  @override
  void initState() {
    super.initState();
    vm.ensureHomeLoaded();
  }

  void _openAnime(int vid, int cid) {
    Navigator.of(context).push(adaptivePageRoute(PlayerDetailPage(vodId: vid, categoryId: cid)));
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

        final pages = IndexedStack(
          index: vm.mainTab,
          children: [
            _HomeTab(
              vm: vm,
              onOpenSearch: _openSearch,
              onOpenAnime: _openAnime,
              onJumpCategory: _jumpCategory,
              onJumpDiscover: () => vm.setMainTab(3),
            ),
            _LibraryTab(vm: vm, onOpenSearch: _openSearch, onOpenAnime: _openAnime),
            _RankTab(vm: vm, onOpenAnime: _openAnime),
            _DiscoverTab(vm: vm, onOpenAnime: _openAnime, onOpenTopic: _openTopic, onOpenNews: _openNews),
          ],
        );

        if (isWide) {
          // Windows 桌面 / 平板宽屏侧边栏布局
          return Scaffold(
            backgroundColor: SakuraColors.bg,
            body: Row(
              children: [
                NavigationRail(
                  selectedIndex: vm.mainTab,
                  onDestinationSelected: vm.setMainTab,
                  backgroundColor: SakuraColors.surface,
                  indicatorColor: SakuraColors.pinkSoft,
                  labelType: NavigationRailLabelType.all,
                  minWidth: 78,
                  leading: Padding(
                    padding: const EdgeInsets.only(top: 14, bottom: 18),
                    child: Column(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: SakuraColors.pinkSoft,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: SakuraColors.pink, width: 1.2),
                          ),
                          alignment: Alignment.center,
                          child: const Icon(Icons.play_arrow_rounded, color: SakuraColors.pink, size: 26),
                        ),
                        const SizedBox(height: 6),
                        const Text('樱花TV', style: TextStyle(color: SakuraColors.pink, fontSize: 12, fontWeight: FontWeight.w800)),
                      ],
                    ),
                  ),
                  trailing: Expanded(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 18),
                        child: IconButton(
                          tooltip: '搜索番剧',
                          onPressed: _openSearch,
                          icon: const Icon(Icons.search, color: SakuraColors.textSecondary),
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
                  ],
                ),
                const VerticalDivider(width: 1, thickness: 1, color: SakuraColors.divider),
                Expanded(child: pages),
              ],
            ),
          );
        }

        // Android / iOS 移动端底部导航栏布局
        return Scaffold(
          backgroundColor: SakuraColors.bg,
          body: SafeArea(bottom: false, child: pages),
          bottomNavigationBar: NavigationBar(
            selectedIndex: vm.mainTab,
            onDestinationSelected: vm.setMainTab,
            backgroundColor: SakuraColors.surface,
            indicatorColor: SakuraColors.pinkSoft,
            height: 64,
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home, color: SakuraColors.pink), label: '首页'),
              NavigationDestination(icon: Icon(Icons.grid_view_outlined), selectedIcon: Icon(Icons.grid_view, color: SakuraColors.pink), label: '片库'),
              NavigationDestination(icon: Icon(Icons.whatshot_outlined), selectedIcon: Icon(Icons.whatshot, color: SakuraColors.pink), label: '热榜'),
              NavigationDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore, color: SakuraColors.pink), label: '发现'),
            ],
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
  final VoidCallback onOpenSearch;
  final void Function(int vid, int cid) onOpenAnime;
  final ValueChanged<int> onJumpCategory;
  final VoidCallback onJumpDiscover;

  const _HomeTab({
    required this.vm,
    required this.onOpenSearch,
    required this.onOpenAnime,
    required this.onJumpCategory,
    required this.onJumpDiscover,
  });

  @override
  Widget build(BuildContext context) {
    final data = vm.homeData;
    final isWide = MediaQuery.of(context).size.width >= 840;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          child: Row(
            children: [
              if (!isWide) ...[
                const Text('樱花TV', style: TextStyle(color: SakuraColors.pink, fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: onOpenSearch,
                    child: Container(
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: SakuraColors.cardBg,
                        borderRadius: BorderRadius.circular(19),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.search, color: SakuraColors.textSecondary, size: 18),
                          SizedBox(width: 8),
                          Text('搜索番剧、国漫、剧场版...', style: TextStyle(color: SakuraColors.textSecondary, fontSize: 13)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (isWide) ...[
                const SizedBox(width: 8),
                IconButton(
                  tooltip: '刷新首页',
                  onPressed: () => vm.ensureHomeLoaded(forceRefresh: true),
                  icon: const Icon(Icons.refresh, color: SakuraColors.textSecondary),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: data == null && vm.homeLoading
              ? const HomeSkeleton()
              : data == null && vm.homeError != null
                  ? CenterErrorView(message: vm.homeError!, onRetry: () => vm.ensureHomeLoaded(forceRefresh: true))
                  : RefreshIndicator(
                      color: SakuraColors.pink,
                      backgroundColor: SakuraColors.surface,
                      onRefresh: () => vm.ensureHomeLoaded(forceRefresh: true),
                      child: ListView(
                        key: const PageStorageKey('home_scroll'),
                        physics: isIosPlatform ? const BouncingScrollPhysics() : const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.only(bottom: 20),
                        children: [
                          if (data!.banners.isNotEmpty)
                            SizedBox(
                              height: isWide ? 210 : 168,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                padding: const EdgeInsets.symmetric(horizontal: 14),
                                itemCount: data.banners.take(8).length,
                                separatorBuilder: (_, __) => const SizedBox(width: 12),
                                itemBuilder: (_, i) {
                                  final b = data.banners[i];
                                  return MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      onTap: () => onOpenAnime(b.id, b.categoryId),
                                      child: SizedBox(
                                        width: isWide ? 380 : 308,
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(14),
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              SakuraCoverImage(url: b.imageUrl, memCacheWidth: 960),
                                              Container(
                                                decoration: const BoxDecoration(
                                                  gradient: LinearGradient(
                                                    begin: Alignment.topCenter,
                                                    end: Alignment.bottomCenter,
                                                    colors: [Color(0x22000000), Color(0xDD0D0E14)],
                                                  ),
                                                ),
                                              ),
                                              Positioned(
                                                left: 12,
                                                right: 12,
                                                bottom: 12,
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      children: [
                                                        Container(
                                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                          decoration: BoxDecoration(color: SakuraColors.pink, borderRadius: BorderRadius.circular(4)),
                                                          child: Text(b.categoryName, style: const TextStyle(color: Colors.white, fontSize: 10)),
                                                        ),
                                                        if (b.note.isNotEmpty) ...[
                                                          const SizedBox(width: 6),
                                                          Container(
                                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                            decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(4)),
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
                                                      style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                                                    ),
                                                    if (b.desc.isNotEmpty)
                                                      Text(
                                                        b.desc,
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: const TextStyle(color: Color(0xFFD0D4E0), fontSize: 11),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          const SizedBox(height: 14),
                          SizedBox(
                            height: 36,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              children: [
                                _chip('今日更新', highlight: true, onTap: onJumpDiscover),
                                for (final cat in SiteConstants.categories)
                                  _chip(cat.name, highlight: false, onTap: () => onJumpCategory(cat.id)),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          for (final sec in data.sections) ...[
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(sec.title, style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 16, fontWeight: FontWeight.bold)),
                                  if (sec.categoryId != null)
                                    MouseRegion(
                                      cursor: SystemMouseCursors.click,
                                      child: GestureDetector(
                                        onTap: () => onJumpCategory(sec.categoryId!),
                                        child: const Text('更多 >', style: TextStyle(color: SakuraColors.textSecondary, fontSize: 12)),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            SizedBox(
                              height: isWide ? 225 : 196,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                padding: const EdgeInsets.symmetric(horizontal: 14),
                                itemCount: sec.items.take(16).length,
                                separatorBuilder: (_, __) => const SizedBox(width: 12),
                                itemBuilder: (_, i) {
                                  final it = sec.items[i];
                                  return SizedBox(
                                    width: isWide ? 132 : 112,
                                    child: AnimePosterCard(item: it, onTap: () => onOpenAnime(it.id, it.categoryId)),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 16),
                          ],
                        ],
                      ),
                    ),
        ),
      ],
    );
  }

  Widget _chip(String label, {required bool highlight, required VoidCallback onTap}) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: highlight ? SakuraColors.pinkSoft : SakuraColors.cardBg,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: highlight ? SakuraColors.pink : SakuraColors.textPrimary,
                fontSize: 12,
                fontWeight: highlight ? FontWeight.bold : FontWeight.normal,
              ),
            ),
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
  final VoidCallback onOpenSearch;
  final void Function(int vid, int cid) onOpenAnime;

  const _LibraryTab({required this.vm, required this.onOpenSearch, required this.onOpenAnime});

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
          child: slice == null && vm.libraryLoading
              ? PosterGridSkeleton(crossAxisCount: cols)
              : slice == null && vm.libraryError != null
                  ? CenterErrorView(message: vm.libraryError!, onRetry: () => vm.ensureLibraryLoaded(forceRefresh: true))
                  : RefreshIndicator(
                      color: SakuraColors.pink,
                      backgroundColor: SakuraColors.surface,
                      onRefresh: () => vm.ensureLibraryLoaded(forceRefresh: true),
                      child: CustomScrollView(
                        key: const PageStorageKey('library_scroll'),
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
                                  return AnimePosterCard(item: it, onTap: () => onOpenAnime(it.id, it.categoryId));
                                },
                                childCount: slice!.items.length,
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
  final void Function(int vid, int cid) onOpenAnime;

  const _RankTab({required this.vm, required this.onOpenAnime});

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
                        key: const PageStorageKey('rank_scroll'),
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
                              onTap: () => onOpenAnime(r.id, r.categoryId),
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
                                            SakuraCoverImage(url: r.cover, fallbackUrl: r.coverFallback),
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
  final void Function(int vid, int cid) onOpenAnime;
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
                              return AnimePosterCard(item: it, onTap: () => onOpenAnime(it.id, it.categoryId));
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

  @override
  Widget build(BuildContext context) {
    final vm = widget.appState;
    return ListenableBuilder(
      listenable: vm,
      builder: (_, __) {
        final res = vm.searchResult;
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
                          style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 14),
                          textInputAction: TextInputAction.search,
                          onSubmitted: (v) => vm.doSearch(v),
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
                                    },
                                    icon: const Icon(Icons.close, color: SakuraColors.textSecondary, size: 18),
                                  )
                                : null,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => vm.doSearch(_ctrl.text),
                        child: const Text('搜索', style: TextStyle(color: SakuraColors.pink, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: res == null && !vm.searchLoading
                      ? Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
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
                                        vm.doSearch(kw);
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
                      : vm.searchLoading
                          ? const ListCardSkeleton(count: 4)
                          : vm.searchError != null
                              ? CenterErrorView(message: vm.searchError!, onRetry: () => vm.doSearch(_ctrl.text))
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                                      child: Text(
                                        '共找到 ${res!.total} 部作品${res.elapsedMs != null ? ' · 耗时 ${res.elapsedMs}ms' : ''}',
                                        style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12),
                                      ),
                                    ),
                                    Expanded(
                                      child: ListView.separated(
                                        padding: const EdgeInsets.all(14),
                                        itemCount: vm.searchItems.length + (res.page < res.totalPages ? 1 : 0),
                                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                                        itemBuilder: (_, i) {
                                          if (i == vm.searchItems.length) {
                                            return Center(
                                              child: TextButton(
                                                onPressed: () => vm.doSearch(vm.searchQuery, page: res.page + 1, append: true),
                                                child: Text('加载更多 (${res.page}/${res.totalPages})', style: const TextStyle(color: SakuraColors.pink)),
                                              ),
                                            );
                                          }
                                          final it = vm.searchItems[i];
                                          return MouseRegion(
                                            cursor: SystemMouseCursors.click,
                                            child: GestureDetector(
                                              onTap: () => Navigator.of(context).push(
                                                adaptivePageRoute(PlayerDetailPage(vodId: it.id, categoryId: it.categoryId)),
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
                                                        child: SakuraCoverImage(url: it.cover, fallbackUrl: it.coverFallback),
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
      final d = await YhdmtvRepository.instance.getTopicDetail(widget.topicId);
      if (mounted) setState(() { _detail = d; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cols = _responsiveGridCols(MediaQuery.of(context).size.width);
    return Scaffold(
      backgroundColor: SakuraColors.bg,
      appBar: AppBar(
        backgroundColor: SakuraColors.bg,
        foregroundColor: SakuraColors.textPrimary,
        title: Text(_detail?.title ?? '专题合集', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      ),
      body: _loading
          ? PosterGridSkeleton(crossAxisCount: cols)
          : _error != null
              ? CenterErrorView(message: _error!, onRetry: _load)
              : CustomScrollView(
                  slivers: [
                    if (_detail!.description.isNotEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
                          child: Text(_detail!.description, style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12, height: 1.5)),
                        ),
                      ),
                    SliverPadding(
                      padding: const EdgeInsets.all(14),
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
                                adaptivePageRoute(PlayerDetailPage(vodId: it.id, categoryId: it.categoryId)),
                              ),
                            );
                          },
                          childCount: _detail!.items.length,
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
          : _error != null
              ? CenterErrorView(message: _error!, onRetry: _load)
              : ListView(
                  padding: const EdgeInsets.all(16),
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
                                  adaptivePageRoute(PlayerDetailPage(vodId: v.id, categoryId: v.categoryId)),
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
