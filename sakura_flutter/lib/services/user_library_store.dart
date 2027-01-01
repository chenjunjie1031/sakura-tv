import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../models/models.dart';

/// 本地追番与历史播放持久化仓库（三端通用，原子写盘防损坏）：
/// - 追番列表支持 B 站三态（在看 / 想看 / 已看）、一键切换与批量管理
/// - 历史播放支持剧集级进度记忆、自动续播、单条/批量删除与清空
class UserLibraryStore extends ChangeNotifier {
  UserLibraryStore._({Directory? overrideDir}) : _overrideDir = overrideDir;

  static final UserLibraryStore instance = UserLibraryStore._();

  @visibleForTesting
  factory UserLibraryStore.forTesting(Directory dir) => UserLibraryStore._(overrideDir: dir);

  static const String _fileName = 'sakura_user_library.json';
  static const int _maxHistoryCount = 300;
  static const int _maxEpisodeProgressPerAnime = 120;
  static const int _maxSearchHistoryCount = 12;

  final Directory? _overrideDir;
  File? _dataFile;
  bool _initialized = false;
  bool _dirty = false;
  Timer? _saveDebounce;
  Future<void> _writeChain = Future.value();

  final List<FollowAnimeItem> _follows = [];
  final List<WatchHistoryItem> _histories = [];
  final List<String> _searchHistory = [];
  PlayerPreferences _playerPrefs = const PlayerPreferences();
  // O(1) 哈希索引，避免在高频滚动与卡片构建中线性扫描
  final Map<String, FollowAnimeItem> _followIndex = {};
  final Map<String, WatchHistoryItem> _historyIndex = {};
  List<FollowAnimeItem> _followsView = const [];
  List<WatchHistoryItem> _historiesView = const [];
  List<String> _searchHistoryView = const [];

  bool get initialized => _initialized;
  List<FollowAnimeItem> get follows => _followsView;
  List<WatchHistoryItem> get histories => _historiesView;
  List<String> get searchHistory => _searchHistoryView;
  PlayerPreferences get playerPrefs => _playerPrefs;

  void _rebuildIndexes() {
    _followIndex
      ..clear()
      ..addEntries(_follows.map((e) => MapEntry(e.key, e)));
    _historyIndex
      ..clear()
      ..addEntries(_histories.map((e) => MapEntry(e.key, e)));
    _followsView = List.unmodifiable(_follows);
    _historiesView = List.unmodifiable(_histories);
    _searchHistoryView = List.unmodifiable(_searchHistory);
  }

  static String animeKey(int vodId, int categoryId) => '${vodId}_$categoryId';

  Future<void> init() async {
    if (_initialized && _dataFile != null) return;
    try {
      final dir = _overrideDir ?? await getApplicationSupportDirectory();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _dataFile = File('${dir.path}${Platform.pathSeparator}$_fileName');
      await _loadFromDisk();
      _initialized = true;
    } catch (_) {
      _initialized = false;
    }
    notifyListeners();
  }

  Future<void> _loadFromDisk() async {
    final file = _dataFile;
    if (file == null) return;
    final bakFile = File('${file.path}.bak');

    Future<bool> tryParse(File f) async {
      if (!await f.exists()) return false;
      final raw = await f.readAsString();
      if (raw.trim().isEmpty) return false;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return false;

      _follows.clear();
      final rawFollows = decoded['follows'];
      if (rawFollows is List) {
        final seen = <String>{};
        for (final item in rawFollows) {
          if (item is Map<String, dynamic>) {
            final parsed = FollowAnimeItem.fromJson(item);
            if (parsed.vodId > 0 && seen.add(parsed.key)) {
              _follows.add(parsed);
            }
          }
        }
        _follows.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
      }

      _histories.clear();
      final rawHist = decoded['histories'];
      if (rawHist is List) {
        final seen = <String>{};
        for (final item in rawHist) {
          if (item is Map<String, dynamic>) {
            final parsed = WatchHistoryItem.fromJson(item);
            if (parsed.vodId > 0 && seen.add(parsed.key)) {
              _histories.add(parsed);
            }
          }
        }
        _histories.sort((a, b) => b.watchedAtMs.compareTo(a.watchedAtMs));
        if (_histories.length > _maxHistoryCount) {
          _histories.removeRange(_maxHistoryCount, _histories.length);
        }
      }

      _searchHistory.clear();
      final rawSearch = decoded['searchHistory'];
      if (rawSearch is List) {
        final seenSearch = <String>{};
        for (final item in rawSearch) {
          final q = item?.toString().trim() ?? '';
          if (q.isNotEmpty && seenSearch.add(q)) {
            _searchHistory.add(q);
            if (_searchHistory.length >= _maxSearchHistoryCount) break;
          }
        }
      }

      final rawPrefs = decoded['playerPrefs'];
      if (rawPrefs is Map<String, dynamic>) {
        _playerPrefs = PlayerPreferences.fromJson(rawPrefs);
      } else {
        _playerPrefs = const PlayerPreferences();
      }
      _rebuildIndexes();
      return true;
    }

    try {
      if (await tryParse(file)) return;
    } catch (_) {}
    try {
      await tryParse(bakFile);
    } catch (_) {}
  }

  void _scheduleSave({bool immediate = false}) {
    _dirty = true;
    _saveDebounce?.cancel();
    if (immediate) {
      _enqueueDiskWrite();
      return;
    }
    _saveDebounce = Timer(const Duration(milliseconds: 900), _enqueueDiskWrite);
  }

  String _encodeSnapshot() {
    return jsonEncode({
      'version': 2,
      'follows': _follows.map((e) => e.toJson()).toList(),
      'histories': _histories.map((e) => e.toJson()).toList(),
      'searchHistory': _searchHistory,
      'playerPrefs': _playerPrefs.toJson(),
    });
  }

  void _enqueueDiskWrite() {
    final file = _dataFile;
    if (file == null) return;
    _dirty = false;
    final payload = _encodeSnapshot();
    _writeChain = _writeChain.then((_) async {
      try {
        final tmp = File('${file.path}.tmp');
        final bak = File('${file.path}.bak');
        await tmp.writeAsString(payload, flush: true);
        if (await file.exists()) {
          try {
            await file.copy(bak.path);
          } catch (_) {}
        }
        try {
          await tmp.rename(file.path);
        } catch (_) {
          // Windows 上偶发目标文件占用时回退覆盖写入
          await file.writeAsString(payload, flush: true);
          try {
            if (await tmp.exists()) await tmp.delete();
          } catch (_) {}
        }
      } catch (_) {}
    });
  }

  Future<void> flush() async {
    final hadPendingDebounce = _saveDebounce?.isActive == true;
    _saveDebounce?.cancel();
    if (_dirty || hadPendingDebounce) {
      _enqueueDiskWrite();
    }
    await _writeChain;
  }

  /// Windows 托盘退出前同步原子写盘，确保进程销毁前 100% 不丢失进度与偏好
  void flushSync() {
    final hadPendingDebounce = _saveDebounce?.isActive == true;
    _saveDebounce?.cancel();
    if (!_dirty && !hadPendingDebounce) return;
    final file = _dataFile;
    if (file == null) return;
    _dirty = false;
    final payload = _encodeSnapshot();
    try {
      final tmp = File('${file.path}.tmp');
      final bak = File('${file.path}.bak');
      tmp.writeAsStringSync(payload, flush: true);
      if (file.existsSync()) {
        try {
          file.copySync(bak.path);
        } catch (_) {}
      }
      try {
        tmp.renameSync(file.path);
      } catch (_) {
        file.writeAsStringSync(payload, flush: true);
        try {
          if (tmp.existsSync()) tmp.deleteSync();
        } catch (_) {}
      }
    } catch (_) {}
  }

  // ===========================================================================
  // 追番查询与操作
  // ===========================================================================

  bool isFollowed(int vodId, int categoryId) {
    return _followIndex.containsKey(animeKey(vodId, categoryId));
  }

  FollowAnimeItem? getFollow(int vodId, int categoryId) {
    return _followIndex[animeKey(vodId, categoryId)];
  }

  int countByStatus(FollowStatus? status) {
    if (status == null) return _follows.length;
    return _follows.where((e) => e.status == status).length;
  }

  List<FollowAnimeItem> queryFollows({FollowStatus? status, String keyword = ''}) {
    final q = keyword.trim().toLowerCase();
    return _follows.where((item) {
      if (status != null && item.status != status) return false;
      if (q.isNotEmpty) {
        final hay = '${item.title} ${item.categoryName} ${item.statusNote}'.toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  /// 一键追番 / 取消追番，返回操作后的追番状态（true=已追番，false=已取消）
  bool toggleFollow({
    required int vodId,
    required int categoryId,
    String categoryName = '',
    required String title,
    String cover = '',
    String coverFallback = '',
    String statusNote = '',
    String year = '',
    FollowStatus initialStatus = FollowStatus.watching,
  }) {
    final idx = _follows.indexWhere((e) => e.vodId == vodId && e.categoryId == categoryId);
    if (idx >= 0) {
      _follows.removeAt(idx);
      _rebuildIndexes();
      notifyListeners();
      _scheduleSave(immediate: true);
      return false;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    _follows.insert(
      0,
      FollowAnimeItem(
        vodId: vodId,
        categoryId: categoryId,
        categoryName: categoryName.isNotEmpty ? categoryName : (SiteConstants.categoryMap[categoryId] ?? ''),
        title: title.isNotEmpty ? title : '番剧 #$vodId',
        cover: cover,
        coverFallback: coverFallback,
        statusNote: statusNote,
        year: year,
        status: initialStatus,
        followedAtMs: now,
        updatedAtMs: now,
      ),
    );
    _rebuildIndexes();
    notifyListeners();
    _scheduleSave(immediate: true);
    return true;
  }

  void setFollowStatus({
    required int vodId,
    required int categoryId,
    required FollowStatus status,
    String categoryName = '',
    String title = '',
    String cover = '',
    String coverFallback = '',
    String statusNote = '',
    String year = '',
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final idx = _follows.indexWhere((e) => e.vodId == vodId && e.categoryId == categoryId);
    if (idx >= 0) {
      final old = _follows.removeAt(idx);
      _follows.insert(
        0,
        old.copyWith(
          status: status,
          categoryName: categoryName.isNotEmpty ? categoryName : old.categoryName,
          title: title.isNotEmpty ? title : old.title,
          cover: cover.isNotEmpty ? cover : old.cover,
          coverFallback: coverFallback.isNotEmpty ? coverFallback : old.coverFallback,
          statusNote: statusNote.isNotEmpty ? statusNote : old.statusNote,
          year: year.isNotEmpty ? year : old.year,
          updatedAtMs: now,
        ),
      );
    } else {
      _follows.insert(
        0,
        FollowAnimeItem(
          vodId: vodId,
          categoryId: categoryId,
          categoryName: categoryName.isNotEmpty ? categoryName : (SiteConstants.categoryMap[categoryId] ?? ''),
          title: title.isNotEmpty ? title : '番剧 #$vodId',
          cover: cover,
          coverFallback: coverFallback,
          statusNote: statusNote,
          year: year,
          status: status,
          followedAtMs: now,
          updatedAtMs: now,
        ),
      );
    }
    _rebuildIndexes();
    notifyListeners();
    _scheduleSave(immediate: true);
  }

  void removeFollow(int vodId, int categoryId) {
    final before = _follows.length;
    _follows.removeWhere((e) => e.vodId == vodId && e.categoryId == categoryId);
    if (_follows.length != before) {
      _rebuildIndexes();
      notifyListeners();
      _scheduleSave(immediate: true);
    }
  }

  void removeFollowsByKeys(Set<String> keys) {
    if (keys.isEmpty) return;
    final before = _follows.length;
    _follows.removeWhere((e) => keys.contains(e.key));
    if (_follows.length != before) {
      _rebuildIndexes();
      notifyListeners();
      _scheduleSave(immediate: true);
    }
  }

  /// 详情页加载完成后同步刷新已追番剧的最新元数据（封面、更新集数备注、标题）
  void syncFollowMetadata(AnimeDetail detail) {
    final idx = _follows.indexWhere((e) => e.vodId == detail.id && e.categoryId == detail.categoryId);
    if (idx < 0) return;
    final old = _follows[idx];
    final next = old.copyWith(
      title: detail.title.isNotEmpty ? detail.title : old.title,
      cover: detail.cover.isNotEmpty ? detail.cover : old.cover,
      coverFallback: detail.coverFallback.isNotEmpty ? detail.coverFallback : old.coverFallback,
      statusNote: detail.statusNote.isNotEmpty ? detail.statusNote : old.statusNote,
      year: detail.year.isNotEmpty ? detail.year : old.year,
      categoryName: detail.categoryName.isNotEmpty ? detail.categoryName : old.categoryName,
    );
    if (next.title != old.title ||
        next.cover != old.cover ||
        next.statusNote != old.statusNote ||
        next.year != old.year) {
      _follows[idx] = next;
      _rebuildIndexes();
      notifyListeners();
      _scheduleSave(immediate: false);
    }
  }

  // ===========================================================================
  // 历史播放查询与操作
  // ===========================================================================

  WatchHistoryItem? getHistory(int vodId, int categoryId) {
    return _historyIndex[animeKey(vodId, categoryId)];
  }

  int? getEpisodePositionMs(int vodId, int categoryId, int episodeId) {
    if (episodeId <= 0) return null;
    final h = getHistory(vodId, categoryId);
    if (h == null) return null;
    if (h.episodeId == episodeId && h.positionMs > 0) return h.positionMs;
    return h.episodeProgress[episodeId.toString()];
  }

  bool hasWatchedEpisode(int vodId, int categoryId, int episodeId) {
    if (episodeId <= 0) return false;
    final h = getHistory(vodId, categoryId);
    if (h == null) return false;
    return h.episodeId == episodeId || h.episodeProgress.containsKey(episodeId.toString());
  }

  List<WatchHistoryItem> queryHistories({String keyword = ''}) {
    final q = keyword.trim().toLowerCase();
    if (q.isEmpty) return List.unmodifiable(_histories);
    return _histories.where((item) {
      final hay = '${item.title} ${item.episodeName} ${item.categoryName}'.toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  void recordWatchProgress({
    required int vodId,
    required int categoryId,
    String categoryName = '',
    String title = '',
    String cover = '',
    String coverFallback = '',
    required int episodeId,
    required String episodeName,
    required int positionMs,
    required int durationMs,
    bool immediateFlush = false,
  }) {
    if (vodId <= 0) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final safePos = positionMs < 0 ? 0 : positionMs;
    final safeDur = durationMs < 0 ? 0 : durationMs;

    final idx = _histories.indexWhere((e) => e.vodId == vodId && e.categoryId == categoryId);
    final prev = idx >= 0 ? _histories.removeAt(idx) : null;

    final epMap = <String, int>{...?prev?.episodeProgress};
    if (episodeId > 0) {
      epMap.remove(episodeId.toString());
      epMap[episodeId.toString()] = safePos;
      while (epMap.length > _maxEpisodeProgressPerAnime) {
        epMap.remove(epMap.keys.first);
      }
    }

    final follow = getFollow(vodId, categoryId);
    final resolvedTitle = title.isNotEmpty
        ? title
        : (prev?.title.isNotEmpty == true
            ? prev!.title
            : (follow?.title.isNotEmpty == true ? follow!.title : '番剧 #$vodId'));
    final resolvedCover = cover.isNotEmpty
        ? cover
        : (prev?.cover.isNotEmpty == true ? prev!.cover : (follow?.cover ?? ''));
    final resolvedFallback = coverFallback.isNotEmpty
        ? coverFallback
        : (prev?.coverFallback.isNotEmpty == true ? prev!.coverFallback : (follow?.coverFallback ?? ''));
    final resolvedCatName = categoryName.isNotEmpty
        ? categoryName
        : (prev?.categoryName.isNotEmpty == true
            ? prev!.categoryName
            : (SiteConstants.categoryMap[categoryId] ?? ''));
    final resolvedEpName = episodeName.isNotEmpty ? episodeName : (prev?.episodeName ?? '正片');

    final updated = WatchHistoryItem(
      vodId: vodId,
      categoryId: categoryId,
      categoryName: resolvedCatName,
      title: resolvedTitle,
      cover: resolvedCover,
      coverFallback: resolvedFallback,
      episodeId: episodeId > 0 ? episodeId : (prev?.episodeId ?? 0),
      episodeName: resolvedEpName,
      positionMs: safePos,
      durationMs: safeDur > 0 ? safeDur : (prev?.episodeId == episodeId ? (prev?.durationMs ?? 0) : 0),
      watchedAtMs: now,
      episodeProgress: epMap,
    );

    _histories.insert(0, updated);
    if (_histories.length > _maxHistoryCount) {
      _histories.removeRange(_maxHistoryCount, _histories.length);
    }

    // 若已追番且状态为“想看”，实际播放满 5 秒后自动流转为“在看”，并把该追番置顶更新
    var followStructChanged = false;
    final fIdx = _follows.indexWhere((e) => e.vodId == vodId && e.categoryId == categoryId);
    if (fIdx >= 0) {
      final fOld = _follows[fIdx];
      final nextStatus = (fOld.status == FollowStatus.want && safePos >= 5000)
          ? FollowStatus.watching
          : fOld.status;
      if (nextStatus != fOld.status) followStructChanged = true;
      _follows[fIdx] = fOld.copyWith(
        status: nextStatus,
        title: resolvedTitle,
        cover: resolvedCover.isNotEmpty ? resolvedCover : fOld.cover,
        coverFallback: resolvedFallback.isNotEmpty ? resolvedFallback : fOld.coverFallback,
        updatedAtMs: now,
      );
      if (fIdx != 0 && safePos >= 5000) {
        final moved = _follows.removeAt(fIdx);
        _follows.insert(0, moved);
        followStructChanged = true;
      }
    }

    _rebuildIndexes();
    // 同一番剧同一集在后台节流更新进度时（非首次/非切集/非置顶/非立即落盘），不触发全局 UI 重建，避免播放期间每 5 秒掉帧
    final structChanged = prev == null ||
        idx != 0 ||
        prev.episodeId != updated.episodeId ||
        prev.title != updated.title ||
        prev.cover != updated.cover ||
        followStructChanged ||
        immediateFlush;
    if (structChanged) {
      notifyListeners();
    }
    _scheduleSave(immediate: immediateFlush);
  }

  void removeHistory(int vodId, int categoryId) {
    final before = _histories.length;
    _histories.removeWhere((e) => e.vodId == vodId && e.categoryId == categoryId);
    if (_histories.length != before) {
      _rebuildIndexes();
      notifyListeners();
      _scheduleSave(immediate: true);
    }
  }

  void removeHistoriesByKeys(Set<String> keys) {
    if (keys.isEmpty) return;
    final before = _histories.length;
    _histories.removeWhere((e) => keys.contains(e.key));
    if (_histories.length != before) {
      _rebuildIndexes();
      notifyListeners();
      _scheduleSave(immediate: true);
    }
  }

  void clearHistory() {
    if (_histories.isEmpty) return;
    _histories.clear();
    _rebuildIndexes();
    notifyListeners();
    _scheduleSave(immediate: true);
  }

  // ===========================================================================
  // 搜索历史与播放器偏好持久化
  // ===========================================================================

  void addSearchHistory(String keyword) {
    final q = keyword.trim();
    if (q.isEmpty) return;
    _searchHistory.remove(q);
    _searchHistory.insert(0, q);
    if (_searchHistory.length > _maxSearchHistoryCount) {
      _searchHistory.removeRange(_maxSearchHistoryCount, _searchHistory.length);
    }
    _searchHistoryView = List.unmodifiable(_searchHistory);
    notifyListeners();
    _scheduleSave(immediate: true);
  }

  void removeSearchHistory(String keyword) {
    if (_searchHistory.remove(keyword)) {
      _searchHistoryView = List.unmodifiable(_searchHistory);
      notifyListeners();
      _scheduleSave(immediate: true);
    }
  }

  void clearSearchHistory() {
    if (_searchHistory.isEmpty) return;
    _searchHistory.clear();
    _searchHistoryView = const [];
    notifyListeners();
    _scheduleSave(immediate: true);
  }

  void updatePlayerPreferences(PlayerPreferences next) {
    if (_playerPrefs == next) return;
    _playerPrefs = next;
    notifyListeners();
    _scheduleSave(immediate: true);
  }
}

/// 时间格式化辅助（用于 B 站风格历史分组与进度标签）
String formatWatchTimeMs(int ms) {
  final totalSec = (ms ~/ 1000).clamp(0, 86400 * 10);
  final h = totalSec ~/ 3600;
  final m = (totalSec % 3600) ~/ 60;
  final s = totalSec % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

String formatRelativeWatchedAt(int watchedAtMs, {DateTime? now}) {
  final cur = now ?? DateTime.now();
  final dt = DateTime.fromMillisecondsSinceEpoch(watchedAtMs);
  final diff = cur.difference(dt);
  if (diff.inSeconds < 60) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
  String two(int n) => n.toString().padLeft(2, '0');
  final todayStart = DateTime(cur.year, cur.month, cur.day);
  final yesterdayStart = todayStart.subtract(const Duration(days: 1));
  if (!dt.isBefore(todayStart)) {
    return '今天 ${two(dt.hour)}:${two(dt.minute)}';
  }
  if (!dt.isBefore(yesterdayStart)) {
    return '昨天 ${two(dt.hour)}:${two(dt.minute)}';
  }
  if (dt.year == cur.year) {
    return '${dt.month}月${dt.day}日 ${two(dt.hour)}:${two(dt.minute)}';
  }
  return '${dt.year}-${two(dt.month)}-${two(dt.day)}';
}

String historyTimeGroupLabel(int watchedAtMs, {DateTime? now}) {
  final cur = now ?? DateTime.now();
  final dt = DateTime.fromMillisecondsSinceEpoch(watchedAtMs);
  final todayStart = DateTime(cur.year, cur.month, cur.day);
  final yesterdayStart = todayStart.subtract(const Duration(days: 1));
  final weekStart = todayStart.subtract(const Duration(days: 7));
  if (!dt.isBefore(todayStart)) return '今天';
  if (!dt.isBefore(yesterdayStart)) return '昨天';
  if (!dt.isBefore(weekStart)) return '近 7 天';
  return '更早';
}
