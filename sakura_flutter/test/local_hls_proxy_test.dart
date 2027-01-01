import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sakura_tv/services/local_hls_proxy.dart';

void main() {
  late HttpServer upstream;
  late LocalHlsProxy proxy;
  late Map<String, int> hitCounts;
  late int upstreamPort;

  Future<String> fetchText(String url) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(url));
      final resp = await req.close();
      expect(resp.statusCode, HttpStatus.ok);
      return await utf8.decodeStream(resp);
    } finally {
      client.close(force: true);
    }
  }

  Future<(int, String, String?)> fetchWithRange(String url, {String? range}) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(url));
      if (range != null) {
        req.headers.set(HttpHeaders.rangeHeader, range);
      }
      final resp = await req.close();
      final body = await utf8.decodeStream(resp);
      final cr = resp.headers.value(HttpHeaders.contentRangeHeader);
      return (resp.statusCode, body, cr);
    } finally {
      client.close(force: true);
    }
  }

  setUp(() async {
    hitCounts = <String, int>{};
    upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstreamPort = upstream.port;
    upstream.listen((req) async {
      final path = req.uri.path;
      hitCounts[path] = (hitCounts[path] ?? 0) + 1;

      if (path == '/playlist.m3u8') {
        req.response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
        final lines = <String>[
          '#EXTM3U',
          '#EXT-X-VERSION:3',
          '#EXT-X-TARGETDURATION:4',
          '#EXT-X-KEY:METHOD=AES-128,URI="enc.key"',
          for (var i = 0; i < 20; i++) ...[
            '#EXTINF:4.0,',
            'seg$i.ts',
          ],
          '#EXT-X-ENDLIST',
        ];
        req.response.write(lines.join('\n'));
        await req.response.close();
        return;
      }

      if (path == '/enc.key') {
        req.response.headers.contentType = ContentType.binary;
        req.response.add(List<int>.filled(16, 42));
        await req.response.close();
        return;
      }

      if (path.startsWith('/seg') && path.endsWith('.ts')) {
        // 模拟限速 CDN 分片下载耗时，验证在途 Single-Flight 合并
        await Future<void>.delayed(const Duration(milliseconds: 90));
        req.response.headers.contentType = ContentType('video', 'mp2t');
        req.response.write('PAYLOAD_$path');
        await req.response.close();
        return;
      }

      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
    });

    proxy = LocalHlsProxy.forTesting();
  });

  tearDown(() async {
    await proxy.closeForTesting();
    await upstream.close(force: true);
  });

  test('LocalHlsProxy coalesces in-flight prefetch requests without duplicate CDN fetches', () async {
    final m3u8Url = 'http://127.0.0.1:$upstreamPort/playlist.m3u8';
    final wrappedM3u8 = await proxy.wrapUrl(m3u8Url);

    // 1. 拉取 m3u8：自动触发 AES-128 key 预热 + 首片与后续多片并发预取
    final rewritten = await fetchText(wrappedM3u8);
    final segUrls = const LineSplitter()
        .convert(rewritten)
        .map((e) => e.trim())
        .where((e) => e.startsWith('http://127.0.0.1:'))
        .toList();
    expect(segUrls.length, 20);

    // 2. 紧接着立刻请求第 0/1/2 片（此时正处于后台预取在途中），应命中 Single-Flight 零重复拉流
    final results = await Future.wait([
      fetchText(segUrls[0]),
      fetchText(segUrls[1]),
      fetchText(segUrls[2]),
    ]);
    expect(results[0], 'PAYLOAD_/seg0.ts');
    expect(results[1], 'PAYLOAD_/seg1.ts');
    expect(results[2], 'PAYLOAD_/seg2.ts');

    // 每个分片只向上游 CDN 发起过 1 次请求，杜绝重复下载浪费带宽
    expect(hitCounts['/seg0.ts'], 1);
    expect(hitCounts['/seg1.ts'], 1);
    expect(hitCounts['/seg2.ts'], 1);

    // 等待并发预取把后续分片也提前拉入内存
    await Future<void>.delayed(const Duration(milliseconds: 220));
    expect((hitCounts['/seg3.ts'] ?? 0), 1);
    expect((hitCounts['/seg4.ts'] ?? 0), 1);
    expect((hitCounts['/enc.key'] ?? 0), 1);
  });

  test('LocalHlsProxy scales up prefetch depth and concurrency in high-speed mode', () {
    final normalDepth = proxy.prefetchDepthForTesting;
    final normalConc = proxy.maxConcurrentPrefetchesForTesting;

    proxy.setHighSpeedMode(true);
    expect(proxy.prefetchDepthForTesting, greaterThan(normalDepth));
    expect(proxy.maxConcurrentPrefetchesForTesting, greaterThan(normalConc));

    proxy.setHighSpeedMode(false);
    expect(proxy.prefetchDepthForTesting, normalDepth);
    expect(proxy.maxConcurrentPrefetchesForTesting, normalConc);
  });

  test('Resume playback preheats target segment window and serves Range requests from prefetch cache', () async {
    final m3u8Url = 'http://127.0.0.1:$upstreamPort/playlist.m3u8';
    // 模拟断点续看：上次看到 41 秒（每片 4 秒，对应第 10 片 seg10.ts）
    final wrappedM3u8 = await proxy.wrapUrl(m3u8Url, startPosition: const Duration(seconds: 41));

    final rewritten = await fetchText(wrappedM3u8);
    final segUrls = const LineSplitter()
        .convert(rewritten)
        .map((e) => e.trim())
        .where((e) => e.startsWith('http://127.0.0.1:'))
        .toList();

    // 模拟 libmpv 打开解码器前先探测 seg0.ts，不应冲掉已启动的 seg10.. 断点预取窗口
    final probe0 = await fetchText(segUrls[0]);
    expect(probe0, 'PAYLOAD_/seg0.ts');
    expect(hitCounts['/seg1.ts'], isNull);

    // 紧接着 libmpv seek 到断点，携带 Range: bytes=0- 拉取 seg10.ts，必须命中在途/缓存并返回 206
    final (code10, body10, cr10) = await fetchWithRange(segUrls[10], range: 'bytes=0-');
    expect(code10, HttpStatus.partialContent);
    expect(body10, 'PAYLOAD_/seg10.ts');
    expect(cr10, 'bytes 0-${body10.length - 1}/${body10.length}');
    expect(hitCounts['/seg10.ts'], 1);

    // 模拟局部字节探测 Range: bytes=0-6，再读全量，同样命中缓存且推进后续预取
    final (code11Part, body11Part, cr11Part) = await fetchWithRange(segUrls[11], range: 'bytes=0-6');
    expect(code11Part, HttpStatus.partialContent);
    expect(body11Part, 'PAYLOAD');
    expect(cr11Part, 'bytes 0-6/${'PAYLOAD_/seg11.ts'.length}');

    final (code11Full, body11Full, _) = await fetchWithRange(segUrls[11], range: 'bytes=0-');
    expect(code11Full, HttpStatus.partialContent);
    expect(body11Full, 'PAYLOAD_/seg11.ts');
    expect(hitCounts['/seg11.ts'], 1);

    // 验证后续分片已被自动预取（即使前面一直带着 Range 头）
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(hitCounts['/seg12.ts'], 1);
    expect(hitCounts['/seg13.ts'], 1);
  });

  test('Cached m3u8 re-entry still preheats new resume position without refetching playlist', () async {
    final m3u8Url = 'http://127.0.0.1:$upstreamPort/playlist.m3u8';
    // 第一次从头进入，m3u8 进 _metaCache
    final firstUrl = await proxy.wrapUrl(m3u8Url);
    await fetchText(firstUrl);
    expect(hitCounts['/playlist.m3u8'], 1);

    // 离开播放页清空分片预取（保留 _metaCache）
    proxy.clearPrefetch();

    // 5 分钟内再次断点续看进入（60s 对应 seg15.ts）：命中 _metaCache，同时必须直接预取 seg15+
    final secondUrl = await proxy.wrapUrl(m3u8Url, startPosition: const Duration(seconds: 61));
    await fetchText(secondUrl);
    expect(hitCounts['/playlist.m3u8'], 1); // m3u8 命中缓存零回源

    await Future<void>.delayed(const Duration(milliseconds: 220));
    expect(hitCounts['/seg15.ts'], 1);
    expect(hitCounts['/seg16.ts'], 1);
  });

  test('probeAndPreheatM3u8 caches playlist without wasting TS bandwidth until playback opens', () async {
    final m3u8Url = 'http://127.0.0.1:$upstreamPort/playlist.m3u8';
    final alive = await proxy.probeAndPreheatM3u8(m3u8Url);
    expect(alive, isTrue);
    expect(hitCounts['/playlist.m3u8'], 1);

    // 探测阶段不应提前下载备选线路的 TS 分片，零流量浪费
    await Future<void>.delayed(const Duration(milliseconds: 160));
    expect(hitCounts['/seg0.ts'], isNull);

    // 真正选定该线路开播时：m3u8 直接 0ms 命中缓存（上游依然仅 1 次请求），并立刻激活首片预取
    final wrapped = await proxy.wrapUrl(m3u8Url);
    await fetchText(wrapped);
    expect(hitCounts['/playlist.m3u8'], 1);

    await Future<void>.delayed(const Duration(milliseconds: 180));
    expect(hitCounts['/seg0.ts'], 1);
    expect(hitCounts['/seg1.ts'], 1);
  });
}
