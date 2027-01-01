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

class _PlaylistSegmentEntry {
  final String url;
  final double startSec;
  final double endSec;
  const _PlaylistSegmentEntry({
    required this.url,
    required this.startSec,
    required this.endSec,
  });
}

class _ParsedByteRange {
  final int start;
  final int end; // inclusive
  final bool isFullFromZero;
  const _ParsedByteRange({
    required this.start,
    required this.end,
    required this.isFullFromZero,
  });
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

  // m3u8 分片时间线索引（支持断点续看 / 拖进度条 / 二次命中 _metaCache 时直接定位第 K 片秒预热）
  final LinkedHashMap<String, List<_PlaylistSegmentEntry>> _playlistTimelineCache = LinkedHashMap();
  List<_PlaylistSegmentEntry> _activeTimeline = const [];
  double? _pendingStartSec;
  String? _pendingResumeAnchorUrl;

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

  Future<String> wrapUrl(String remoteUrl, {Duration? startPosition}) async {
    if (startPosition != null && startPosition.inMilliseconds > 1000) {
      _pendingStartSec = startPosition.inMilliseconds / 1000.0;
    } else {
      _pendingStartSec = null;
      _pendingResumeAnchorUrl = null;
    }
    final p = await ensureStarted();
    final encoded = Uri.encodeQueryComponent(remoteUrl);
    return 'http://127.0.0.1:$p/p?u=$encoded';
  }

  /// 复用代理持久 Keep-Alive 连接池探测线路可用性，并在成功时顺手把重写后的 m3u8 + 时间线写入缓存：
  /// 选定最佳源开播时直接 0ms 内存秒吐 m3u8 且复用已握手 TLS 连接，省掉一整次网络 RTT。
  Future<bool> probeAndPreheatM3u8(
    String remoteUrl, {
    Duration timeout = const Duration(milliseconds: 1800),
  }) async {
    try {
      await ensureStarted();
      if (_getMeta(remoteUrl) != null) return true;
      final uri = Uri.parse(remoteUrl);
      final req = await _http.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.userAgentHeader, SiteConstants.userAgent);
      req.headers.removeAll(HttpHeaders.refererHeader);
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        await resp.drain<void>();
        return false;
      }
      final ct = resp.headers.contentType?.mimeType ?? '';
      final isM3u8 = uri.path.toLowerCase().endsWith('.m3u8') || ct.contains('mpegurl');
      if (!isM3u8) {
        // 非 HLS 直链仅验首包可读即返回，不下载完整大文件
        await for (final _ in resp.timeout(timeout)) {
          break;
        }
        return true;
      }
      final bb = BytesBuilder(copy: false);
      const maxProbePlaylistBytes = 2 * 1024 * 1024;
      await for (final chunk in resp.timeout(timeout)) {
        if (bb.length + chunk.length > maxProbePlaylistBytes) {
          return false;
        }
        bb.add(chunk);
      }
      final rawText = utf8.decode(bb.takeBytes(), allowMalformed: true);
      if (!rawText.contains('#EXTM3U')) return false;
      final cleaned = rawText.contains('#EXT-X-DISCONTINUITY') ? _stripM3u8Ads(rawText) : rawText;
      final rewritten = _rewritePlaylistAndIndex(
        cleaned,
        uri,
        playlistKey: remoteUrl,
        activatePreheat: false,
      );
      final outBytes = Uint8List.fromList(utf8.encode(rewritten));
      _putMeta(remoteUrl, outBytes, 'application/vnd.apple.mpegurl; charset=utf-8');
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 断点续看或手动 Seek 时立刻通知代理目标时间点，0ms 抢占并发槽位预取目标分片窗口
  void hintSeekPosition(Duration position) {
    final sec = position.inMilliseconds / 1000.0;
    if (sec < 0) return;
    _pendingStartSec = sec > 1.0 ? sec : null;
    _pendingResumeAnchorUrl = null;
    final anchor = _segmentUrlForTime(_activeTimeline, sec);
    if (anchor != null) {
      _lastServedSegmentUrl = anchor;
      _schedulePrefetchNext(anchor, includeAnchor: true, allowPreemptDisjoint: true);
    }
  }

  /// 切集或离开播放页时释放预取切片内存并中止过期预取任务
  void clearPrefetch() {
    _prefetchEpoch++;
    _activePrefetches = 0;
    _prefetchQueue.clear();
    _prefetchCache.clear();
    _prefetchInFlight.clear();
    _prefetchTotalBytes = 0;
    _lastServedSegmentUrl = null;
    _pendingStartSec = null;
    _pendingResumeAnchorUrl = null;
    _activeTimeline = const [];
    if (_nextSegmentMap.length > 2000) {
      _nextSegmentMap.clear();
    }
  }

  /// 系统内存紧张（iOS Jetsam / Android LowMemory）时立即释放全部缓存
  void handleMemoryPressure() {
    clearPrefetch();
    _metaCache.clear();
    _metaPrefetchInFlight.clear();
    _playlistTimelineCache.clear();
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

  String? _segmentUrlForTime(List<_PlaylistSegmentEntry> timeline, double sec) {
    if (timeline.isEmpty) return null;
    if (sec <= 0) return timeline.first.url;
    for (final entry in timeline) {
      if (sec < entry.endSec) {
        return entry.url;
      }
    }
    return timeline.last.url;
  }

  void _activateTimelineAndPreheat(List<_PlaylistSegmentEntry> timeline) {
    if (timeline.isEmpty) return;
    _activeTimeline = timeline;
    if (_nextSegmentMap.length > 1500) {
      _nextSegmentMap.clear();
    }
    for (var i = 0; i < timeline.length - 1; i++) {
      _nextSegmentMap[timeline[i].url] = timeline[i + 1].url;
    }
    final startSec = _pendingStartSec;
    if (startSec != null && startSec > 1.0) {
      final resumeAnchor = _segmentUrlForTime(timeline, startSec) ?? timeline.first.url;
      _pendingResumeAnchorUrl = resumeAnchor != timeline.first.url ? resumeAnchor : null;
      _lastServedSegmentUrl = resumeAnchor;
      _schedulePrefetchNext(resumeAnchor, includeAnchor: true, allowPreemptDisjoint: true);
    } else {
      _pendingResumeAnchorUrl = null;
      _lastServedSegmentUrl = timeline.first.url;
      _schedulePrefetchNext(timeline.first.url, includeAnchor: true);
    }
  }

  bool _isInitialProbeBeforeResume(String targetUrl) {
    final resumeAnchor = _pendingResumeAnchorUrl;
    if (resumeAnchor == null) return false;
    if (targetUrl == resumeAnchor) {
      _pendingResumeAnchorUrl = null;
      return false;
    }
    if (_activeTimeline.isNotEmpty && targetUrl == _activeTimeline.first.url) {
      return true;
    }
    _pendingResumeAnchorUrl = null;
    return false;
  }

  void _schedulePrefetchNext(
    String anchorUrl, {
    bool includeAnchor = false,
    bool allowPreemptDisjoint = true,
  }) {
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

    final windowSet = targets.toSet();

    // 检测到断点续看 / 大幅 Seek 跳跃（所有在途预取均不在新窗口内，且锚点也不在途）：
    // 立刻切换 epoch 中止旧位置下载并归零并发计数，让新位置窗口 0ms 抢占全部并发连接
    if (allowPreemptDisjoint &&
        _prefetchInFlight.isNotEmpty &&
        !_prefetchInFlight.containsKey(anchorUrl) &&
        _prefetchInFlight.keys.every((u) => !windowSet.contains(u))) {
      _prefetchEpoch++;
      _activePrefetches = 0;
      _prefetchInFlight.clear();
      _prefetchQueue.clear();
      _prefetchCache.removeWhere((k, v) {
        if (windowSet.contains(k) || k == anchorUrl) return false;
        _prefetchTotalBytes = (_prefetchTotalBytes - v.bytes.length).clamp(0, 1 << 30);
        return true;
      });
    } else {
      // 常规滚动推进：仅剔除队列里不再属于新窗口的旧待发项
      _prefetchQueue.removeWhere((u) => !windowSet.contains(u));
    }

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
        if (epoch != _prefetchEpoch) return;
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

  _ParsedByteRange? _parseByteRange(String? rangeHeader, int totalLength) {
    if (rangeHeader == null || rangeHeader.trim().isEmpty || totalLength <= 0) {
      return null;
    }
    final m = RegExp(r'^bytes=(\d*)-(\d*)$', caseSensitive: false).firstMatch(rangeHeader.trim());
    if (m == null) return null;
    final startStr = m.group(1) ?? '';
    final endStr = m.group(2) ?? '';
    if (startStr.isEmpty && endStr.isEmpty) return null;

    int start;
    int end;
    if (startStr.isEmpty) {
      final suffixLen = int.tryParse(endStr) ?? 0;
      if (suffixLen <= 0) return null;
      start = (totalLength - suffixLen).clamp(0, totalLength - 1);
      end = totalLength - 1;
    } else {
      start = int.tryParse(startStr) ?? -1;
      if (start < 0 || start >= totalLength) return null;
      if (endStr.isEmpty) {
        end = totalLength - 1;
      } else {
        end = (int.tryParse(endStr) ?? (totalLength - 1)).clamp(start, totalLength - 1);
      }
    }
    return _ParsedByteRange(
      start: start,
      end: end,
      isFullFromZero: start == 0 && end == totalLength - 1,
    );
  }

  bool _isFullRangeHeader(String? rangeHeader) {
    if (rangeHeader == null || rangeHeader.trim().isEmpty) return true;
    return rangeHeader.trim().toLowerCase() == 'bytes=0-';
  }

  void _writeSegmentPayload(HttpRequest req, _CachedPayload payload, {String? rangeHeader}) {
    req.response.persistentConnection = true;
    req.response.headers.set(HttpHeaders.contentTypeHeader, payload.contentType);
    req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');

    if (rangeHeader != null && rangeHeader.trim().isNotEmpty) {
      final parsed = _parseByteRange(rangeHeader, payload.bytes.length);
      if (parsed != null) {
        final slice = (parsed.start == 0 && parsed.end == payload.bytes.length - 1)
            ? payload.bytes
            : Uint8List.sublistView(payload.bytes, parsed.start, parsed.end + 1);
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes ${parsed.start}-${parsed.end}/${payload.bytes.length}',
        );
        req.response.headers.contentLength = slice.length;
        req.response.add(slice);
        return;
      }
    }

    req.response.statusCode = HttpStatus.ok;
    req.response.headers.contentLength = payload.bytes.length;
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
      final isGet = method == 'GET';
      final isFullGet = isGet && _isFullRangeHeader(range);

      // 1) 命中 m3u8 / key 元数据缓存：0ms 直接响应（若为 m3u8 则同步按最新断点激活时间线与预取）
      if (isFullGet) {
        final metaHit = _getMeta(target);
        if (metaHit != null) {
          final cachedTimeline = _playlistTimelineCache[target];
          if (cachedTimeline != null && cachedTimeline.isNotEmpty) {
            _activateTimelineAndPreheat(cachedTimeline);
          }
          _writeSegmentPayload(req, metaHit, rangeHeader: range);
          await req.response.close();
          return;
        }
      }

      // 2) 命中已完成的预取缓存（兼容 FFmpeg Seek 后发出的 Range: bytes=0- 或局部字节探测 Range）
      if (isGet) {
        final segHit = isFullGet ? _prefetchCache.remove(target) : _prefetchCache[target];
        if (segHit != null) {
          if (isFullGet) {
            _prefetchTotalBytes = (_prefetchTotalBytes - segHit.bytes.length).clamp(0, 1 << 30);
          }
          _lastServedSegmentUrl = target;
          _schedulePrefetchNext(target);
          _writeSegmentPayload(req, segHit, rangeHeader: range);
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
            if (isFullGet) {
              final cachedCopy = _prefetchCache.remove(target);
              if (cachedCopy != null) {
                _prefetchTotalBytes = (_prefetchTotalBytes - cachedCopy.bytes.length).clamp(0, 1 << 30);
              }
            }
            _writeSegmentPayload(req, payload, rangeHeader: range);
            await req.response.close();
            return;
          }
        }
      }

      // 4) 未命中缓存：流式代理直连；无论是否携带 Range（Seek/断点续看），只要命中分片链一律推进预取！
      //    但若断点续看前 libmpv 正在探测第 0 片解码参数，不冲掉已在并发下载中的断点窗口
      if (isGet && _nextSegmentMap.containsKey(target) && !_isInitialProbeBeforeResume(target)) {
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
        final rewritten = _rewritePlaylistAndIndex(cleaned, uri, playlistKey: target);
        final outBytes = Uint8List.fromList(utf8.encode(rewritten));
        const playlistCt = 'application/vnd.apple.mpegurl; charset=utf-8';
        _putMeta(target, outBytes, playlistCt);

        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(HttpHeaders.contentTypeHeader, playlistCt);
        req.response.headers.contentLength = outBytes.length;
        req.response.add(outBytes);
        await req.response.close();
      } else if (isKey && isFullGet) {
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

  String _rewritePlaylistAndIndex(
    String playlist,
    Uri baseUri, {
    required String playlistKey,
    bool activatePreheat = true,
  }) {
    final sb = StringBuffer();
    final timeline = <_PlaylistSegmentEntry>[];
    final keyUrls = <String>{};
    var cursorSec = 0.0;
    var nextDurSec = 4.0;

    for (final raw in const LineSplitter().convert(playlist)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#')) {
        if (line.startsWith('#EXTINF:')) {
          final parsed = double.tryParse(line.substring(8).split(',').first.trim());
          if (parsed != null && parsed > 0) {
            nextDurSec = parsed;
          }
          sb.writeln(line);
        } else if (line.contains('URI="')) {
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
          final dur = nextDurSec > 0 ? nextDurSec : 4.0;
          timeline.add(_PlaylistSegmentEntry(
            url: abs,
            startSec: cursorSec,
            endSec: cursorSec + dur,
          ));
          cursorSec += dur;
          nextDurSec = 4.0;
        }
        sb.writeln(_wrapSync(abs));
      }
    }

    // 预热 AES-128 解密密钥，减少首帧解密往返延迟
    if (activatePreheat) {
      for (final k in keyUrls.take(2)) {
        _prefetchMetaKey(k);
      }
    }

    // 缓存分片时间线索引并按需立即激活并发预取窗口（探测备选线路时仅建索引不预取 TS）
    if (timeline.isNotEmpty) {
      _playlistTimelineCache.remove(playlistKey);
      _playlistTimelineCache[playlistKey] = timeline;
      while (_playlistTimelineCache.length > _maxMetaEntries) {
        _playlistTimelineCache.remove(_playlistTimelineCache.keys.first);
      }
      if (activatePreheat) {
        _activateTimelineAndPreheat(timeline);
      }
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
