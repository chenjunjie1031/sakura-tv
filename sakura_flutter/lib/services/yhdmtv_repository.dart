import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import '../models/models.dart';
import 'guard_http_client.dart';
import 'iyk_runtime.dart';
import 'local_hls_proxy.dart';

class _CacheEntry<T> {
  final T data;
  final int at;
  _CacheEntry(this.data, this.at);
}

/// 樱花动漫全站 11 套接口仓库（三端通用纯 Dart 实现）
class YhdmtvRepository {
  YhdmtvRepository._();
  static final YhdmtvRepository instance = YhdmtvRepository._();

  final _http = GuardHttpClient.instance;
  String _cachedTicket = '';
  int _cachedTicketAt = 0;
  Future<String>? _ticketInFlight;
  IykRuntime? _cachedIyk;
  bool _guardWarmed = false;

  static const int _maxDetailCacheEntries = 48;
  static const int _maxTopicCacheEntries = 24;
  static const int _maxNewsCacheEntries = 24;
  static const int _maxPlaySourcesCacheEntries = 24;

  final LinkedHashMap<String, _CacheEntry<AnimeDetail>> _detailCache = LinkedHashMap();
  final LinkedHashMap<String, _CacheEntry<TopicDetail>> _topicCache = LinkedHashMap();
  final LinkedHashMap<int, _CacheEntry<NewsDetail>> _newsCache = LinkedHashMap();
  final LinkedHashMap<String, _CacheEntry<ResolvedEpisodePlay>> _playSourcesCache = LinkedHashMap();
  final Map<String, Future<ResolvedEpisodePlay>> _playSourcesInFlight = {};

  void _putBounded<K, V>(LinkedHashMap<K, _CacheEntry<V>> map, K key, V value, int at, int maxEntries) {
    map.remove(key);
    map[key] = _CacheEntry(value, at);
    while (map.length > maxEntries) {
      map.remove(map.keys.first);
    }
  }

  /// 系统内存吃紧时释放非活跃详情/专题/资讯内存缓存
  void clearMemoryCaches() {
    _detailCache.clear();
    _topicCache.clear();
    _newsCache.clear();
    _playSourcesCache.clear();
  }

  static String absUrl(String? raw) {
    final s = (raw ?? '').trim();
    if (s.isEmpty) return '';
    if (s.startsWith('http://') || s.startsWith('https://')) return s;
    if (s.startsWith('//')) return 'https:$s';
    if (s.startsWith('/')) return '${SiteConstants.baseUrl}$s';
    return '${SiteConstants.baseUrl}/$s';
  }

  static String coverFallback(String url) {
    return url.replaceAllMapped(
      RegExp(r'(/cover/[an]?\d+-)(?!f{8}|0{8})[0-9a-f]{8}(\.jpg)'),
      (m) => '${m.group(1)}ffffffff${m.group(2)}',
    );
  }

  static (int?, int?, int?) _parseIds(String href) {
    final mp = RegExp(r'/p/(\d+)/(\d+)/(\d+)').firstMatch(href);
    if (mp != null) {
      return (int.parse(mp.group(1)!), int.parse(mp.group(2)!), int.parse(mp.group(3)!));
    }
    final mv = RegExp(r'/v/(\d+)/(\d+)').firstMatch(href);
    if (mv != null) {
      return (int.parse(mv.group(1)!), int.parse(mv.group(2)!), null);
    }
    return (null, null, null);
  }

  static List<AnimeCard> _parsePosterCards(dom.Node root) {
    final elements = root is dom.Document
        ? root.querySelectorAll('a.module-poster-item')
        : (root as dom.Element).querySelectorAll('a.module-poster-item');
    final list = <AnimeCard>[];
    for (final a in elements) {
      final href = a.attributes['href'] ?? '';
      final (vid, cid, _) = _parseIds(href);
      if (vid == null || cid == null) continue;
      final img = a.querySelector('img');
      final rawCover = (img?.attributes['data-original']?.trim().isNotEmpty == true)
          ? img!.attributes['data-original']
          : img?.attributes['src'];
      final cover = absUrl(rawCover);
      final altTitle = img?.attributes['alt']?.trim() ?? '';
      final titleRaw = a.querySelector('.module-poster-item-title')?.text.trim() ?? '';
      final title = altTitle.isNotEmpty ? altTitle : titleRaw;
      final subtitle = (altTitle.isNotEmpty && titleRaw.startsWith(altTitle))
          ? titleRaw.substring(altTitle.length).trim()
          : '';
      final note = a.querySelector('.module-item-note')?.text.trim() ?? '';
      list.add(AnimeCard(
        id: vid,
        categoryId: cid,
        categoryName: SiteConstants.categoryMap[cid] ?? '',
        title: title,
        subtitle: subtitle,
        note: note,
        cover: cover,
        coverFallback: coverFallback(cover),
      ));
    }
    return list;
  }

  /// 首页完成后静默预热 PoW 反爬盾与播放票据，点进新番不再等待破盾
  Future<void> prewarmGuardAsync(int sampleVodId, int sampleCatId) async {
    if (_guardWarmed) return;
    _guardWarmed = true;
    try {
      final res = await _http.get('/p/$sampleVodId/$sampleCatId/0');
      if (res.statusCode == 200) {
        _cachedIyk = IykRuntime.fromHtml(res.body) ?? _cachedIyk;
      }
      await _fetchPlayTicket(forceRefresh: false);
    } catch (_) {
      _guardWarmed = false;
    }
  }

  // 1. 首页（HTML DOM 解析放入后台 Isolate，保障首帧与滚动 0ms 主线程卡顿）
  Future<HomeData> getHome() async {
    final res = await _http.get('/');
    if (res.statusCode != 200) throw Exception('首页加载失败: HTTP ${res.statusCode}');
    final body = res.body;
    return Isolate.run(() => _parseHomeHtml(body));
  }

  static HomeData _parseHomeHtml(String html) {
    final doc = html_parser.parse(html);

    final banners = <BannerItem>[];
    for (final slide in doc.querySelectorAll('.swiper-big .swiper-slide')) {
      final playHref = slide.querySelector('a[href^="/p/"]')?.attributes['href'] ?? '';
      final (vid, cid, _) = _parseIds(playHref);
      if (vid == null || cid == null) continue;
      final bgEl = slide.querySelector('[data-bg]') ?? slide.querySelector('.banner');
      var bgUrl = bgEl?.attributes['data-bg']?.trim() ?? '';
      if (bgUrl.isEmpty) {
        final style = bgEl?.attributes['style'] ?? '';
        bgUrl = RegExp(r'url\(([^)]+)\)').firstMatch(style)?.group(1)?.replaceAll(RegExp(r"""['"]"""), '') ?? '';
      }
      final kind = (slide.querySelector('.om-hero-kind')?.text.trim() ?? '');
      final title = slide.querySelector('.om-hero-title a')?.text.trim() ?? '';
      final note = (slide.querySelector('.om-hero-title span')?.text.trim() ?? '').replaceFirst(RegExp(r'^[·\s]+'), '');
      final desc = slide.querySelector('.om-hero-desc')?.text.trim() ?? '';
      banners.add(BannerItem(
        id: vid,
        categoryId: cid,
        categoryName: kind.isNotEmpty ? kind : (SiteConstants.categoryMap[cid] ?? ''),
        title: title,
        note: note,
        desc: desc,
        imageUrl: absUrl(bgUrl),
      ));
    }

    final hotKeywords = doc
        .querySelectorAll('.search-tag a')
        .map((e) => e.text.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();

    final sections = <HomeSection>[];
    for (final mod in doc.querySelectorAll('.module')) {
      final secTitle = mod.querySelector('.module-title')?.text.trim() ?? '';
      if (secTitle.isEmpty || secTitle == '继续观看') continue;
      final cards = _parsePosterCards(mod);
      if (cards.isEmpty) continue;
      final moreHref = mod.querySelector('a[href^="/vod/1/"]')?.attributes['href'] ?? '';
      final moreCatId = int.tryParse(RegExp(r'/vod/1/(\d+)/').firstMatch(moreHref)?.group(1) ?? '');
      sections.add(HomeSection(title: secTitle, categoryId: moreCatId, items: cards));
    }

    return HomeData(banners: banners, hotKeywords: hotKeywords, sections: sections);
  }

  // 2. 今日更新（后台 Isolate 解析）
  Future<PagedAnimeResult> getTodayUpdates({int page = 1}) async {
    final res = await _http.get('/vod/todayup/$page');
    if (res.statusCode != 200) throw Exception('今日更新加载失败: HTTP ${res.statusCode}');
    final body = res.body;
    return Isolate.run(() => _parseTodayUpdatesHtml(body, page));
  }

  static PagedAnimeResult _parseTodayUpdatesHtml(String html, int page) {
    final doc = html_parser.parse(html);
    final items = _parsePosterCards(doc);
    final pages = RegExp(r'href="/vod/todayup/(\d+)"')
        .allMatches(html)
        .map((m) => int.parse(m.group(1)!))
        .toList();
    final totalPages = pages.isEmpty ? page : pages.reduce((a, b) => a > b ? a : b);
    return PagedAnimeResult(page: page, totalPages: totalPages, total: items.length, items: items);
  }

  // 3. 分类/年份筛选（后台 Isolate 解析）
  Future<PagedAnimeResult> getVodList({required int categoryId, int yearId = 0, int page = 1}) async {
    final res = await _http.get('/vod/$page/$categoryId/0/$yearId/0/0/0/0');
    if (res.statusCode != 200) throw Exception('片库加载失败: HTTP ${res.statusCode}');
    final body = res.body;
    return Isolate.run(() => _parseVodListHtml(body, categoryId, yearId, page));
  }

  static PagedAnimeResult _parseVodListHtml(String html, int categoryId, int yearId, int page) {
    final doc = html_parser.parse(html);
    final items = _parsePosterCards(doc);
    var totalPages = int.tryParse(
          RegExp(r'href="/vod/(\d+)/\d+/[^"]*"[^>]*title="尾页"').firstMatch(html)?.group(1) ?? '',
        ) ??
        0;
    if (totalPages == 0) {
      final nums = RegExp('href="/vod/(\\d+)/$categoryId/0/$yearId/0/0/0/0"')
          .allMatches(html)
          .map((m) => int.parse(m.group(1)!))
          .toList();
      totalPages = nums.isEmpty ? page : nums.reduce((a, b) => a > b ? a : b);
    }
    return PagedAnimeResult(page: page, totalPages: totalPages, total: items.length, items: items);
  }

  // 4. 原生 JSON 搜索
  Future<PagedAnimeResult> search(String keyword, {int page = 1}) async {
    final q = Uri.encodeQueryComponent(keyword.trim());
    final res = await _http.get('/om-search/api?q=$q&page=$page', accept: 'application/json');
    if (res.statusCode != 200) throw Exception('搜索失败: HTTP ${res.statusCode}');
    final obj = jsonDecode(res.body) as Map<String, dynamic>;
    final hits = (obj['hits'] as List<dynamic>? ?? []);
    final items = <AnimeCard>[];
    for (final raw in hits) {
      final h = raw as Map<String, dynamic>;
      final vid = (h['id'] as num?)?.toInt() ?? 0;
      final cid = (h['cat'] as num?)?.toInt() ?? 1;
      final pic = absUrl(h['pic']?.toString());
      items.add(AnimeCard(
        id: vid,
        categoryId: cid,
        categoryName: h['cat_name']?.toString() ?? (SiteConstants.categoryMap[cid] ?? ''),
        title: h['title']?.toString() ?? '',
        note: h['note']?.toString() ?? '',
        cover: pic,
        coverFallback: coverFallback(pic),
        year: h['year']?.toString() ?? '',
        region: h['region']?.toString() ?? '',
        intro: h['intro']?.toString() ?? '',
      ));
    }
    final total = (obj['total'] as num?)?.toInt() ?? items.length;
    final size = ((obj['size'] as num?)?.toInt() ?? 20).clamp(1, 200);
    return PagedAnimeResult(
      page: (obj['page'] as num?)?.toInt() ?? page,
      totalPages: (total + size - 1) ~/ size,
      total: total,
      elapsedMs: (obj['ms'] as num?)?.toInt(),
      items: items,
    );
  }

  // 5. 动漫详情与多线路选集（10分钟缓存）
  Future<AnimeDetail> getDetail(int vodId, int categoryId, {bool forceRefresh = false}) async {
    final key = '${vodId}_$categoryId';
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!forceRefresh && _detailCache.containsKey(key)) {
      final entry = _detailCache[key]!;
      if (now - entry.at < 10 * 60 * 1000) return entry.data;
    }

    final res = await _http.get('/v/$vodId/$categoryId');
    if (res.statusCode != 200) throw Exception('详情加载失败: HTTP ${res.statusCode}');
    final body = res.body;
    final result = await Isolate.run(() => _parseDetailHtml(body, vodId, categoryId));
    _putBounded(_detailCache, key, result, now, _maxDetailCacheEntries);
    return result;
  }

  static AnimeDetail _parseDetailHtml(String html, int vodId, int categoryId) {
    final doc = html_parser.parse(html);

    var ldYear = '';
    var ldDesc = '';
    for (final s in doc.querySelectorAll('script[type="application/ld+json"]')) {
      try {
        final obj = jsonDecode(s.text);
        if (obj is Map<String, dynamic> && (obj['@type'] == 'TVSeries' || obj['@type'] == 'Movie')) {
          ldYear = obj['datePublished']?.toString() ?? '';
          ldDesc = obj['description']?.toString() ?? '';
        }
      } catch (_) {}
    }

    final title = doc.querySelector('.module-info-heading h1')?.text.trim() ?? '';
    final posterImg = doc.querySelector('.module-info-poster img');
    final cover = absUrl(
      (posterImg?.attributes['data-original']?.trim().isNotEmpty == true)
          ? posterImg!.attributes['data-original']
          : posterImg?.attributes['src'],
    );
    final tags = doc
        .querySelectorAll('.module-info-tag-link')
        .map((e) => e.text.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final descRaw = doc.querySelector('.module-info-introduction-content')?.text.trim() ?? '';
    final desc = descRaw.isNotEmpty ? descRaw : ldDesc;

    final meta = <String, String>{};
    for (final item in doc.querySelectorAll('.module-info-item')) {
      final k = (item.querySelector('.module-info-item-title')?.text.trim() ?? '').replaceAll(RegExp(r'[：:]+$'), '');
      final v = item.querySelector('.module-info-item-content')?.text.trim() ?? '';
      if (k.isNotEmpty) meta[k] = v;
    }

    final tabNames = doc
        .querySelectorAll('.module-tab-item')
        .map((e) => e.text.trim().replaceAll(RegExp(r'\s+\d+$'), '').trim())
        .where((e) => e.isNotEmpty && e != '选择播放源')
        .toList();

    final lines = <PlayLineGroup>[];
    final boxes = doc.querySelectorAll('.module-play-list-content');
    for (var idx = 0; idx < boxes.length; idx++) {
      final eps = <EpisodeItem>[];
      for (final a in boxes[idx].querySelectorAll('a.module-play-list-link')) {
        final (_, _, epId) = _parseIds(a.attributes['href'] ?? '');
        if (epId != null) {
          eps.add(EpisodeItem(episodeId: epId, name: a.text.trim()));
        }
      }
      if (eps.isNotEmpty) {
        lines.add(PlayLineGroup(
          lineIndex: idx,
          lineName: idx < tabNames.length ? tabNames[idx] : '线路${idx + 1}',
          episodes: eps.reversed.toList(),
        ));
      }
    }

    var related = <AnimeCard>[];
    for (final mod in doc.querySelectorAll('.module').reversed) {
      final t = mod.querySelector('.module-title')?.text ?? '';
      if (t.contains('相关') || t.contains('推荐') || t.contains('猜你喜欢')) {
        related = _parsePosterCards(mod);
        break;
      }
    }

    return AnimeDetail(
      id: vodId,
      categoryId: categoryId,
      categoryName: SiteConstants.categoryMap[categoryId] ?? '',
      title: title,
      cover: cover,
      coverFallback: coverFallback(cover),
      year: ldYear.isNotEmpty ? ldYear : (tags.isNotEmpty ? tags[0] : ''),
      region: tags.length > 1 ? tags[1] : '',
      director: (meta['导演'] ?? '').trim().replaceAll(RegExp(r'[/\s]+$'), ''),
      actors: (meta['主演'] ?? '').trim().replaceAll(RegExp(r'[/\s]+$'), ''),
      statusNote: meta['更新'] ?? '',
      doubanScore: meta['豆瓣'] ?? '',
      description: desc,
      playLines: lines,
      related: related,
    );
  }

  // 6 & 7 & 8. 播放票据（单飞锁） + 过滤蜜罐 + 并发解析 + 竞速活源预热排序
  Future<String> _fetchPlayTicket({bool forceRefresh = false}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!forceRefresh && _cachedTicket.isNotEmpty && (now - _cachedTicketAt) < 480000) {
      return Future.value(_cachedTicket);
    }
    if (!forceRefresh && _ticketInFlight != null) {
      return _ticketInFlight!;
    }
    final future = () async {
      final res = await _http.get('/openapi/playline/0', accept: 'application/json');
      if (res.statusCode != 200) throw Exception('获取播放票据失败: HTTP ${res.statusCode}');
      final obj = jsonDecode(res.body) as Map<String, dynamic>;
      _cachedTicket = obj['t']?.toString() ?? '';
      _cachedTicketAt = DateTime.now().millisecondsSinceEpoch;
      return _cachedTicket;
    }();
    _ticketInFlight = future;
    future.whenComplete(() {
      if (identical(_ticketInFlight, future)) {
        _ticketInFlight = null;
      }
    });
    return future;
  }

  Future<PlayStreamSource?> _resolveSinglePlayline(
    Map<String, dynamic> src,
    Object? xAny,
    int dayNum,
    String refererPath,
    IykRuntime? iyk,
  ) async {
    final sid = (src['id'] as num?)?.toInt() ?? 0;
    final sSig = src['s']?.toString() ?? '';
    final label = src['label']?.toString() ?? '高清线路';
    final quality = (src['q'] as num?)?.toInt() ?? 1080;

    String buildPath(String pt) {
      final params = <String>[];
      if (pt.isNotEmpty) params.add('pt=${Uri.encodeQueryComponent(pt)}');
      if (sSig.isNotEmpty && xAny != null) {
        final xKey = xAny is num ? 'x' : 'e';
        params.add('$xKey=${Uri.encodeQueryComponent(xAny.toString())}');
        params.add('s=${Uri.encodeQueryComponent(sSig)}');
        params.add('d=${iyk?.d ?? dayNum}');
      }
      return '/openapi/playline/$sid${params.isEmpty ? '' : '?${params.join('&')}'}';
    }

    final ref = '${SiteConstants.baseUrl}$refererPath';
    var ticket = await _fetchPlayTicket(forceRefresh: false);
    var res = await _http.get(buildPath(ticket), accept: 'application/json', referer: ref);
    if (res.statusCode == 428) {
      ticket = await _fetchPlayTicket(forceRefresh: true);
      res = await _http.get(buildPath(ticket), accept: 'application/json', referer: ref);
    }
    if (res.statusCode != 200) return null;

    final obj = jsonDecode(res.body) as Map<String, dynamic>;
    final data = obj['data'] as Map<String, dynamic>?;
    final info = obj['info'] as Map<String, dynamic>?;
    final enc = data?['enc']?.toString() ?? '';
    var encrypted = false;
    String url = '';
    if (enc.isNotEmpty && iyk != null) {
      encrypted = true;
      url = iyk.dec(enc, sSig, sid);
    } else if ((data?['url']?.toString() ?? '').isNotEmpty) {
      url = data!['url'].toString();
    } else if ((info?['file']?.toString() ?? '').isNotEmpty) {
      url = info!['file'].toString();
    }
    if (!url.startsWith('http')) return null;

    return PlayStreamSource(
      sourceId: sid,
      label: label,
      quality: quality,
      tag: info?['tag']?.toString() ?? '',
      url: url,
      encrypted: encrypted,
    );
  }

  /// 竞速探测所有候选线路：
  /// 复用 LocalHlsProxy 持久连接池顺手预热 m3u8；首条活源返回后最多等 220ms 宽限窗口即刻出结果，
  /// 彻底告别被死源/慢源 2.5s 超时拖慢起播。
  Future<List<PlayStreamSource>> _prioritizePlaySourcesFast(List<PlayStreamSource> resolved) async {
    if (resolved.length <= 1) {
      if (resolved.length == 1) {
        unawaited(LocalHlsProxy.instance.probeAndPreheatM3u8(resolved.first.url));
      }
      return resolved;
    }

    final scores = List<({bool done, bool alive, int cost})>.filled(
      resolved.length,
      (done: false, alive: false, cost: 10000),
    );
    var completedCount = 0;
    var finished = false;
    Timer? graceTimer;
    final doneCompleter = Completer<List<PlayStreamSource>>();

    void finishNow() {
      if (finished) return;
      finished = true;
      graceTimer?.cancel();
      final indexed = List.generate(resolved.length, (i) => i);
      indexed.sort((a, b) {
        final sa = scores[a];
        final sb = scores[b];
        if (sa.alive != sb.alive) return sa.alive ? -1 : 1;
        if (sa.done != sb.done) return sa.done ? -1 : 1;
        return sa.cost.compareTo(sb.cost);
      });
      doneCompleter.complete([for (final i in indexed) resolved[i]]);
    }

    for (var i = 0; i < resolved.length; i++) {
      final idx = i;
      final item = resolved[idx];
      final sw = Stopwatch()..start();
      unawaited(
        LocalHlsProxy.instance
            .probeAndPreheatM3u8(item.url, timeout: const Duration(milliseconds: 1800))
            .then((alive) {
          sw.stop();
          scores[idx] = (
            done: true,
            alive: alive,
            cost: alive ? sw.elapsedMilliseconds : (10000 + idx),
          );
          completedCount++;
          if (completedCount >= resolved.length) {
            finishNow();
          } else if (alive && graceTimer == null && !finished) {
            // 第一条可用源已就绪并预热 m3u8，仅再给其他并发线路 220ms 竞速宽限即刻开播
            graceTimer = Timer(const Duration(milliseconds: 220), finishNow);
          }
        }).catchError((_) {
          completedCount++;
          if (completedCount >= resolved.length) finishNow();
        }),
      );
    }

    return doneCompleter.future.timeout(
      const Duration(milliseconds: 2000),
      onTimeout: () {
        if (!finished) finishNow();
        return doneCompleter.future;
      },
    );
  }

  /// 后台静默预解析下一集播放源并预热其 m3u8，点击「下一集」或连播实现 0ms 秒切
  void prewarmEpisodeSources(int vodId, int categoryId, int episodeId) {
    if (vodId <= 0 || episodeId <= 0) return;
    final key = '${vodId}_${categoryId}_$episodeId';
    final now = DateTime.now().millisecondsSinceEpoch;
    final cached = _playSourcesCache[key];
    if (cached != null && now - cached.at < 3 * 60 * 1000) return;
    if (_playSourcesInFlight.containsKey(key)) return;
    unawaited(resolvePlaySources(vodId, categoryId, episodeId: episodeId).catchError((_) => ResolvedEpisodePlay(
          vodId: vodId,
          categoryId: categoryId,
          episodeId: episodeId,
          episodeName: '',
          nextEpisodeId: null,
          skippedHoneypots: 0,
          sources: const [],
        )));
  }

  Future<ResolvedEpisodePlay> resolvePlaySources(
    int vodId,
    int categoryId, {
    int episodeId = 0,
    bool forceRefresh = false,
  }) {
    final key = '${vodId}_${categoryId}_$episodeId';
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!forceRefresh && episodeId > 0) {
      final cached = _playSourcesCache[key];
      if (cached != null && now - cached.at < 3 * 60 * 1000 && cached.data.sources.isNotEmpty) {
        return Future.value(cached.data);
      }
    }
    if (!forceRefresh) {
      final inflight = _playSourcesInFlight[key];
      if (inflight != null) return inflight;
    }

    final future = _resolvePlaySourcesImpl(vodId, categoryId, episodeId: episodeId).then((res) {
      if (res.sources.isNotEmpty) {
        final resolvedKey = '${vodId}_${categoryId}_${res.episodeId}';
        final at = DateTime.now().millisecondsSinceEpoch;
        _putBounded(_playSourcesCache, resolvedKey, res, at, _maxPlaySourcesCacheEntries);
        if (episodeId > 0 && resolvedKey != key) {
          _putBounded(_playSourcesCache, key, res, at, _maxPlaySourcesCacheEntries);
        }
      }
      return res;
    });
    _playSourcesInFlight[key] = future;
    future.whenComplete(() {
      if (identical(_playSourcesInFlight[key], future)) {
        _playSourcesInFlight.remove(key);
      }
    });
    return future;
  }

  Future<ResolvedEpisodePlay> _resolvePlaySourcesImpl(int vodId, int categoryId, {int episodeId = 0}) async {
    final refererPath = '/p/$vodId/$categoryId/$episodeId';
    Map<String, dynamic>? playerJson;

    // 并发预拉取播放票据，不与播放页 HTML/JSON 请求串行等待，直接省 1 个 RTT
    final ticketFuture = _fetchPlayTicket(forceRefresh: false).catchError((_) => '');

    // 若已有当日 __iyk 且指定集数，优先走轻量 ?iy_episode=1 原生 JSON 切集接口
    if (episodeId != 0 && _cachedIyk != null) {
      final res = await _http.get('$refererPath?iy_episode=1', accept: 'application/json');
      if (res.statusCode == 200 && res.body.trimLeft().startsWith('{')) {
        try {
          final root = jsonDecode(res.body) as Map<String, dynamic>;
          final p = root['player'] as Map<String, dynamic>?;
          if (p != null && (p['d'] as num?)?.toInt() == _cachedIyk!.d) {
            playerJson = p;
          }
        } catch (_) {}
      }
    }

    if (playerJson == null) {
      final res = await _http.get(refererPath);
      if (res.statusCode != 200) throw Exception('播放页加载失败: HTTP ${res.statusCode}');
      final m = RegExp(r'var\s+Iyplayer\s*=\s*(\{.*?\});', dotAll: true).firstMatch(res.body);
      if (m == null) throw Exception('播放页未找到 Iyplayer 配置');
      playerJson = jsonDecode(m.group(1)!) as Map<String, dynamic>;
      _cachedIyk = IykRuntime.fromHtml(res.body) ?? _cachedIyk;
    }

    final iyk = _cachedIyk;
    final dayNum = (playerJson['d'] as num?)?.toInt() ?? 0;
    final xAny = playerJson['x'];
    final rawSources = (playerJson['sources'] as List<dynamic>? ?? []);

    await ticketFuture;

    final validSources = <Map<String, dynamic>>[];
    var skipped = 0;
    for (final item in rawSources) {
      final src = item as Map<String, dynamic>;
      final sSig = src['s']?.toString() ?? '';
      if (xAny != null && sSig.isNotEmpty && iyk != null && !iyk.ok(sSig)) {
        skipped++;
        continue;
      }
      validSources.add(src);
    }

    final resolved = (await Future.wait(
      validSources.map((s) => _resolveSinglePlayline(s, xAny, dayNum, refererPath, iyk).catchError((_) => null)),
    ))
        .whereType<PlayStreamSource>()
        .toList();

    final prioritized = await _prioritizePlaySourcesFast(resolved);

    final nextRaw = (playerJson['next'] as num?)?.toInt() ?? 0;
    return ResolvedEpisodePlay(
      vodId: vodId,
      categoryId: categoryId,
      episodeId: (playerJson['id'] as num?)?.toInt() ?? episodeId,
      episodeName: playerJson['name']?.toString() ?? '正片',
      nextEpisodeId: nextRaw > 0 ? nextRaw : null,
      skippedHoneypots: skipped,
      sources: prioritized,
    );
  }

  // 9. 热榜（后台 Isolate 解析）
  Future<List<RankItem>> getRank({int type = 1, int sub = 0}) async {
    final res = await _http.get('/rank/$type/$sub');
    if (res.statusCode != 200) throw Exception('热榜加载失败: HTTP ${res.statusCode}');
    final body = res.body;
    return Isolate.run(() => _parseRankHtml(body));
  }

  static List<RankItem> _parseRankHtml(String html) {
    final doc = html_parser.parse(html);
    final items = <RankItem>[];
    final cards = doc.querySelectorAll('.module-card-item.module-item');
    for (var i = 0; i < cards.length; i++) {
      final card = cards[i];
      final href = card.querySelector('a[href^="/p/"]')?.attributes['href'] ?? '';
      final (vid, cid, _) = _parseIds(href);
      if (vid == null || cid == null) continue;
      final img = card.querySelector('img');
      final cover = absUrl(
        (img?.attributes['data-original']?.trim().isNotEmpty == true)
            ? img!.attributes['data-original']
            : img?.attributes['src'],
      );
      final rankNum = int.tryParse(card.querySelector('.module-item-top')?.text.trim() ?? '') ?? (i + 1);
      final metaSummary = card
          .querySelectorAll('.module-info-item-content')
          .map((e) => e.text.trim())
          .where((e) => e.isNotEmpty)
          .join(' · ');
      final catText = card.querySelector('.module-card-item-class')?.text.trim() ?? '';
      items.add(RankItem(
        rank: rankNum,
        id: vid,
        categoryId: cid,
        categoryName: catText.isNotEmpty ? catText : (SiteConstants.categoryMap[cid] ?? ''),
        title: card.querySelector('.module-card-item-title strong')?.text.trim() ?? '',
        note: card.querySelector('.module-item-note')?.text.trim() ?? '',
        cover: cover,
        coverFallback: coverFallback(cover),
        heatReason: card.querySelector('.om-rank-why')?.text.trim() ?? '',
        metaSummary: metaSummary,
      ));
    }
    return items;
  }

  // 10. 专题列表与详情（后台 Isolate 解析）
  Future<List<TopicItem>> getTopics({int page = 1}) async {
    final res = await _http.get('/topic/$page');
    if (res.statusCode != 200) throw Exception('专题加载失败: HTTP ${res.statusCode}');
    final body = res.body;
    return Isolate.run(() => _parseTopicsHtml(body));
  }

  static List<TopicItem> _parseTopicsHtml(String html) {
    final doc = html_parser.parse(html);
    final seen = <int>{};
    final result = <TopicItem>[];
    for (final a in doc.querySelectorAll('a[href^="/topic/detail/"]')) {
      final tid = int.tryParse(RegExp(r'/topic/detail/(\d+)/').firstMatch(a.attributes['href'] ?? '')?.group(1) ?? '');
      if (tid == null || !seen.add(tid)) continue;
      final img = a.querySelector('img');
      final cover = absUrl(
        (img?.attributes['data-original']?.trim().isNotEmpty == true)
            ? img!.attributes['data-original']
            : img?.attributes['src'],
      );
      final fullText = a.text.trim().replaceAll(RegExp(r'\s+'), ' ');
      final count = int.tryParse(RegExp(r'(\d+)\s*部作品').firstMatch(fullText)?.group(1) ?? '');
      final idx = fullText.indexOf(' ');
      final title = idx > 0 ? fullText.substring(0, idx) : fullText;
      final desc = idx > 0 ? fullText.substring(idx + 1).replaceAll(RegExp(r'\s*\d+\s*部作品$'), '').trim() : '';
      if (title.isNotEmpty) {
        result.add(TopicItem(id: tid, title: title, description: desc, workCount: count, cover: cover));
      }
    }
    return result;
  }

  Future<TopicDetail> getTopicDetail(int topicId, {int page = 1, bool forceRefresh = false}) async {
    final key = '${topicId}_$page';
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!forceRefresh && _topicCache.containsKey(key)) {
      final entry = _topicCache[key]!;
      if (now - entry.at < 10 * 60 * 1000) return entry.data;
    }
    final res = await _http.get('/topic/detail/$topicId/$page');
    if (res.statusCode != 200) throw Exception('专题详情加载失败: HTTP ${res.statusCode}');
    final body = res.body;
    final td = await Isolate.run(() => _parseTopicDetailHtml(body, topicId, page));
    _putBounded(_topicCache, key, td, now, _maxTopicCacheEntries);
    return td;
  }

  static TopicDetail _parseTopicDetailHtml(String html, int topicId, int page) {
    final doc = html_parser.parse(html);
    final title = doc.querySelector('h1')?.text.trim() ?? '';
    final desc = doc.querySelector('meta[name="description"]')?.attributes['content'] ?? '';
    final items = _parsePosterCards(doc);
    final pages = RegExp('href="/topic/detail/$topicId/(\\d+)"')
        .allMatches(html)
        .map((m) => int.parse(m.group(1)!))
        .toList();
    return TopicDetail(
      id: topicId,
      title: title,
      description: desc,
      page: page,
      totalPages: pages.isEmpty ? page : pages.reduce((a, b) => a > b ? a : b),
      items: items,
    );
  }

  // 11. 资讯列表与详情（后台 Isolate 解析）
  Future<List<NewsItem>> getNewsList({int catId = 0, int page = 1}) async {
    final res = await _http.get('/news/$catId/$page');
    if (res.statusCode != 200) throw Exception('资讯加载失败: HTTP ${res.statusCode}');
    final body = res.body;
    return Isolate.run(() => _parseNewsListHtml(body));
  }

  static List<NewsItem> _parseNewsListHtml(String html) {
    final doc = html_parser.parse(html);
    final map = <int, NewsItem>{};
    for (final a in doc.querySelectorAll('a[href^="/newsdetail/"]')) {
      final nid = int.tryParse(RegExp(r'/newsdetail/(\d+)').firstMatch(a.attributes['href'] ?? '')?.group(1) ?? '');
      if (nid == null) continue;
      final cur = map[nid] ?? NewsItem(id: nid, title: '', views: null, publishedAt: '', cover: '');
      final txt = a.text.trim().replaceAll(RegExp(r'\s+'), ' ');
      final img = a.querySelector('img');
      final cover = absUrl(
        (img?.attributes['data-original']?.trim().isNotEmpty == true)
            ? img!.attributes['data-original']
            : img?.attributes['src'],
      );
      final views = int.tryParse(RegExp(r'(\d+)\s*阅读').firstMatch(txt)?.group(1) ?? '');
      final pub = RegExp(r'(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2})').firstMatch(txt)?.group(1);
      final newTitle = (txt.isNotEmpty && views == null && pub == null && txt.length > cur.title.length) ? txt : cur.title;
      map[nid] = NewsItem(
        id: nid,
        title: newTitle,
        views: views ?? cur.views,
        publishedAt: pub ?? cur.publishedAt,
        cover: cover.isNotEmpty ? cover : cur.cover,
      );
    }
    return map.values.where((e) => e.title.isNotEmpty).toList();
  }

  Future<NewsDetail> getNewsDetail(int newsId, {bool forceRefresh = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!forceRefresh && _newsCache.containsKey(newsId)) {
      final entry = _newsCache[newsId]!;
      if (now - entry.at < 10 * 60 * 1000) return entry.data;
    }
    final res = await _http.get('/newsdetail/$newsId');
    if (res.statusCode != 200) throw Exception('资讯详情加载失败: HTTP ${res.statusCode}');
    final body = res.body;
    final nd = await Isolate.run(() => _parseNewsDetailHtml(body, newsId));
    _putBounded(_newsCache, newsId, nd, now, _maxNewsCacheEntries);
    return nd;
  }

  static NewsDetail _parseNewsDetailHtml(String html, int newsId) {
    final doc = html_parser.parse(html);
    final title = doc.querySelector('h1')?.text.trim() ?? '';
    final pub = RegExp(r'(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2})').firstMatch(html)?.group(1) ?? '';
    final art = doc.querySelector('.mo-word-info') ?? doc.body;
    final paragraphs = (art?.querySelectorAll('p, h2, h3') ?? [])
        .map((e) => e.text.trim())
        .where((e) => e.length > 4)
        .toSet()
        .toList();
    final seen = <int>{};
    final mentioned = <AnimeCard>[];
    for (final a in art?.querySelectorAll('a[href^="/v/"]') ?? const <dom.Element>[]) {
      final (vid, cid, _) = _parseIds(a.attributes['href'] ?? '');
      if (vid == null || cid == null || !seen.add(vid)) continue;
      final img = a.querySelector('img');
      final cover = absUrl(img?.attributes['src']);
      final vTitle = (img?.attributes['alt']?.trim().isNotEmpty == true) ? img!.attributes['alt']!.trim() : a.text.trim();
      mentioned.add(AnimeCard(
        id: vid,
        categoryId: cid,
        categoryName: SiteConstants.categoryMap[cid] ?? '',
        title: vTitle,
        cover: cover,
        coverFallback: coverFallback(cover),
      ));
    }
    return NewsDetail(id: newsId, title: title, publishedAt: pub, paragraphs: paragraphs, mentionedVods: mentioned);
  }
}
