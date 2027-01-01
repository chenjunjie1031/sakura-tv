import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import '../models/models.dart';

class _CachedPayload {
  final Uint8List bytes;
  final String contentType;
  final int atMs;
  _CachedPayload(this.bytes, this.contentType, this.atMs);
}

/// 端侧三端通用高性能环回 HLS 流媒体代理服务器（127.0.0.1 随机端口）：
/// 1. 持久 Keep-Alive 连接池 + Dart 原生 TLS/BoringSSL，避免每个切片重复握手并规避 mbedTLS -0x6600；
/// 2. 自动去除 Referer，兼容第三方 CDN；
/// 3. 自动剔除 #EXT-X-DISCONTINUITY 插播广告切片块；
/// 4. m3u8 / AES-128 key 内存缓存与预热；
/// 5. 多路并发优先级预取 + Single-Flight 在途请求合并（零重复下载）+ 2.0x 高倍速自适应扩窗，突破单连接限速。
class LocalHlsProxy {
  LocalHlsProxy._();
  static final LocalHlsProxy instance = LocalHlsProxy._();

  @visibleForTesting
  factory LocalHlsProxy.forTesting() => LocalHlsProxy._();

  HttpServer? _server;
  int _port = 0;
  Future<int>? _startingFuture;

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 60)
    ..maxConnectionsPerHost = 20
    ..autoUncompress = true
    ..badCertificateCallback = (cert, host, port) => true;

  // m3u8 与 AES-128 enc.key 小对象缓存（5 分钟有效，Seek/重播零往返）
  final LinkedHashMap<String, _CachedPayload> _metaCache = LinkedHashMap();
  final Set<String> _metaPrefetchInFlight = {};
  static const int _maxMetaEntries = 48;
  static const int _metaTtlMs = 5 * 60 * 1000;

  // 有序分片链（当前分片 URL -> 下一个分片 URL）用于精准并发前瞻预取
  final Map<String, String> _nextSegmentMap = {};
  // 分片预取内存缓存（消费即删，配合平台分级内存红线防 OOM / Jetsam）
  final LinkedHashMap<String, _CachedPayload> _prefetchCache = LinkedHashMap();
  // 在途预取 Single-Flight 表：mpv 请求命中正在预取的分片时直接复用同一 Future，零重复拉流
  final Map<String, Future<_CachedPayload?>> _prefetchInFlight = {};
  // 按距当前播放位置由近到远排序的待发预取队列，确保下一片始终最高优先级
  final List<String> _prefetchQueue = [];
  int _activePrefetches = 0;
  int _prefetchEpoch = 0;
  int _prefetchTotalBytes = 0;
  bool _highSpeedMode = false;
  String? _lastServedSegmentUrl;

  static const int _maxPrefetchBytes = 16 * 1024 * 1024;
  static final int _maxPrefetchSegments = Platform.isIOS ? 12 : (Platform.isAndroid ? 14 : 20);
  static final int _maxPrefetchTotalBytes = Platform.isIOS
      ? 48 * 1024 * 1024
      : (Platform.isAndroid ? 64 * 1024 * 1024 : 128 * 1024 * 1024);

  int get _prefetchDepth {
    if (Platform.isIOS) return _highSpeedMode ? 9 : 6;
    if (Platform.isAndroid) return _highSpeedMode ? 10 : 7;
    return _highSpeedMode ? 14 : 10;
  }

  int get _maxConcurrentPrefetches {
    if (Platform.isIOS) return _highSpeedMode ? 5 : 3;
    if (Platform.isAndroid) return _highSpeedMode ? 5 : 4;
    return _highSpeedMode ? 7 : 5;
  }

  /// 倍速联动：1.5x / 2.0x 高倍速时自动拉宽前瞻窗口并提高并发路数，对抗 CDN 单连接限速
  void setHighSpeedMode(bool enabled) {
    if (_highSpeedMode == enabled) return;
    _highSpeedMode = enabled;
    if (enabled && _lastServedSegmentUrl != null) {
      _schedulePrefetchNext(_lastServedSegmentUrl!);
    }
  }

  @visibleForTesting
  int get prefetchDepthForTesting => _prefetchDepth;

  @visibleForTesting
  int get maxConcurrentPrefetchesForTesting => _maxConcurrentPrefetches;

  @visibleForTesting
  Future<void> closeForTesting() async {
    handleMemoryPressure();
    try {
      await _server?.close(force: true);
    } catch (_) {}
    _server = null;
    _port = 0;
    _http.close(force: true);
  }

  Future<int> ensureStarted() {
    final inflight = _startingFuture;
    if (inflight != null) return inflight;
    final future = _ensureStartedImpl();
    _startingFuture = future;
    future.whenComplete(() {
      if (identical(_startingFuture, future)) {
        _startingFuture = null;
      }
    });
    return future;
  }

  Future<int> _ensureStartedImpl() async {
    var rebuilt = false;
    if (_server != null && _port > 0) {
      // iOS 切后台恢复时校验本地回环端口是否仍存活，异常则自动重建并清理含旧端口的缓存
      if (Platform.isIOS) {
        try {
          final sock = await Socket.connect(
            InternetAddress.loopbackIPv4,
            _port,
            timeout: const Duration(milliseconds: 350),
          );
          sock.destroy();
          return _port;
        } catch (_) {
          try {
            await _server?.close(force: true);
          } catch (_) {}
          _server = null;
          _port = 0;
          rebuilt = true;
        }
      } else {
        return _port;
      }
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0, shared: true);
    _server = server;
    _port = server.port;
    if (rebuilt) {
      // 端口变化后必须清空旧端口重写过的 m3u8 元数据与预取缓存，防止命中失效旧端口 URL
      handleMemoryPressure();
    }
    server.listen(_handleRequest, onError: (_) {});
    return _port;
  }

  Future<String> wrapUrl(String remoteUrl) async {
    final p = await ensureStarted();
    final encoded = Uri.encodeQueryComponent(remoteUrl);
    return 'http://127.0.0.1:$p/p?u=$encoded';
  }

  /// 切集或离开播放页时释放预取切片内存并中止过期预取任务
  void clearPrefetch() {
    _prefetchEpoch++;
    _prefetchQueue.clear();
    _prefetchCache.clear();
    _prefetchInFlight.clear();
    _prefetchTotalBytes = 0;
    _lastServedSegmentUrl = null;
    if (_nextSegmentMap.length > 2000) {
      _nextSegmentMap.clear();
    }
  }

  /// 系统内存紧张（iOS Jetsam / Android LowMemory）时立即释放全部缓存
  void handleMemoryPressure() {
    clearPrefetch();
    _metaCache.clear();
    _metaPrefetchInFlight.clear();
    _nextSegmentMap.clear();
  }

  _CachedPayload? _getMeta(String key) {
    final entry = _metaCache[key];
    if (entry == null) return null;
    if (DateTime.now().millisecondsSinceEpoch - entry.atMs > _metaTtlMs) {
      _metaCache.remove(key);
      return null;
    }
    return entry;
  }

  void _putMeta(String key, Uint8List bytes, String contentType) {
    _metaCache.remove(key);
    _metaCache[key] = _CachedPayload(bytes, contentType, DateTime.now().millisecondsSinceEpoch);
    while (_metaCache.length > _maxMetaEntries) {
      _metaCache.remove(_metaCache.keys.first);
    }
  }

  void _evictPrefetchIfNeeded() {
    while (_prefetchCache.length > _maxPrefetchSegments ||
        (_prefetchTotalBytes > _maxPrefetchTotalBytes && _prefetchCache.isNotEmpty)) {
      final oldestKey = _prefetchCache.keys.first;
      final removed = _prefetchCache.remove(oldestKey);
      if (removed != null) {
        _prefetchTotalBytes = (_prefetchTotalBytes - removed.bytes.length).clamp(0, 1 << 30);
      }
    }
  }

  void _schedulePrefetchNext(String anchorUrl, {bool includeAnchor = false}) {
    final targets = <String>[];
    if (includeAnchor && anchorUrl.isNotEmpty) {
      targets.add(anchorUrl);
    }
    var cursor = anchorUrl;
    final depth = _prefetchDepth;
    while (targets.length < depth) {
      final nextUrl = _nextSegmentMap[cursor];
      if (nextUrl == null || nextUrl.isEmpty) break;
      targets.add(nextUrl);
      cursor = nextUrl;
    }
    if (targets.isEmpty) return;

    // 剔除队列里不再属于当前播放前瞻窗口的旧分片（Seek 大幅跳转后立刻切换带宽给新位置）
    final windowSet = targets.toSet();
    _prefetchQueue.removeWhere((u) => !windowSet.contains(u));

    // 按距离从近到远重排待发队列，确保紧邻下一片永远最先抢占空闲连接
    final orderedPending = <String>[];
    for (final url in targets) {
      if (_prefetchCache.containsKey(url) || _prefetchInFlight.containsKey(url)) {
        continue;
      }
      orderedPending.add(url);
    }
    _prefetchQueue
      ..clear()
      ..addAll(orderedPending);
    _pumpPrefetchQueue();
  }

  void _pumpPrefetchQueue() {
    final limit = _maxConcurrentPrefetches;
    while (_activePrefetches < limit && _prefetchQueue.isNotEmpty) {
      final nextUrl = _prefetchQueue.removeAt(0);
      if (_prefetchCache.containsKey(nextUrl) || _prefetchInFlight.containsKey(nextUrl)) {
        continue;
      }
      _startSinglePrefetch(nextUrl);
    }
  }

  void _startSinglePrefetch(String nextUrl) {
    final epoch = _prefetchEpoch;
    _activePrefetches++;
    final future = _downloadSegmentPayload(nextUrl, epoch);
    _prefetchInFlight[nextUrl] = future;

    unawaited(
      future.whenComplete(() {
        if (identical(_prefetchInFlight[nextUrl], future)) {
          _prefetchInFlight.remove(nextUrl);
        }
        _activePrefetches = (_activePrefetches - 1).clamp(0, 1 << 20);
        _pumpPrefetchQueue();
      }),
    );
  }

  Future<_CachedPayload?> _downloadSegmentPayload(String nextUrl, int epoch) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (epoch != _prefetchEpoch) return null;
      try {
        final uri = Uri.parse(nextUrl);
        final req = await _http.getUrl(uri);
        req.headers.set(HttpHeaders.userAgentHeader, SiteConstants.userAgent);
        req.headers.removeAll(HttpHeaders.refererHeader);
        final resp = await req.close().timeout(const Duration(seconds: 12));
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          await resp.drain<void>();
          if (attempt == 0 && resp.statusCode >= 500) {
            await Future<void>.delayed(const Duration(milliseconds: 180));
            continue;
          }
          return null;
        }
        if (resp.contentLength > _maxPrefetchBytes) {
          await resp.drain<void>();
          return null;
        }
        final bb = BytesBuilder(copy: false);
        var tooLarge = false;
        await for (final chunk in resp.timeout(const Duration(seconds: 15))) {
          if (epoch != _prefetchEpoch) {
            return null;
          }
          if (bb.length + chunk.length > _maxPrefetchBytes) {
            tooLarge = true;
            break;
          }
          bb.add(chunk);
        }
        if (tooLarge) return null;
        final ct = resp.headers.contentType?.mimeType ?? 'video/mp2t';
        final data = bb.takeBytes();
        if (data.isEmpty) return null;
        final payload = _CachedPayload(
          data,
          ct,
          DateTime.now().millisecondsSinceEpoch,
        );
        if (epoch == _prefetchEpoch) {
          final prev = _prefetchCache.remove(nextUrl);
          if (prev != null) {
            _prefetchTotalBytes = (_prefetchTotalBytes - prev.bytes.length).clamp(0, 1 << 30);
          }
          _prefetchCache[nextUrl] = payload;
          _prefetchTotalBytes += data.length;
          _evictPrefetchIfNeeded();
        }
        return payload;
      } catch (_) {
        if (attempt == 0 && epoch == _prefetchEpoch) {
          await Future<void>.delayed(const Duration(milliseconds: 180));
          continue;
        }
      }
    }
    return null;
  }

  void _prefetchMetaKey(String keyUrl) {
    if (keyUrl.isEmpty || _getMeta(keyUrl) != null || !_metaPrefetchInFlight.add(keyUrl)) {
      return;
    }
    unawaited(() async {
      try {
        final req = await _http.getUrl(Uri.parse(keyUrl));
        req.headers.set(HttpHeaders.userAgentHeader, SiteConstants.userAgent);
        req.headers.removeAll(HttpHeaders.refererHeader);
        final resp = await req.close().timeout(const Duration(seconds: 10));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          final bb = await resp
              .fold<BytesBuilder>(BytesBuilder(copy: false), (b, c) => b..add(c))
              .timeout(const Duration(seconds: 10));
          final bytes = bb.takeBytes();
          if (bytes.isNotEmpty && bytes.length <= 4096) {
            final ct = resp.headers.contentType?.mimeType ?? 'application/octet-stream';
            _putMeta(keyUrl, bytes, ct);
          }
        } else {
          await resp.drain<void>();
        }
      } catch (_) {
      } finally {
        _metaPrefetchInFlight.remove(keyUrl);
      }
    }());
  }

  void _writeSegmentPayload(HttpRequest req, _CachedPayload payload) {
    req.response.persistentConnection = true;
    req.response.statusCode = HttpStatus.ok;
    req.response.headers.set(HttpHeaders.contentTypeHeader, payload.contentType);
    req.response.headers.contentLength = payload.bytes.length;
    req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    req.response.add(payload.bytes);
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      final target = req.uri.queryParameters['u'];
      if (target == null || target.isEmpty) {
        req.response.statusCode = HttpStatus.badRequest;
        await req.response.close();
        return;
      }

      final method = req.method.toUpperCase();
      final range = req.headers.value(HttpHeaders.rangeHeader);
      final isGetNoRange = method == 'GET' && (range == null || range.isEmpty);

      // 1) 命中 m3u8 / key 元数据缓存：0ms 直接响应
      if (isGetNoRange) {
        final metaHit = _getMeta(target);
        if (metaHit != null) {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set(HttpHeaders.contentTypeHeader, metaHit.contentType);
          req.response.headers.contentLength = metaHit.bytes.length;
          req.response.add(metaHit.bytes);
          await req.response.close();
          return;
        }

        // 2) 命中已完成的预取缓存：0ms 内存秒吐，同时立即推进前瞻窗口
        final segHit = _prefetchCache.remove(target);
        if (segHit != null) {
          _prefetchTotalBytes = (_prefetchTotalBytes - segHit.bytes.length).clamp(0, 1 << 30);
          _lastServedSegmentUrl = target;
          _schedulePrefetchNext(target);
          _writeSegmentPayload(req, segHit);
          await req.response.close();
          return;
        }

        // 3) Single-Flight 命中正在后台预取中的同分片：直接复用在途下载，杜绝向 CDN 重复拉取同一切片
        final inflight = _prefetchInFlight[target];
        if (inflight != null) {
          _lastServedSegmentUrl = target;
          _schedulePrefetchNext(target);
          final payload = await inflight;
          if (payload != null) {
            final cachedCopy = _prefetchCache.remove(target);
            if (cachedCopy != null) {
              _prefetchTotalBytes = (_prefetchTotalBytes - cachedCopy.bytes.length).clamp(0, 1 << 30);
            }
            _writeSegmentPayload(req, payload);
            await req.response.close();
            return;
          }
        }
      }

      // 4) 未命中缓存：流式代理直连，若为已知分片则立即并发预取后续分片窗口
      if (isGetNoRange && _nextSegmentMap.containsKey(target)) {
        _lastServedSegmentUrl = target;
        _schedulePrefetchNext(target);
      }

      final uri = Uri.parse(target);
      final upstreamReq = await _http.openUrl(method, uri);
      upstreamReq.headers.set(HttpHeaders.userAgentHeader, SiteConstants.userAgent);
      upstreamReq.headers.removeAll(HttpHeaders.refererHeader);
      if (range != null && range.isNotEmpty) {
        upstreamReq.headers.set(HttpHeaders.rangeHeader, range);
      }

      final upstreamResp = await upstreamReq.close().timeout(const Duration(seconds: 20));
      if (upstreamResp.statusCode < 200 || upstreamResp.statusCode >= 300) {
        req.response.statusCode = upstreamResp.statusCode;
        await upstreamResp.drain<void>();
        await req.response.close();
        return;
      }

      final ct = upstreamResp.headers.contentType?.mimeType ?? 'application/octet-stream';
      final lowerPath = uri.path.toLowerCase();
      final isPlaylist = lowerPath.endsWith('.m3u8') || ct.contains('mpegurl');
      final isKey = lowerPath.endsWith('.key') || (upstreamResp.contentLength > 0 && upstreamResp.contentLength <= 64);

      if (isPlaylist && method != 'HEAD') {
        final bb = await upstreamResp.fold<BytesBuilder>(
          BytesBuilder(copy: false),
          (b, chunk) => b..add(chunk),
        );
        final rawText = utf8.decode(bb.takeBytes(), allowMalformed: true);
        final cleaned = rawText.contains('#EXT-X-DISCONTINUITY') ? _stripM3u8Ads(rawText) : rawText;
        final rewritten = _rewritePlaylistAndIndex(cleaned, uri);
        final outBytes = Uint8List.fromList(utf8.encode(rewritten));
        const playlistCt = 'application/vnd.apple.mpegurl; charset=utf-8';
        _putMeta(target, outBytes, playlistCt);

        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(HttpHeaders.contentTypeHeader, playlistCt);
        req.response.headers.contentLength = outBytes.length;
        req.response.add(outBytes);
        await req.response.close();
      } else if (isKey && isGetNoRange) {
        final bb = await upstreamResp.fold<BytesBuilder>(
          BytesBuilder(copy: false),
          (b, chunk) => b..add(chunk),
        );
        final outBytes = bb.takeBytes();
        _putMeta(target, outBytes, ct);
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(HttpHeaders.contentTypeHeader, ct);
        req.response.headers.contentLength = outBytes.length;
        req.response.add(outBytes);
        await req.response.close();
      } else {
        req.response.persistentConnection = true;
        req.response.statusCode = upstreamResp.statusCode;
        req.response.headers.set(HttpHeaders.contentTypeHeader, ct);
        if (upstreamResp.contentLength >= 0) {
          req.response.headers.contentLength = upstreamResp.contentLength;
        }
        final cr = upstreamResp.headers.value(HttpHeaders.contentRangeHeader);
        if (cr != null) req.response.headers.set(HttpHeaders.contentRangeHeader, cr);
        req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        if (method != 'HEAD') {
          await upstreamResp.pipe(req.response);
        } else {
          await upstreamResp.drain<void>();
          await req.response.close();
        }
      }
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.badGateway;
        await req.response.close();
      } catch (_) {}
    }
  }

  String _wrapSync(String remoteUrl) {
    final encoded = Uri.encodeQueryComponent(remoteUrl);
    return 'http://127.0.0.1:$_port/p?u=$encoded';
  }

  String _rewritePlaylistAndIndex(String playlist, Uri baseUri) {
    final sb = StringBuffer();
    final mediaSegments = <String>[];
    final keyUrls = <String>{};
    for (final raw in const LineSplitter().convert(playlist)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#')) {
        if (line.contains('URI="')) {
          final isKeyLine = line.startsWith('#EXT-X-KEY');
          final replaced = line.replaceAllMapped(RegExp(r'URI="([^"]+)"'), (m) {
            final abs = baseUri.resolve(m.group(1)!).toString();
            if (isKeyLine) keyUrls.add(abs);
            return 'URI="${_wrapSync(abs)}"';
          });
          sb.writeln(replaced);
        } else {
          sb.writeln(line);
        }
      } else {
        final abs = baseUri.resolve(line).toString();
        if (!abs.toLowerCase().contains('.m3u8')) {
          mediaSegments.add(abs);
        }
        sb.writeln(_wrapSync(abs));
      }
    }

    // 预热 AES-128 解密密钥，减少首帧解密往返延迟
    for (final k in keyUrls.take(2)) {
      _prefetchMetaKey(k);
    }

    // 建立顺序切片预取索引，并立即并发预热首片 + 后续多片窗口
    if (mediaSegments.isNotEmpty) {
      if (_nextSegmentMap.length > 1500) {
        _nextSegmentMap.clear();
      }
      for (var i = 0; i < mediaSegments.length - 1; i++) {
        _nextSegmentMap[mediaSegments[i]] = mediaSegments[i + 1];
      }
      _schedulePrefetchNext(mediaSegments.first, includeAnchor: true);
    }

    return sb.toString();
  }

  String _stripM3u8Ads(String text) {
    final lines = const LineSplitter().convert(text);
    final blocks = <({int from, int to, List<({String n, double d})> segs})>[];
    var curFrom = 0;
    var curSegs = <({String n, double d})>[];
    var dur = 0.0;

    for (var i = 0; i < lines.length; i++) {
      final l = lines[i].trim();
      if (l.startsWith('#EXT-X-DISCONTINUITY') && !l.startsWith('#EXT-X-DISCONTINUITY-SEQUENCE')) {
        blocks.add((from: curFrom, to: i, segs: curSegs));
        curFrom = i;
        curSegs = [];
      } else if (l.startsWith('#EXTINF:')) {
        dur = double.tryParse(l.substring(8).split(',').first) ?? 0.0;
      } else if (l.isNotEmpty && !l.startsWith('#')) {
        curSegs.add((n: l, d: dur));
        dur = 0.0;
      }
    }
    blocks.add((from: curFrom, to: lines.length, segs: curSegs));

    final allSegs = [for (final b in blocks) ...b.segs];
    final total = allSegs.fold<double>(0.0, (a, s) => a + s.d);
    if (blocks.length < 2 || total <= 0) return text;

    String dirOf(String n) {
      final p = n.split('?').first;
      final k = p.lastIndexOf('/');
      return k < 0 ? '' : p.substring(0, k);
    }

    final byDir = <String, double>{};
    for (final s in allSegs) {
      final d = dirOf(s.n);
      byDir[d] = (byDir[d] ?? 0.0) + s.d;
    }
    final mainDir = byDir.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
    final blen = blocks.map((b) => b.segs.fold<double>(0.0, (a, s) => a + s.d)).toList();
    final longSum = blen.where((l) => l >= 120.0).fold<double>(0.0, (a, b) => a + b);

    final adBlocks = <int>{};
    for (var i = 1; i < blocks.length; i++) {
      final b = blocks[i];
      if (b.segs.isEmpty) continue;
      if (blen[i] <= 90.0 && b.segs.every((s) => dirOf(s.n) != mainDir)) {
        adBlocks.add(i);
      }
    }
    if (total >= 600.0 && longSum >= total * 0.8) {
      for (var x = 0; x < blocks.length; x++) {
        if (blocks[x].segs.isEmpty || blen[x] < 120.0) continue;
        final run = <int>[];
        var runSum = 0.0;
        var okRun = true;
        var y = x + 1;
        while (y < blocks.length) {
          if (blocks[y].segs.isEmpty) {
            y++;
            continue;
          }
          if (blen[y] >= 120.0) break;
          if (blen[y] > 30.0 || blocks[y].segs.length > 8) {
            okRun = false;
            break;
          }
          run.add(y);
          runSum += blen[y];
          y++;
        }
        if (okRun && run.isNotEmpty && y < blocks.length && runSum >= 10.0 && runSum <= 60.0) {
          adBlocks.addAll(run);
        }
      }
    }

    if (adBlocks.isEmpty) return text;
    final removed = adBlocks.fold<double>(0.0, (a, idx) => a + blen[idx]);
    if (removed > total * 0.2) return text;

    final out = StringBuffer();
    for (var i = 0; i < blocks.length; i++) {
      if (adBlocks.contains(i)) continue;
      for (var ln = blocks[i].from; ln < blocks[i].to; ln++) {
        out.writeln(lines[ln]);
      }
    }
    return out.toString();
  }
}
