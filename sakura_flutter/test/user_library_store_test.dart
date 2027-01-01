import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sakura_tv/models/models.dart';
import 'package:sakura_tv/services/user_library_store.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('sakura_store_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Follow toggle, status filtering, and persistence across reloads', () async {
    final store = UserLibraryStore.forTesting(tempDir);
    await store.init();

    expect(store.follows, isEmpty);
    final added = store.toggleFollow(
      vodId: 1001,
      categoryId: 153,
      title: '葬送的芙莉莲',
      cover: 'https://example.com/frieren.jpg',
      statusNote: '全28集',
      year: '2024',
    );
    expect(added, isTrue);
    expect(store.isFollowed(1001, 153), isTrue);
    expect(store.getFollow(1001, 153)?.status, FollowStatus.watching);

    store.setFollowStatus(
      vodId: 1002,
      categoryId: 1,
      status: FollowStatus.want,
      title: '凡人修仙传',
    );
    store.setFollowStatus(
      vodId: 1003,
      categoryId: 153,
      status: FollowStatus.watched,
      title: '赛博朋克：边缘行者',
    );

    expect(store.countByStatus(null), 3);
    expect(store.countByStatus(FollowStatus.watching), 1);
    expect(store.countByStatus(FollowStatus.want), 1);
    expect(store.countByStatus(FollowStatus.watched), 1);
    expect(store.queryFollows(keyword: '凡人').length, 1);

    await store.flush();

    // Reload from disk in a fresh instance
    final reloaded = UserLibraryStore.forTesting(tempDir);
    await reloaded.init();
    expect(reloaded.follows.length, 3);
    expect(reloaded.getFollow(1002, 1)?.status, FollowStatus.want);
    expect(reloaded.getFollow(1003, 153)?.title, '赛博朋克：边缘行者');

    // Toggle off
    final afterToggle = reloaded.toggleFollow(vodId: 1001, categoryId: 153, title: '葬送的芙莉莲');
    expect(afterToggle, isFalse);
    expect(reloaded.isFollowed(1001, 153), isFalse);
    await reloaded.flush();
  });

  test('Batch delete and backup recovery on corrupted primary JSON', () async {
    final store = UserLibraryStore.forTesting(tempDir);
    await store.init();

    store.toggleFollow(vodId: 3001, categoryId: 153, title: '番A');
    store.toggleFollow(vodId: 3002, categoryId: 153, title: '番B');
    store.recordWatchProgress(
      vodId: 3001,
      categoryId: 153,
      title: '番A',
      episodeId: 1,
      episodeName: '第01集',
      positionMs: 12000,
      durationMs: 120000,
      immediateFlush: true,
    );
    store.recordWatchProgress(
      vodId: 3002,
      categoryId: 153,
      title: '番B',
      episodeId: 2,
      episodeName: '第02集',
      positionMs: 24000,
      durationMs: 120000,
      immediateFlush: true,
    );
    await store.flush();

    // Second write creates .bak, then corrupt primary file
    store.removeFollowsByKeys({'3002_153'});
    store.removeHistoriesByKeys({'3002_153'});
    await store.flush();
    expect(store.follows.length, 1);
    expect(store.histories.length, 1);

    // Corrupt primary JSON and ensure .bak fallback still loads valid data
    final mainFile = File('${tempDir.path}${Platform.pathSeparator}sakura_user_library.json');
    await mainFile.writeAsString('{broken json', flush: true);

    final recovered = UserLibraryStore.forTesting(tempDir);
    await recovered.init();
    expect(recovered.follows.isNotEmpty, isTrue);
    expect(recovered.histories.isNotEmpty, isTrue);
    await recovered.flush();
  });

  test('Watch history records episode progress, auto-transitions want -> watching, and persists', () async {
    final store = UserLibraryStore.forTesting(tempDir);
    await store.init();

    store.setFollowStatus(
      vodId: 2001,
      categoryId: 153,
      status: FollowStatus.want,
      title: '鬼灭之刃',
    );

    store.recordWatchProgress(
      vodId: 2001,
      categoryId: 153,
      title: '鬼灭之刃',
      episodeId: 101,
      episodeName: '第01集',
      positionMs: 125000,
      durationMs: 1440000,
      immediateFlush: true,
    );

    // Want -> Watching auto transition after >= 5s playback
    expect(store.getFollow(2001, 153)?.status, FollowStatus.watching);
    expect(store.getEpisodePositionMs(2001, 153, 101), 125000);
    expect(store.hasWatchedEpisode(2001, 153, 101), isTrue);

    // Watch episode 2 while retaining episode 1 progress
    store.recordWatchProgress(
      vodId: 2001,
      categoryId: 153,
      title: '鬼灭之刃',
      episodeId: 102,
      episodeName: '第02集',
      positionMs: 60000,
      durationMs: 1440000,
      immediateFlush: true,
    );
    expect(store.getHistory(2001, 153)?.episodeId, 102);
    expect(store.getEpisodePositionMs(2001, 153, 101), 125000);
    expect(store.getEpisodePositionMs(2001, 153, 102), 60000);

    await store.flush();

    final reloaded = UserLibraryStore.forTesting(tempDir);
    await reloaded.init();
    final h = reloaded.getHistory(2001, 153);
    expect(h, isNotNull);
    expect(h!.episodeName, '第02集');
    expect(h.positionMs, 60000);
    expect(reloaded.getEpisodePositionMs(2001, 153, 101), 125000);

    reloaded.clearHistory();
    await reloaded.flush();
    expect(reloaded.histories, isEmpty);
  });

  test('Time formatting and history time grouping', () {
    expect(formatWatchTimeMs(0), '00:00');
    expect(formatWatchTimeMs(125000), '02:05');
    expect(formatWatchTimeMs(3661000), '1:01:01');

    final now = DateTime(2026, 12, 29, 15, 30);
    final todayMs = DateTime(2026, 12, 29, 10, 0).millisecondsSinceEpoch;
    final yestMs = DateTime(2026, 12, 28, 22, 0).millisecondsSinceEpoch;
    final weekMs = DateTime(2026, 12, 25, 18, 0).millisecondsSinceEpoch;
    final olderMs = DateTime(2026, 12, 1, 18, 0).millisecondsSinceEpoch;

    expect(historyTimeGroupLabel(todayMs, now: now), '今天');
    expect(historyTimeGroupLabel(yestMs, now: now), '昨天');
    expect(historyTimeGroupLabel(weekMs, now: now), '近 7 天');
    expect(historyTimeGroupLabel(olderMs, now: now), '更早');
  });

  test('PlayerPreferences defaults to off and persists user modifications', () async {
    final store = UserLibraryStore.forTesting(tempDir);
    await store.init();

    // 首次默认全部关闭、步长 5 秒、切后台暂停
    expect(store.playerPrefs.interpolationEnabled, isFalse);
    expect(store.playerPrefs.anime4kMode, Anime4kMode.off);
    expect(store.playerPrefs.doubleTapStepSec, 5);
    expect(store.playerPrefs.allowBackgroundAudio, isFalse);

    // 用户开启 60 帧插帧 + Anime4K 超分后应持久化为后续默认
    store.updatePlayerPreferences(
      const PlayerPreferences(
        interpolationEnabled: true,
        interpolationMode: InterpolationMode.catmullRom,
        anime4kMode: Anime4kMode.hqA,
        doubleTapStepSec: 15,
        allowBackgroundAudio: true,
      ),
    );
    await store.flush();

    final reloaded = UserLibraryStore.forTesting(tempDir);
    await reloaded.init();
    expect(reloaded.playerPrefs.interpolationEnabled, isTrue);
    expect(reloaded.playerPrefs.interpolationMode, InterpolationMode.catmullRom);
    expect(reloaded.playerPrefs.anime4kMode, Anime4kMode.hqA);
    expect(reloaded.playerPrefs.doubleTapStepSec, 15);
    expect(reloaded.playerPrefs.allowBackgroundAudio, isTrue);
  });

  test('Search history deduplication, cap, removal, and v1 JSON compatibility', () async {
    // 写入旧版 v1 格式文件验证向后兼容
    final legacyFile = File('${tempDir.path}${Platform.pathSeparator}sakura_user_library.json');
    await legacyFile.writeAsString('{"version":1,"follows":[],"histories":[]}');

    final store = UserLibraryStore.forTesting(tempDir);
    await store.init();
    expect(store.searchHistory, isEmpty);
    expect(store.playerPrefs.anime4kMode, Anime4kMode.off);

    for (var i = 1; i <= 15; i++) {
      store.addSearchHistory('番剧$i');
    }
    expect(store.searchHistory.length, 12);
    expect(store.searchHistory.first, '番剧15');

    // 重复搜索自动置顶且不重复
    store.addSearchHistory('番剧10');
    expect(store.searchHistory.first, '番剧10');
    expect(store.searchHistory.where((e) => e == '番剧10').length, 1);

    store.removeSearchHistory('番剧10');
    expect(store.searchHistory.contains('番剧10'), isFalse);
    await store.flush();

    final reloaded = UserLibraryStore.forTesting(tempDir);
    await reloaded.init();
    expect(reloaded.searchHistory.length, 11);
    expect(reloaded.searchHistory.first, '番剧15');

    reloaded.clearSearchHistory();
    await reloaded.flush();
    expect(reloaded.searchHistory, isEmpty);
  });

  test('flushSync persists pending debounced progress synchronously before process exit', () async {
    final store = UserLibraryStore.forTesting(tempDir);
    await store.init();

    // 使用非 immediateFlush 触发 900ms 防抖写入，随后立刻同步落盘模拟 Windows 托盘退出
    store.recordWatchProgress(
      vodId: 9001,
      categoryId: 153,
      title: '进击的巨人',
      episodeId: 12,
      episodeName: '第12集',
      positionMs: 432000,
      durationMs: 1440000,
      immediateFlush: false,
    );
    store.flushSync();

    final reloaded = UserLibraryStore.forTesting(tempDir);
    await reloaded.init();
    final h = reloaded.getHistory(9001, 153);
    expect(h, isNotNull);
    expect(h!.episodeId, 12);
    expect(h.positionMs, 432000);
  });
}
