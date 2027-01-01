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
          for (var i = 0; i < 8; i++) ...[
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
    expect(segUrls.length, 8);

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
}
