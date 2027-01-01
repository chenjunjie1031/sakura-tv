import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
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
/// 4. m3u8 / AES-128 key 内存缓存 + 下一 TS 分片后台静默预取（0ms 内存秒吐，显著降低卡顿）。
class LocalHlsProxy {
  LocalHlsProxy._();
  static final LocalHlsProxy instance = LocalHlsProxy._();

  HttpServer? _server;
  int _port = 0;
  Future<int>? _startingFuture;

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 45)
    ..maxConnectionsPerHost = 12
    ..autoUncompress = true
    ..badCertificateCallback = (cert, host, port) => true;

  // m3u8 与 AES-128 enc.key 小对象缓存（5 分钟有效，Seek/重播零往返）
  final LinkedHashMap<String, _CachedPayload> _metaCache = LinkedHashMap();
  static const int _maxMetaEntries = 40;
  static const int _metaTtlMs = 5 * 60 * 1000;

  // 有序分片链（当前分片 URL -> 下一个分片 URL）用于精准后台预取
  final Map<String, String> _nextSegmentMap = {};
  // 下一分片预取内存缓存（前瞻最多 2 步、最多 4 个分片、总内存 <= 36MB，消费即删，零内存泄漏）
  final LinkedHashMap<String, _CachedPayload> _prefetchCache = LinkedHashMap();
  final Set<String> _prefetchInFlight = {};
  int _prefetchTotalBytes = 0;
  static final int _maxPrefetchSegments = (Platform.isAndroid || Platform.isIOS) ? 3 : 4;
  static const int _maxPrefetchBytes = 12 * 1024 * 1024;
  static final int _maxPrefetchTotalBytes =
      (Platform.isAndroid || Platform.isIOS) ? 20 * 1024 * 1024 : 36 * 1024 * 1024;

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

  /// 切集或离开播放页时释放预取切片内存
  void clearPrefetch() {
    _prefetchCache.clear();
    _prefetchInFlight.clear();
    _prefetchTotalBytes = 0;
    if (_nextSegmentMap.length > 2000) {
      _nextSegmentMap.clear();
    }
  }

  /// 系统内存紧张（iOS Jetsam / Android LowMemory）时立即释放全部缓存
  void handleMemoryPressure() {
    clearPrefetch();
    _metaCache.clear();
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

  void _schedulePrefetchNext(String currentUrl, {int depth = 2}) {
    var cursor = currentUrl;
    for (var step = 0; step < depth; step++) {
      final nextUrl = _nextSegmentMap[cursor];
      if (nextUrl == null || nextUrl.isEmpty) break;
      cursor = nextUrl;
      if (_prefetchCache.containsKey(nextUrl) || _prefetchInFlight.contains(nextUrl)) {
        continue;
      }
      _startSinglePrefetch(nextUrl);
    }
  }

  void _startSinglePrefetch(String nextUrl) {
    _prefetchInFlight.add(nextUrl);

    unawaited(() async {
      try {
        final uri = Uri.parse(nextUrl);
        final req = await _http.getUrl(uri);
        req.headers.set(HttpHeaders.userAgentHeader, SiteConstants.userAgent);
        req.headers.removeAll(HttpHeaders.refererHeader);
        final resp = await req.close().timeout(const Duration(seconds: 12));
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          await resp.drain<void>();
          return;
        }
        if (resp.contentLength > _maxPrefetchBytes) {
          await resp.drain<void>();
          return;
        }
        final bb = BytesBuilder(copy: false);
        var tooLarge = false;
        await for (final chunk in resp) {
          if (bb.length + chunk.length > _maxPrefetchBytes) {
            tooLarge = true;
            break;
          }
          bb.add(chunk);
        }
        if (tooLarge) return;
        final ct = resp.headers.contentType?.mimeType ?? 'video/mp2t';
        final data = bb.takeBytes();
        final prev = _prefetchCache.remove(nextUrl);
        if (prev != null) {
          _prefetchTotalBytes = (_prefetchTotalBytes - prev.bytes.length).clamp(0, 1 << 30);
        }
        _prefetchCache[nextUrl] = _CachedPayload(
          data,
          ct,
          DateTime.now().millisecondsSinceEpoch,
        );
        _prefetchTotalBytes += data.length;
        _evictPrefetchIfNeeded();
      } catch (_) {
      } finally {
        _prefetchInFlight.remove(nextUrl);
      }
    }());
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

        // 2) 命中下一分片预取缓存：0ms 内存秒吐，同时前瞻预取后续 2 片
        final segHit = _prefetchCache.remove(target);
        if (segHit != null) {
          _prefetchTotalBytes = (_prefetchTotalBytes - segHit.bytes.length).clamp(0, 1 << 30);
          _schedulePrefetchNext(target);
          req.response.persistentConnection = true;
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set(HttpHeaders.contentTypeHeader, segHit.contentType);
          req.response.headers.contentLength = segHit.bytes.length;
          req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
          req.response.add(segHit.bytes);
          await req.response.close();
          return;
        }
      }

      // 3) 未命中缓存：流式代理直连，若为已知分片则并发预取下一分片
      if (isGetNoRange && _nextSegmentMap.containsKey(target)) {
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
    for (final raw in const LineSplitter().convert(playlist)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#')) {
        if (line.contains('URI="')) {
          final replaced = line.replaceAllMapped(RegExp(r'URI="([^"]+)"'), (m) {
            final abs = baseUri.resolve(m.group(1)!).toString();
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

    // 建立顺序切片预取索引，并立即预热首片后的第二片
    if (mediaSegments.length >= 2) {
      if (_nextSegmentMap.length > 1500) {
        _nextSegmentMap.clear();
      }
      for (var i = 0; i < mediaSegments.length - 1; i++) {
        _nextSegmentMap[mediaSegments[i]] = mediaSegments[i + 1];
      }
      _schedulePrefetchNext(mediaSegments.first);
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
