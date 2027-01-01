import 'package:flutter/foundation.dart';
import '../models/models.dart';
import '../services/user_library_store.dart';
import '../services/yhdmtv_repository.dart';

class LibrarySlice {
  final int page;
  final int totalPages;
  final List<AnimeCard> items;
  const LibrarySlice({required this.page, required this.totalPages, required this.items});
}

/// 全局常驻状态（跨三端），保存所有页面数据、分页进度、筛选与搜索状态，
/// 配合 IndexedStack 保持各 Tab 滚动位置，看番返回与切 Tab 均为 0ms 零转圈瞬回。
class SakuraAppState extends ChangeNotifier {
  final _repo = YhdmtvRepository.instance;
  final UserLibraryStore libraryStore = UserLibraryStore.instance;
  bool _disposed = false;

  SakuraAppState() {
    libraryStore.addListener(_onLibraryStoreChanged);
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _onLibraryStoreChanged() {
    _safeNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    libraryStore.removeListener(_onLibraryStoreChanged);
    super.dispose();
  }

  int mainTab = 0;
  int discoverSubTab = 0;
  int mySubTab = 0; // 0: 我的追番, 1: 历史播放
  FollowStatus? followFilter;

  void setMainTab(int idx) {
    if (mainTab == idx) return;
    mainTab = idx;
    notifyListeners();
    if (idx == 0) ensureHomeLoaded();
    if (idx == 1) ensureLibraryLoaded();
    if (idx == 2) ensureRankLoaded();
    if (idx == 3) _ensureDiscoverTabLoaded();
  }

  void setMySubTab(int idx) {
    if (mySubTab == idx) return;
    mySubTab = idx;
    notifyListeners();
  }

  void setFollowFilter(FollowStatus? status) {
    if (followFilter == status) return;
    followFilter = status;
    notifyListeners();
  }

  void openFollowTab() {
    mainTab = 4;
    mySubTab = 0;
    notifyListeners();
  }

  void openHistoryTab() {
    mainTab = 4;
    mySubTab = 1;
    notifyListeners();
  }

  void setDiscoverSubTab(int idx) {
    if (discoverSubTab == idx) return;
    discoverSubTab = idx;
    notifyListeners();
    _ensureDiscoverTabLoaded();
  }

  void _ensureDiscoverTabLoaded() {
    if (discoverSubTab == 0) ensureTodayLoaded();
    if (discoverSubTab == 1) ensureTopicsLoaded();
    if (discoverSubTab == 2) ensureNewsLoaded();
  }

  // 1. 首页
  HomeData? homeData;
  bool homeLoading = false;
  String? homeError;

  Future<void> ensureHomeLoaded({bool forceRefresh = false}) async {
    if (!forceRefresh && (homeData != null || homeLoading)) return;
    homeLoading = homeData == null;
    homeError = null;
    notifyListeners();
    try {
      final data = await _repo.getHome();
      homeData = data;
      homeLoading = false;
      notifyListeners();
      // 首页首屏渲染完毕后再延迟 450ms 静默预热 PoW 盾与票据，不与首屏封面解码争抢资源
      if (data.banners.isNotEmpty) {
        final b = data.banners.first;
        Future<void>.delayed(const Duration(milliseconds: 450), () {
          _repo.prewarmGuardAsync(b.id, b.categoryId);
        });
      }
    } catch (e) {
      if (homeData == null) homeError = e.toString();
      homeLoading = false;
      notifyListeners();
    }
  }

  // 2. 片库
  int selectedCategory = 153;
  int selectedYear = 0;
  final Map<String, LibrarySlice> libraryCache = {};
  bool libraryLoading = false;
  bool libraryLoadingMore = false;
  String? libraryError;
  int _libraryGen = 0;
  String? _libraryLoadingKey;

  String _libKey([int? cat, int? year]) => '${cat ?? selectedCategory}_${year ?? selectedYear}';
  LibrarySlice? get currentLibrarySlice => libraryCache[_libKey()];

  void selectLibraryFilter({int? categoryId, int? yearId}) {
    final c = categoryId ?? selectedCategory;
    final y = yearId ?? selectedYear;
    if (c == selectedCategory && y == selectedYear) return;
    selectedCategory = c;
    selectedYear = y;
    libraryError = null;
    libraryLoadingMore = false;
    _safeNotify();
    ensureLibraryLoaded();
  }

  Future<void> ensureLibraryLoaded({bool forceRefresh = false}) async {
    final cat = selectedCategory;
    final year = selectedYear;
    final key = _libKey(cat, year);
    final existing = libraryCache[key];
    if (!forceRefresh && existing != null) {
      if (libraryLoading && _libraryLoadingKey != key) {
        libraryLoading = false;
        _libraryLoadingKey = null;
        _safeNotify();
      }
      return;
    }
    if (!forceRefresh && libraryLoading && _libraryLoadingKey == key) return;

    final gen = ++_libraryGen;
    _libraryLoadingKey = key;
    libraryLoading = existing == null;
    libraryError = null;
    _safeNotify();
    try {
      final res = await _repo.getVodList(categoryId: cat, yearId: year, page: 1);
      libraryCache[key] = LibrarySlice(page: res.page, totalPages: res.totalPages, items: res.items);
      if (gen == _libraryGen) {
        libraryLoading = false;
        _libraryLoadingKey = null;
        libraryError = null;
      }
      _safeNotify();
    } catch (e) {
      if (gen == _libraryGen) {
        if (libraryCache[key] == null) libraryError = e.toString();
        libraryLoading = false;
        _libraryLoadingKey = null;
        _safeNotify();
      }
    }
  }

  Future<void> loadMoreLibrary() async {
    final cat = selectedCategory;
    final year = selectedYear;
    final key = _libKey(cat, year);
    final cur = libraryCache[key];
    if (cur == null || libraryLoadingMore || cur.page >= cur.totalPages) return;
    final gen = _libraryGen;
    libraryLoadingMore = true;
    _safeNotify();
    try {
      final res = await _repo.getVodList(categoryId: cat, yearId: year, page: cur.page + 1);
      final latest = libraryCache[key] ?? cur;
      final seen = <String>{for (final it in latest.items) '${it.id}_${it.categoryId}'};
      final merged = [...latest.items];
      for (final it in res.items) {
        if (seen.add('${it.id}_${it.categoryId}')) merged.add(it);
      }
      libraryCache[key] = LibrarySlice(page: res.page, totalPages: res.totalPages, items: merged);
    } catch (_) {
      // 网络抖动时静默恢复按钮，允许用户再次点击加载下一页
    } finally {
      if (gen == _libraryGen) {
        libraryLoadingMore = false;
      }
      _safeNotify();
    }
  }

  // 3. 热榜
  List<RankItem> rankItems = [];
  bool rankLoading = false;
  String? rankError;

  Future<void> ensureRankLoaded({bool forceRefresh = false}) async {
    if (!forceRefresh && (rankItems.isNotEmpty || rankLoading)) return;
    rankLoading = rankItems.isEmpty;
    rankError = null;
    notifyListeners();
    try {
      rankItems = await _repo.getRank();
      rankLoading = false;
      notifyListeners();
    } catch (e) {
      if (rankItems.isEmpty) rankError = e.toString();
      rankLoading = false;
      notifyListeners();
    }
  }

  // 4. 发现：今日更新 / 专题 / 资讯
  List<AnimeCard> todayItems = [];
  bool todayLoading = false;
  String? todayError;

  Future<void> ensureTodayLoaded({bool forceRefresh = false}) async {
    if (!forceRefresh && (todayItems.isNotEmpty || todayLoading)) return;
    todayLoading = todayItems.isEmpty;
    todayError = null;
    notifyListeners();
    try {
      todayItems = (await _repo.getTodayUpdates()).items;
      todayLoading = false;
      notifyListeners();
    } catch (e) {
      if (todayItems.isEmpty) todayError = e.toString();
      todayLoading = false;
      notifyListeners();
    }
  }

  List<TopicItem> topicItems = [];
  bool topicLoading = false;
  String? topicError;

  Future<void> ensureTopicsLoaded({bool forceRefresh = false}) async {
    if (!forceRefresh && (topicItems.isNotEmpty || topicLoading)) return;
    topicLoading = topicItems.isEmpty;
    topicError = null;
    notifyListeners();
    try {
      topicItems = await _repo.getTopics();
      topicLoading = false;
      notifyListeners();
    } catch (e) {
      if (topicItems.isEmpty) topicError = e.toString();
      topicLoading = false;
      notifyListeners();
    }
  }

  List<NewsItem> newsItems = [];
  bool newsLoading = false;
  String? newsError;

  Future<void> ensureNewsLoaded({bool forceRefresh = false}) async {
    if (!forceRefresh && (newsItems.isNotEmpty || newsLoading)) return;
    newsLoading = newsItems.isEmpty;
    newsError = null;
    notifyListeners();
    try {
      newsItems = await _repo.getNewsList();
      newsLoading = false;
      notifyListeners();
    } catch (e) {
      if (newsItems.isEmpty) newsError = e.toString();
      newsLoading = false;
      notifyListeners();
    }
  }

  // 5. 搜索状态（返回不丢关键词与结果，带代际号防慢请求乱序覆盖与重复翻页）
  String searchQuery = '';
  PagedAnimeResult? searchResult;
  List<AnimeCard> searchItems = [];
  bool searchLoading = false;
  bool searchLoadingMore = false;
  String? searchError;
  int _searchGen = 0;

  Future<void> doSearch(String keyword, {int page = 1, bool append = false}) async {
    final k = keyword.trim();
    if (k.isEmpty) return;
    if (append && (searchLoading || searchLoadingMore)) return;
    final gen = append ? _searchGen : ++_searchGen;
    searchQuery = k;
    if (append) {
      searchLoadingMore = true;
    } else {
      searchLoading = true;
      searchLoadingMore = false;
    }
    searchError = null;
    _safeNotify();
    try {
      final res = await _repo.search(k, page: page);
      if (gen != _searchGen) return;
      searchResult = res;
      if (append) {
        final seen = <String>{for (final it in searchItems) '${it.id}_${it.categoryId}'};
        final merged = [...searchItems];
        for (final it in res.items) {
          if (seen.add('${it.id}_${it.categoryId}')) merged.add(it);
        }
        searchItems = merged;
      } else {
        searchItems = res.items;
      }
      searchLoading = false;
      searchLoadingMore = false;
      _safeNotify();
    } catch (e) {
      if (gen != _searchGen) return;
      if (!append) searchError = e.toString();
      searchLoading = false;
      searchLoadingMore = false;
      _safeNotify();
    }
  }

  void clearSearch() {
    _searchGen++;
    searchQuery = '';
    searchResult = null;
    searchItems = [];
    searchLoading = false;
    searchLoadingMore = false;
    searchError = null;
    _safeNotify();
  }
}
