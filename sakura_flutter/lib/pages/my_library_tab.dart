import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import '../models/models.dart';
import '../services/user_library_store.dart';
import '../state/app_state.dart';
import '../widgets/sakura_widgets.dart';

typedef OpenAnimeWithProgress = void Function(
  int vodId,
  int categoryId, {
  int episodeId,
  int? positionMs,
  String title,
  String cover,
  String coverFallback,
});

/// B 站桌面端 / 移动端风格「我的追番 + 历史播放」专属页：
/// - 顶部分段标签：我的追番 (N) / 历史播放 (M) + 快捷搜索框 + 批量管理 + 清空历史
/// - 追番页：支持 B 站三态筛选（全部 / 在看 / 想看 / 已看）、观看进度联动、状态一键切换与续播
/// - 历史页：按「今天 / 昨天 / 近 7 天 / 更早」时间轴分组，带 16:10 封面进度条、相对时间、一键追番与续播
class MyLibraryTab extends StatefulWidget {
  final SakuraAppState vm;
  final OpenAnimeWithProgress onOpenAnime;
  final VoidCallback onJumpHome;
  final VoidCallback onJumpLibrary;

  const MyLibraryTab({
    super.key,
    required this.vm,
    required this.onOpenAnime,
    required this.onJumpHome,
    required this.onJumpLibrary,
  });

  @override
  State<MyLibraryTab> createState() => _MyLibraryTabState();
}

class _MyLibraryTabState extends State<MyLibraryTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _keyword = '';
  bool _editMode = false;
  final Set<String> _selectedKeys = {};

  UserLibraryStore get _store => widget.vm.libraryStore;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _switchSubTab(int idx) {
    if (widget.vm.mySubTab == idx) return;
    setState(() {
      _editMode = false;
      _selectedKeys.clear();
    });
    widget.vm.setMySubTab(idx);
  }

  void _toggleEditMode() {
    setState(() {
      _editMode = !_editMode;
      _selectedKeys.clear();
    });
  }

  void _toggleSelectKey(String key) {
    setState(() {
      if (!_selectedKeys.add(key)) {
        _selectedKeys.remove(key);
      }
    });
  }

  Future<void> _confirmClearAllHistory() async {
    if (_store.histories.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: SakuraColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text('清空观看历史', style: TextStyle(color: SakuraColors.textPrimary, fontSize: 16, fontWeight: FontWeight.bold)),
        content: Text(
          '确定要清空全部 ${_store.histories.length} 条历史播放记录吗？清空后无法恢复。',
          style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消', style: TextStyle(color: SakuraColors.textSecondary)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: SakuraColors.pink,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            ),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
    if (ok == true) {
      _store.clearHistory();
      setState(() {
        _editMode = false;
        _selectedKeys.clear();
      });
    }
  }

  void _deleteSelected(bool isHistoryTab, Set<String> visibleKeys) {
    final targetKeys = _selectedKeys.intersection(visibleKeys);
    if (targetKeys.isEmpty) return;
    if (isHistoryTab) {
      _store.removeHistoriesByKeys(targetKeys);
    } else {
      _store.removeFollowsByKeys(targetKeys);
    }
    setState(() {
      _selectedKeys.removeAll(targetKeys);
      _selectedKeys.retainAll(visibleKeys);
      _editMode = false;
    });
  }

  void _openFromFollow(FollowAnimeItem item, WatchHistoryItem? hist) {
    widget.onOpenAnime(
      item.vodId,
      item.categoryId,
      episodeId: hist?.episodeId ?? 0,
      positionMs: (hist != null && !hist.isFinished) ? hist.positionMs : null,
      title: item.title,
      cover: item.cover,
      coverFallback: item.coverFallback,
    );
  }

  void _openFromHistory(WatchHistoryItem item) {
    widget.onOpenAnime(
      item.vodId,
      item.categoryId,
      episodeId: item.episodeId,
      positionMs: item.isFinished ? 0 : item.positionMs,
      title: item.title,
      cover: item.cover,
      coverFallback: item.coverFallback,
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isWide = width >= 840;
    final isHistoryTab = widget.vm.mySubTab == 1;

    final follows = _store.queryFollows(status: widget.vm.followFilter, keyword: _keyword);
    final histories = _store.queryHistories(keyword: _keyword);
    final activeKeys = isHistoryTab ? histories.map((e) => e.key).toList() : follows.map((e) => e.key).toList();
    final activeKeySet = activeKeys.toSet();
    final visibleSelectedCount = _selectedKeys.intersection(activeKeySet).length;
    final allVisibleSelected = activeKeys.isNotEmpty && visibleSelectedCount == activeKeys.length;

    return Column(
      children: [
        // 顶栏：B 站双分区标签 + 搜索 + 批量管理
        Container(
          padding: EdgeInsets.fromLTRB(isWide ? 20 : 14, 12, isWide ? 20 : 14, 10),
          decoration: const BoxDecoration(
            color: SakuraColors.bg,
            border: Border(bottom: BorderSide(color: SakuraColors.divider)),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  _topTabButton(
                    label: '我的追番',
                    count: _store.follows.length,
                    selected: !isHistoryTab,
                    compact: width < 390,
                    onTap: () => _switchSubTab(0),
                  ),
                  SizedBox(width: width < 390 ? 12 : 22),
                  _topTabButton(
                    label: '历史播放',
                    count: _store.histories.length,
                    selected: isHistoryTab,
                    compact: width < 390,
                    onTap: () => _switchSubTab(1),
                  ),
                  const Spacer(),
                  if (isWide) ...[
                    SizedBox(
                      width: 240,
                      height: 34,
                      child: _buildFilterSearchBox(isHistoryTab),
                    ),
                    const SizedBox(width: 10),
                  ],
                  if (activeKeys.isNotEmpty)
                    TextButton.icon(
                      onPressed: _toggleEditMode,
                      style: TextButton.styleFrom(
                        foregroundColor: _editMode ? SakuraColors.pink : SakuraColors.textSecondary,
                        padding: EdgeInsets.symmetric(horizontal: width < 390 ? 6 : 10, vertical: 6),
                        minimumSize: const Size(0, 32),
                      ),
                      icon: Icon(_editMode ? Icons.close : Icons.checklist_rounded, size: 16),
                      label: Text(_editMode ? '完成' : '管理', style: const TextStyle(fontSize: 12)),
                    ),
                  if (isHistoryTab && _store.histories.isNotEmpty && !_editMode)
                    TextButton.icon(
                      onPressed: _confirmClearAllHistory,
                      style: TextButton.styleFrom(
                        foregroundColor: SakuraColors.textSecondary,
                        padding: EdgeInsets.symmetric(horizontal: width < 390 ? 6 : 10, vertical: 6),
                        minimumSize: const Size(0, 32),
                      ),
                      icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                      label: const Text('清空', style: TextStyle(fontSize: 12)),
                    ),
                ],
              ),
              if (!isWide) ...[
                const SizedBox(height: 10),
                SizedBox(height: 34, child: _buildFilterSearchBox(isHistoryTab)),
              ],
              // 批量管理操作栏
              if (_editMode) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: SakuraColors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: SakuraColors.divider),
                  ),
                  child: Row(
                    children: [
                      Text(
                        '已选择 $visibleSelectedCount / ${activeKeys.length} 项',
                        style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 12, fontWeight: FontWeight.w500),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: activeKeys.isEmpty
                            ? null
                            : () {
                                setState(() {
                                  if (allVisibleSelected) {
                                    _selectedKeys.removeAll(activeKeySet);
                                  } else {
                                    _selectedKeys
                                      ..clear()
                                      ..addAll(activeKeys);
                                  }
                                });
                              },
                        child: Text(
                          allVisibleSelected ? '取消全选' : '全选当前',
                          style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12),
                        ),
                      ),
                      const SizedBox(width: 6),
                      ElevatedButton.icon(
                        onPressed: visibleSelectedCount == 0 ? null : () => _deleteSelected(isHistoryTab, activeKeySet),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: SakuraColors.pink,
                          disabledBackgroundColor: const Color(0x33FF5C8D),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          minimumSize: const Size(0, 30),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        ),
                        icon: const Icon(Icons.delete_outline, size: 15),
                        label: Text(isHistoryTab ? '删除记录' : '取消追番', style: const TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),

        // 内容区
        Expanded(
          child: isHistoryTab
              ? _buildHistoryView(histories, width)
              : _buildFollowView(follows, width),
        ),
      ],
    );
  }

  Widget _topTabButton({
    required String label,
    required int count,
    required bool selected,
    bool compact = false,
    required VoidCallback onTap,
  }) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: selected ? SakuraColors.textPrimary : SakuraColors.textSecondary,
                    fontSize: compact ? 15 : 17,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                  ),
                ),
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: selected ? SakuraColors.pinkSoft : SakuraColors.cardBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      color: selected ? SakuraColors.pink : SakuraColors.textSecondary,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              height: 3,
              width: selected ? 40 : 0,
              decoration: BoxDecoration(
                color: SakuraColors.pink,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterSearchBox(bool isHistoryTab) {
    return TextField(
      controller: _searchCtrl,
      onChanged: (v) => setState(() => _keyword = v),
      style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 12),
      decoration: InputDecoration(
        hintText: isHistoryTab ? '筛选历史番剧或集数...' : '筛选已追番剧...',
        hintStyle: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12),
        prefixIcon: const Icon(Icons.search, size: 16, color: SakuraColors.textSecondary),
        suffixIcon: _keyword.isNotEmpty
            ? IconButton(
                padding: EdgeInsets.zero,
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() => _keyword = '');
                },
                icon: const Icon(Icons.close, size: 15, color: SakuraColors.textSecondary),
              )
            : null,
        filled: true,
        fillColor: SakuraColors.cardBg,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(17), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(17),
          borderSide: const BorderSide(color: SakuraColors.pink, width: 1),
        ),
      ),
    );
  }

  // ===========================================================================
  // 子页 1：B 站风格我的追番（全部 / 在看 / 想看 / 已看）
  // ===========================================================================

  Widget _buildFollowView(List<FollowAnimeItem> items, double width) {
    final isWide = width >= 840;
    final cols = width >= 1220 ? 3 : (width >= 760 ? 2 : 1);

    return Column(
      children: [
        // 三态筛选胶囊行
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: isWide ? 20 : 14, vertical: 8),
            children: [
              _followStatusChip(null, '全部', _store.countByStatus(null)),
              _followStatusChip(FollowStatus.watching, '在看', _store.countByStatus(FollowStatus.watching)),
              _followStatusChip(FollowStatus.want, '想看', _store.countByStatus(FollowStatus.want)),
              _followStatusChip(FollowStatus.watched, '已看', _store.countByStatus(FollowStatus.watched)),
            ],
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? _buildEmptyState(
                  icon: Icons.favorite_border_rounded,
                  title: _keyword.isNotEmpty
                      ? '没有匹配的追番记录'
                      : (widget.vm.followFilter == null
                          ? '还没有追番记录'
                          : '「${widget.vm.followFilter!.label}」分类暂无番剧'),
                  subtitle: _keyword.isNotEmpty
                      ? '换个关键词试试吧'
                      : '在播放页点击「+ 追番」即可收藏番剧，自动同步观看集数与进度',
                  actionLabel: _keyword.isNotEmpty ? '清空筛选' : '去片库找番',
                  onAction: () {
                    if (_keyword.isNotEmpty) {
                      _searchCtrl.clear();
                      setState(() => _keyword = '');
                    } else {
                      widget.onJumpLibrary();
                    }
                  },
                )
              : GridView.builder(
                  key: const PageStorageKey('my_follows_grid'),
                  scrollCacheExtent: const ScrollCacheExtent.pixels(640),
                  physics: isIosPlatform ? const BouncingScrollPhysics() : const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(isWide ? 20 : 14, 4, isWide ? 20 : 14, 24),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    mainAxisExtent: 146,
                  ),
                  itemCount: items.length,
                  itemBuilder: (_, i) {
                    final item = items[i];
                    final hist = _store.getHistory(item.vodId, item.categoryId);
                    return _FollowAnimeCard(
                      item: item,
                      history: hist,
                      editMode: _editMode,
                      selected: _selectedKeys.contains(item.key),
                      onTap: () {
                        if (_editMode) {
                          _toggleSelectKey(item.key);
                        } else {
                          _openFromFollow(item, hist);
                        }
                      },
                      onLongPress: isDesktopPlatform
                          ? null
                          : () {
                              HapticFeedback.mediumImpact();
                              setState(() {
                                _editMode = true;
                                _selectedKeys.add(item.key);
                              });
                            },
                      onChangeStatus: (st) {
                        _store.setFollowStatus(
                          vodId: item.vodId,
                          categoryId: item.categoryId,
                          status: st,
                        );
                      },
                      onRemove: () => _store.removeFollow(item.vodId, item.categoryId),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _followStatusChip(FollowStatus? status, String label, int count) {
    final on = widget.vm.followFilter == status;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.vm.setFollowFilter(status),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? SakuraColors.pinkSoft : SakuraColors.cardBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: on ? SakuraColors.pink : Colors.transparent),
            ),
            child: Text(
              '$label ($count)',
              style: TextStyle(
                color: on ? SakuraColors.pink : SakuraColors.textSecondary,
                fontSize: 12,
                fontWeight: on ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // 子页 2：B 站风格历史播放（时间轴分组 + 16:10 封面进度条）
  // ===========================================================================

  Widget _buildHistoryView(List<WatchHistoryItem> items, double width) {
    if (items.isEmpty) {
      return _buildEmptyState(
        icon: Icons.history_rounded,
        title: _keyword.isNotEmpty ? '没有找到相关历史记录' : '暂无历史播放记录',
        subtitle: _keyword.isNotEmpty
            ? '试试搜索其他番剧名称'
            : '观看任意番剧后将自动记录播放位置，下次打开秒速续播',
        actionLabel: _keyword.isNotEmpty ? '清空筛选' : '去首页看番',
        onAction: () {
          if (_keyword.isNotEmpty) {
            _searchCtrl.clear();
            setState(() => _keyword = '');
          } else {
            widget.onJumpHome();
          }
        },
      );
    }

    final isWide = width >= 840;
    final cols = width >= 1220 ? 3 : (width >= 760 ? 2 : 1);
    final now = DateTime.now();

    // 按时间分组（今天 / 昨天 / 近 7 天 / 更早），保持时间倒序
    final groups = <String, List<WatchHistoryItem>>{};
    for (final h in items) {
      final g = historyTimeGroupLabel(h.watchedAtMs, now: now);
      (groups[g] ??= []).add(h);
    }

    final slivers = <Widget>[];
    final hPad = isWide ? 20.0 : 14.0;
    for (final entry in groups.entries) {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(hPad, 16, hPad, 10),
            child: Row(
              children: [
                Container(
                  width: 3.5,
                  height: 15,
                  decoration: BoxDecoration(
                    color: SakuraColors.pink,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  entry.key,
                  style: const TextStyle(
                    color: SakuraColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${entry.value.length} 条',
                  style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              mainAxisExtent: 112,
            ),
            delegate: SliverChildBuilderDelegate(
              (_, i) {
                final h = entry.value[i];
                final followed = _store.isFollowed(h.vodId, h.categoryId);
                return _HistoryAnimeCard(
                  item: h,
                  isFollowed: followed,
                  editMode: _editMode,
                  selected: _selectedKeys.contains(h.key),
                  now: now,
                  onTap: () {
                    if (_editMode) {
                      _toggleSelectKey(h.key);
                    } else {
                      _openFromHistory(h);
                    }
                  },
                  onLongPress: isDesktopPlatform
                      ? null
                      : () {
                          HapticFeedback.mediumImpact();
                          setState(() {
                            _editMode = true;
                            _selectedKeys.add(h.key);
                          });
                        },
                  onToggleFollow: () {
                    _store.toggleFollow(
                      vodId: h.vodId,
                      categoryId: h.categoryId,
                      categoryName: h.categoryName,
                      title: h.title,
                      cover: h.cover,
                      coverFallback: h.coverFallback,
                    );
                  },
                  onDelete: () => _store.removeHistory(h.vodId, h.categoryId),
                );
              },
              childCount: entry.value.length,
            ),
          ),
        ),
      );
    }
    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 28)));

    return CustomScrollView(
      key: const PageStorageKey('my_history_scroll'),
      scrollCacheExtent: const ScrollCacheExtent.pixels(640),
      physics: isIosPlatform ? const BouncingScrollPhysics() : const AlwaysScrollableScrollPhysics(),
      slivers: slivers,
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String subtitle,
    required String actionLabel,
    required VoidCallback onAction,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: SakuraColors.surface,
                shape: BoxShape.circle,
                border: Border.all(color: SakuraColors.divider),
              ),
              child: Icon(icon, color: SakuraColors.pink, size: 32),
            ),
            const SizedBox(height: 14),
            Text(title, style: const TextStyle(color: SakuraColors.textPrimary, fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 12)),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: onAction,
              style: ElevatedButton.styleFrom(
                backgroundColor: SakuraColors.pink,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              ),
              child: Text(actionLabel, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// B 站风格追番卡片
// =============================================================================

class _FollowAnimeCard extends StatefulWidget {
  final FollowAnimeItem item;
  final WatchHistoryItem? history;
  final bool editMode;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<FollowStatus> onChangeStatus;
  final VoidCallback onRemove;

  const _FollowAnimeCard({
    required this.item,
    required this.history,
    required this.editMode,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    required this.onChangeStatus,
    required this.onRemove,
  });

  @override
  State<_FollowAnimeCard> createState() => _FollowAnimeCardState();
}

class _FollowAnimeCardState extends State<_FollowAnimeCard> {
  bool _hovered = false;

  Color get _statusColor => switch (widget.item.status) {
        FollowStatus.watching => SakuraColors.pink,
        FollowStatus.want => const Color(0xFF4BA3FF),
        FollowStatus.watched => const Color(0xFF3CC88C),
      };

  @override
  Widget build(BuildContext context) {
    final h = widget.history;
    final hasProgress = h != null && (h.episodeName.isNotEmpty || h.positionMs > 0);

    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: SakuraColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: widget.selected
                    ? SakuraColors.pink
                    : (_hovered ? const Color(0x88FF5C8D) : SakuraColors.divider),
                width: widget.selected ? 1.5 : 1,
              ),
            ),
            child: Row(
            children: [
              // 3:4 海报封面
              SizedBox(
                width: 90,
                height: 124,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      SakuraCoverImage(
                        url: widget.item.cover,
                        fallbackUrl: widget.item.coverFallback,
                        memCacheWidth: 320,
                      ),
                      if (widget.item.categoryName.isNotEmpty)
                        Positioned(
                          top: 4,
                          left: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: const Color(0xB810121A),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              widget.item.categoryName,
                              style: const TextStyle(color: Colors.white, fontSize: 9),
                            ),
                          ),
                        ),
                      if (h != null && h.durationMs > 0)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: LinearProgressIndicator(
                            value: h.progressRatio,
                            minHeight: 3,
                            backgroundColor: const Color(0x88000000),
                            valueColor: const AlwaysStoppedAnimation(SakuraColors.pink),
                          ),
                        ),
                      if (widget.editMode)
                        Positioned(
                          top: 5,
                          right: 5,
                          child: _SelectionBadge(selected: widget.selected),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // 右侧信息
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            widget.item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _hovered ? SakuraColors.pink : SakuraColors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        if (!widget.editMode)
                          PopupMenuButton<String>(
                            tooltip: '修改追番状态',
                            color: SakuraColors.cardBg,
                            padding: EdgeInsets.zero,
                            onSelected: (val) {
                              if (val == '__remove__') {
                                widget.onRemove();
                              } else {
                                widget.onChangeStatus(FollowStatus.fromName(val));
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
                                        st == widget.item.status ? Icons.check_circle : Icons.circle_outlined,
                                        size: 15,
                                        color: st == widget.item.status ? SakuraColors.pink : SakuraColors.textSecondary,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        '标记为「${st.label}」',
                                        style: TextStyle(
                                          color: st == widget.item.status ? SakuraColors.pink : SakuraColors.textPrimary,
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
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                              decoration: BoxDecoration(
                                color: _statusColor.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: _statusColor.withValues(alpha: 0.5), width: 0.8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    widget.item.status.label,
                                    style: TextStyle(color: _statusColor, fontSize: 10, fontWeight: FontWeight.bold),
                                  ),
                                  Icon(Icons.arrow_drop_down, size: 14, color: _statusColor),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    if (widget.item.statusNote.isNotEmpty || widget.item.year.isNotEmpty)
                      Text(
                        [widget.item.year, widget.item.statusNote].where((e) => e.isNotEmpty).join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 11),
                      ),
                    const SizedBox(height: 6),
                    Text(
                      hasProgress
                          ? (h.isFinished
                              ? '已看完 ${h.episodeName}'
                              : '看到 ${h.episodeName} ${formatWatchTimeMs(h.positionMs)}')
                          : '尚未观看 · 点击开始播放',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: hasProgress ? SakuraColors.pink : SakuraColors.textSecondary,
                        fontSize: 11.5,
                        fontWeight: hasProgress ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                    const Spacer(),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                          decoration: BoxDecoration(
                            color: SakuraColors.pinkSoft,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.play_arrow_rounded, color: SakuraColors.pink, size: 15),
                              const SizedBox(width: 2),
                              Text(
                                hasProgress ? '继续观看' : '立即观看',
                                style: const TextStyle(color: SakuraColors.pink, fontSize: 11, fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        if (h != null)
                          Text(
                            formatRelativeWatchedAt(h.watchedAtMs),
                            style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 10.5),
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
    );
  }
}

// =============================================================================
// B 站风格历史播放卡片（16:10 封面 + 樱花粉进度条 + 相对时间 + 一键追番/删除）
// =============================================================================

class _HistoryAnimeCard extends StatefulWidget {
  final WatchHistoryItem item;
  final bool isFollowed;
  final bool editMode;
  final bool selected;
  final DateTime now;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback onToggleFollow;
  final VoidCallback onDelete;

  const _HistoryAnimeCard({
    required this.item,
    required this.isFollowed,
    required this.editMode,
    required this.selected,
    required this.now,
    required this.onTap,
    this.onLongPress,
    required this.onToggleFollow,
    required this.onDelete,
  });

  @override
  State<_HistoryAnimeCard> createState() => _HistoryAnimeCardState();
}

class _HistoryAnimeCardState extends State<_HistoryAnimeCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final h = widget.item;
    final durLabel = h.durationMs > 0
        ? '${formatWatchTimeMs(h.positionMs)} / ${formatWatchTimeMs(h.durationMs)}'
        : formatWatchTimeMs(h.positionMs);

    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: SakuraColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: widget.selected
                    ? SakuraColors.pink
                    : (_hovered ? const Color(0x88FF5C8D) : SakuraColors.divider),
                width: widget.selected ? 1.5 : 1,
              ),
            ),
            child: Row(
            children: [
              // 16:10 视频封面 + 底部进度条（小屏自适应收窄防挤压标题）
              SizedBox(
                width: MediaQuery.sizeOf(context).width < 390 ? 124 : 146,
                height: 92,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      SakuraCoverImage(
                        url: h.cover,
                        fallbackUrl: h.coverFallback,
                        memCacheWidth: 420,
                      ),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Color(0xB8000000)],
                            stops: [0.45, 1.0],
                          ),
                        ),
                      ),
                      if (_hovered && !widget.editMode)
                        Center(
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: const BoxDecoration(
                              color: Color(0xAAFF5C8D),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22),
                          ),
                        ),
                      Positioned(
                        right: 5,
                        bottom: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: const Color(0xB8000000),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            h.isFinished ? '已看完' : durLabel,
                            style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w500),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: h.durationMs > 0 ? h.progressRatio : 0.08,
                          minHeight: 3,
                          backgroundColor: const Color(0x66FFFFFF),
                          valueColor: const AlwaysStoppedAnimation(SakuraColors.pink),
                        ),
                      ),
                      if (widget.editMode)
                        Positioned(
                          top: 5,
                          left: 5,
                          child: _SelectionBadge(selected: widget.selected),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 11),
              // 右侧标题、集数、时间与操作
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      h.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _hovered ? SakuraColors.pink : SakuraColors.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      h.durationMs > 0
                          ? (h.isFinished
                              ? '${h.episodeName} · 已看完'
                              : '${h.episodeName} · 已看 ${h.progressPercent}%')
                          : h.episodeName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: SakuraColors.pink, fontSize: 11.5, fontWeight: FontWeight.w500),
                    ),
                    const Spacer(),
                    Row(
                      children: [
                        const Icon(Icons.access_time_rounded, size: 12, color: SakuraColors.textSecondary),
                        const SizedBox(width: 3),
                        Expanded(
                          child: Text(
                            formatRelativeWatchedAt(h.watchedAtMs, now: widget.now),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: SakuraColors.textSecondary, fontSize: 10.5),
                          ),
                        ),
                        if (!widget.editMode) ...[
                          GestureDetector(
                            onTap: widget.onToggleFollow,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: widget.isFollowed ? SakuraColors.pinkSoft : SakuraColors.cardBg,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                widget.isFollowed ? '已追番' : '+ 追番',
                                style: TextStyle(
                                  color: widget.isFollowed ? SakuraColors.pink : SakuraColors.textSecondary,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: '删除此条历史',
                            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                            padding: EdgeInsets.zero,
                            onPressed: widget.onDelete,
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 16,
                              color: _hovered ? SakuraColors.textPrimary : SakuraColors.textSecondary,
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
        ),
      ),
      ),
    );
  }
}

class _SelectionBadge extends StatelessWidget {
  final bool selected;
  const _SelectionBadge({required this.selected});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: selected ? SakuraColors.pink : const Color(0x99000000),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 1.4),
      ),
      child: selected ? const Icon(Icons.check, color: Colors.white, size: 13) : null,
    );
  }
}
