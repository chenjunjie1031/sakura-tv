import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import '../models/models.dart';

class GuardResponse {
  final int statusCode;
  final String body;
  const GuardResponse(this.statusCode, this.body);
}

/// 跨三端（Android / iOS / Windows）通用 HTTP 客户端，内置：
/// 1. /_guard/auto.js 双 Cookie 自动过盾（guardret RC4 + guardpow SHA-256 PoW）
/// 2. PoW 放入独立 Dart Isolate 解算，绝不阻塞 UI 帧率
/// 3. 并发单飞锁与空 Cookie 防覆盖，一次过盾全程复用
class GuardHttpClient {
  GuardHttpClient._();
  static final GuardHttpClient instance = GuardHttpClient._();

  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 60)
    ..maxConnectionsPerHost = 18
    ..autoUncompress = true
    ..badCertificateCallback = (cert, host, port) => true;

  final Map<String, String> _cookies = {};
  final Map<String, Future<GuardResponse>> _inflightGets = {};
  String _solvedGuard = '';
  Future<void>? _solvingFuture;

  static final RegExp _powRegex = RegExp(
    r'window\["__ccpow"\]=\{s:"([^"]+)",c:"([^"]*)",b:(\d+)',
  );

  Future<GuardResponse> get(
    String pathOrUrl, {
    String accept = 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    String? referer,
  }) {
    final fullUrl = pathOrUrl.startsWith('http')
        ? pathOrUrl
        : '${SiteConstants.baseUrl}$pathOrUrl';
    final dedupKey = '$fullUrl|$accept|${referer ?? ''}';
    final existing = _inflightGets[dedupKey];
    if (existing != null) return existing;

    final future = _getImpl(fullUrl, accept: accept, referer: referer);
    _inflightGets[dedupKey] = future;
    future.whenComplete(() {
      if (identical(_inflightGets[dedupKey], future)) {
        _inflightGets.remove(dedupKey);
      }
    });
    return future;
  }

  Future<GuardResponse> _getImpl(
    String fullUrl, {
    required String accept,
    String? referer,
  }) async {
    final uri = Uri.parse(fullUrl);
    final isSiteHost = uri.host.contains('yhdmtv.');

    if (isSiteHost && _solvingFuture != null) {
      await _solvingFuture;
    }

    var (res, setCookies) = await _rawGetWithRetry(uri, isSiteHost: isSiteHost, accept: accept, referer: referer);
    if (!isSiteHost) return res;

    for (var attempt = 0; attempt < 3; attempt++) {
      if (!res.body.contains('/_guard/auto.js')) {
        _mergeNormalCookies(setCookies);
        return res;
      }
      await _solveChallengeLocked(res.body, setCookies);
      final next = await _rawGetWithRetry(uri, isSiteHost: true, accept: accept, referer: referer);
      res = next.$1;
      setCookies = next.$2;
    }
    if (res.body.contains('/_guard/auto.js')) {
      throw StateError('站点安全校验未通过，请点击重试');
    }
    _mergeNormalCookies(setCookies);
    return res;
  }

  Future<(GuardResponse, Map<String, String>)> _rawGetWithRetry(
    Uri uri, {
    required bool isSiteHost,
    required String accept,
    String? referer,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await _rawGet(uri, isSiteHost: isSiteHost, accept: accept, referer: referer);
      } on SocketException {
        if (attempt == 1) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 150));
      } on HttpException {
        if (attempt == 1) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 150));
      } on HandshakeException {
        if (attempt == 1) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    }
    return _rawGet(uri, isSiteHost: isSiteHost, accept: accept, referer: referer);
  }

  void _mergeNormalCookies(Map<String, String> setCookies) {
    if (_solvingFuture != null || setCookies.isEmpty) return;
    for (final entry in setCookies.entries) {
      // 已过盾配对完成的 guard 不被并发普通响应轻易覆盖
      if (entry.key == 'guard' && _solvedGuard.isNotEmpty && _cookies['guard'] == _solvedGuard) {
        continue;
      }
      _cookies[entry.key] = entry.value;
    }
  }

  Future<(GuardResponse, Map<String, String>)> _rawGet(
    Uri uri, {
    required bool isSiteHost,
    required String accept,
    String? referer,
  }) async {
    final req = await _client.getUrl(uri);
    req.headers.set(HttpHeaders.userAgentHeader, SiteConstants.userAgent);
    req.headers.set(HttpHeaders.acceptHeader, accept);
    req.headers.set(HttpHeaders.acceptLanguageHeader, 'zh-CN,zh;q=0.9');
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
    if (referer != null) {
      if (referer.isNotEmpty) req.headers.set(HttpHeaders.refererHeader, referer);
    } else if (isSiteHost) {
      req.headers.set(HttpHeaders.refererHeader, '${SiteConstants.baseUrl}/');
    }
    if (isSiteHost && _cookies.isNotEmpty) {
      final cookieStr = _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');
      req.headers.set(HttpHeaders.cookieHeader, cookieStr);
    }

    final resp = await req.close().timeout(const Duration(seconds: 25));
    final setCookies = <String, String>{};
    if (isSiteHost) {
      for (final c in resp.cookies) {
        if (c.value.isEmpty) continue;
        if (c.name == 'guard' && c.value.length < 13) continue;
        setCookies[c.name] = c.value;
      }
    }
    final bytes = await resp
        .fold<BytesBuilder>(
          BytesBuilder(copy: false),
          (b, chunk) => b..add(chunk),
        )
        .timeout(const Duration(seconds: 25));
    final body = utf8.decode(bytes.takeBytes(), allowMalformed: true);
    return (GuardResponse(resp.statusCode, body), setCookies);
  }

  Future<void> _solveChallengeLocked(String html, Map<String, String> setCookies) async {
    if (_solvingFuture != null) {
      await _solvingFuture;
      return;
    }
    final completer = Completer<void>();
    _solvingFuture = completer.future;
    try {
      for (final entry in setCookies.entries) {
        if (entry.key != 'guard') {
          _cookies[entry.key] = entry.value;
        }
      }
      final guard = setCookies['guard'] ?? _cookies['guard'];
      if (guard != null && guard.length >= 13) {
        final guardret = _computeGuardret(guard);
        if (guardret.isEmpty) return;
        String? guardpow = _cookies['guardpow'];
        final m = _powRegex.firstMatch(html);
        if (m != null) {
          final seed = m.group(1)!;
          final challenge = m.group(2)!;
          final bits = int.parse(m.group(3)!);
          if (challenge.isEmpty || guardpow == null || !guardpow.startsWith('$challenge.')) {
            final nonce = await Isolate.run(() => _solvePowSync(seed, challenge, bits));
            guardpow = challenge.isNotEmpty ? '$challenge.$nonce' : '$nonce';
          }
        }
        // 原子写入同一套配对的 guard / guardret / guardpow，杜绝并发错配
        _cookies['guard'] = guard;
        _cookies['guardret'] = guardret;
        if (guardpow != null && guardpow.isNotEmpty) {
          _cookies['guardpow'] = guardpow;
        }
        _solvedGuard = guard;
      }
    } finally {
      _solvingFuture = null;
      completer.complete();
    }
  }

  static Uint8List _rc4(String data, String key) {
    final s = List<int>.generate(256, (i) => i);
    final kb = key.codeUnits.map((c) => c & 0xFF).toList();
    var j = 0;
    for (var i = 0; i < 256; i++) {
      j = (j + s[i] + kb[i % kb.length]) & 0xFF;
      final tmp = s[i];
      s[i] = s[j];
      s[j] = tmp;
    }
    var i = 0;
    j = 0;
    final out = Uint8List(data.length);
    for (var idx = 0; idx < data.length; idx++) {
      i = (i + 1) & 0xFF;
      j = (j + s[i]) & 0xFF;
      final tmp = s[i];
      s[i] = s[j];
      s[j] = tmp;
      final k = s[(s[i] + s[j]) & 0xFF];
      out[idx] = (data.codeUnitAt(idx) & 0xFF) ^ k;
    }
    return out;
  }

  static String _computeGuardret(String guard) {
    if (guard.length < 13) return '';
    final key = guard.substring(0, 8);
    final num = int.tryParse(guard.substring(12), radix: 10);
    if (num == null) return '';
    final plain = (num * 2 + 16).toString();
    return base64Encode(_rc4(plain, key));
  }

  static int _solvePowSync(String seed, String challenge, int bits) {
    final targetBits = 15 + bits;
    final fullZeroBytes = targetBits ~/ 8;
    final remBits = targetBits % 8;
    final mask = remBits > 0 ? ((0xFF << (8 - remBits)) & 0xFF) : 0;
    final prefix = utf8.encode('$seed$challenge');

    for (var nonce = 0; nonce < 50000000; nonce++) {
      final nonceBytes = ascii.encode(nonce.toString());
      final input = Uint8List(prefix.length + nonceBytes.length);
      input.setRange(0, prefix.length, prefix);
      input.setRange(prefix.length, input.length, nonceBytes);
      final d = sha256.convert(input).bytes;
      var ok = true;
      for (var i = 0; i < fullZeroBytes; i++) {
        if (d[i] != 0) {
          ok = false;
          break;
        }
      }
      if (ok && (remBits == 0 || (d[fullZeroBytes] & mask) == 0)) {
        return nonce;
      }
    }
    throw StateError('PoW 解算失败');
  }
}
