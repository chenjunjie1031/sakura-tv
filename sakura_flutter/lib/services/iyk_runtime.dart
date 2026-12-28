import 'dart:convert';
import 'dart:typed_data';

enum _MixOpType { xorQ, addQ, xorUshr, xorShl, rotL, rotR, imul, addK, xorK }

class _MixOp {
  final _MixOpType type;
  final int a;
  final int b;
  const _MixOp(this.type, [this.a = 0, this.b = 0]);
}

/// 每日动态脚本 window.__iyk 的纯 Dart 跨平台原生解析执行器。
/// 不硬编码当日魔数，自动解析算子序列、种子、位移与模数，过滤蜜罐假源并解密 data.enc。
class IykRuntime {
  final int d;
  final int _seed;
  final List<_MixOp> _ops;
  final int _okShift;
  final int _okMod;
  final int _okRem;
  final int _decShift;

  IykRuntime._({
    required this.d,
    required int seed,
    required List<_MixOp> ops,
    required int okShift,
    required int okMod,
    required int okRem,
    required int decShift,
  })  : _seed = seed,
        _ops = ops,
        _okShift = okShift,
        _okMod = okMod,
        _okRem = okRem,
        _decShift = decShift;

  static int _u32(int v) => v & 0xFFFFFFFF;

  static int _imul(int a, int b) {
    final aLo = a & 0xFFFF;
    final aHi = (a >>> 16) & 0xFFFF;
    final bLo = b & 0xFFFF;
    final bHi = (b >>> 16) & 0xFFFF;
    return _u32((aLo * bLo) + (((aHi * bLo + aLo * bHi) & 0xFFFF) << 16));
  }

  int _mix(int vIn, int qIn) {
    var v = _u32(vIn);
    final q = _u32(qIn);
    for (final op in _ops) {
      switch (op.type) {
        case _MixOpType.xorQ:
          v = _u32(v ^ q);
        case _MixOpType.addQ:
          v = _u32(v + q);
        case _MixOpType.xorUshr:
          v = _u32(v ^ (v >>> op.a));
        case _MixOpType.xorShl:
          v = _u32(v ^ _u32(v << op.a));
        case _MixOpType.rotL:
          v = _u32(_u32(v << op.a) | (v >>> op.b));
        case _MixOpType.rotR:
          v = _u32((v >>> op.a) | _u32(v << op.b));
        case _MixOpType.imul:
          v = _imul(v, op.a);
        case _MixOpType.addK:
          v = _u32(v + op.a);
        case _MixOpType.xorK:
          v = _u32(v ^ op.a);
      }
    }
    return v;
  }

  int _hash(String text) {
    var v = _seed;
    for (var i = 0; i < text.length; i++) {
      v = _mix(v, text.codeUnitAt(i) & 0xFF);
    }
    return v;
  }

  bool ok(String s) {
    final h = _hash(s) >>> _okShift;
    return (h % _okMod) == _okRem;
  }

  String dec(String enc, String s, int sid) {
    final raw = base64Decode(enc);
    var v = _hash('$s$sid');
    final out = Uint8List(raw.length);
    for (var i = 0; i < raw.length; i++) {
      v = _mix(v, i & 0xFF);
      out[i] = raw[i] ^ ((v >>> _decShift) & 0xFF);
    }
    return utf8.decode(out, allowMalformed: true);
  }

  static IykRuntime? fromHtml(String html) {
    final scriptRe = RegExp(r'<script[^>]*>(.*?)</script>', dotAll: true, caseSensitive: false);
    for (final m in scriptRe.allMatches(html)) {
      final body = m.group(1)?.trim() ?? '';
      if (body.contains('.__iyk=') || body.contains('.__iyk =')) {
        return fromScript(body);
      }
    }
    return null;
  }

  static IykRuntime? fromScript(String script) {
    final dVal = int.tryParse(RegExp(r'\bd\s*:\s*(\d+)').firstMatch(script)?.group(1) ?? '') ?? 0;

    final mMix = RegExp(
      r'function\s+([a-zA-Z0-9_$]+)\s*\(\s*([a-zA-Z0-9_$]+)\s*,\s*([a-zA-Z0-9_$]+)\s*\)\s*\{([^}]+)\}',
    ).firstMatch(script);
    final mHash = RegExp(
      r'function\s+([a-zA-Z0-9_$]+)\s*\(\s*([a-zA-Z0-9_$]+)\s*\)\s*\{([^}]+)\}',
    ).firstMatch(script);
    final mOk = RegExp(r'ok\s*:\s*function\s*\([^)]*\)\s*\{return\s+([^}]+)\}').firstMatch(script);
    final mDec = RegExp(r'dec\s*:\s*function\s*\([^)]*\)\s*\{([^}]+)\}').firstMatch(script);
    if (mMix == null || mHash == null || mOk == null || mDec == null) return null;

    final v = RegExp.escape(mMix.group(2)!);
    final q = RegExp.escape(mMix.group(3)!);
    final mixBody = mMix.group(4)!;

    final rXorQ = RegExp('^$v=\\($v\\^$q\\)>>>0\$');
    final rAddQ = RegExp('^$v=\\($v\\+$q\\)>>>0\$');
    final rXorUshr = RegExp('^$v=\\($v\\^\\($v>>>(\\d+)\\)\\)>>>0\$');
    final rXorShl = RegExp('^$v=\\($v\\^\\($v<<(\\d+)\\)\\)>>>0\$');
    final rRotL = RegExp('^$v=\\(\\($v<<(\\d+)\\)\\|\\($v>>>(\\d+)\\)\\)>>>0\$');
    final rRotR = RegExp('^$v=\\(\\($v>>>(\\d+)\\)\\|\\($v<<(\\d+)\\)\\)>>>0\$');
    final rImul = RegExp('^$v=Math\\.imul\\($v,(-?\\d+)\\)>>>0\$');
    final rAddK = RegExp('^$v=\\($v\\+(-?\\d+)\\)>>>0\$');
    final rXorK = RegExp('^$v=\\($v\\^(-?\\d+)\\)>>>0\$');

    final ops = <_MixOp>[];
    for (final raw in mixBody.split(';')) {
      final st = raw.trim();
      if (st.isEmpty || st.startsWith('return')) continue;
      if (rXorQ.hasMatch(st)) {
        ops.add(const _MixOp(_MixOpType.xorQ));
      } else if (rAddQ.hasMatch(st)) {
        ops.add(const _MixOp(_MixOpType.addQ));
      } else if (rXorUshr.hasMatch(st)) {
        ops.add(_MixOp(_MixOpType.xorUshr, int.parse(rXorUshr.firstMatch(st)!.group(1)!)));
      } else if (rXorShl.hasMatch(st)) {
        ops.add(_MixOp(_MixOpType.xorShl, int.parse(rXorShl.firstMatch(st)!.group(1)!)));
      } else if (rRotL.hasMatch(st)) {
        final g = rRotL.firstMatch(st)!;
        ops.add(_MixOp(_MixOpType.rotL, int.parse(g.group(1)!), int.parse(g.group(2)!)));
      } else if (rRotR.hasMatch(st)) {
        final g = rRotR.firstMatch(st)!;
        ops.add(_MixOp(_MixOpType.rotR, int.parse(g.group(1)!), int.parse(g.group(2)!)));
      } else if (rImul.hasMatch(st)) {
        ops.add(_MixOp(_MixOpType.imul, _u32(int.parse(rImul.firstMatch(st)!.group(1)!))));
      } else if (rAddK.hasMatch(st)) {
        ops.add(_MixOp(_MixOpType.addK, _u32(int.parse(rAddK.firstMatch(st)!.group(1)!))));
      } else if (rXorK.hasMatch(st)) {
        ops.add(_MixOp(_MixOpType.xorK, _u32(int.parse(rXorK.firstMatch(st)!.group(1)!))));
      } else {
        return null;
      }
    }

    final seedMatch = RegExp(r'var\s+[a-zA-Z0-9_$]+\s*=\s*(\d+)').firstMatch(mHash.group(3)!);
    if (seedMatch == null) return null;
    final seed = _u32(int.parse(seedMatch.group(1)!));

    final okMatch = RegExp(r'(?:>>>(\d+)\)?)?\s*%\s*(\d+)\s*===\s*(\d+)').firstMatch(mOk.group(1)!.trim());
    if (okMatch == null) return null;
    final okShift = int.tryParse(okMatch.group(1) ?? '') ?? 0;
    final okMod = int.parse(okMatch.group(2)!);
    final okRem = int.parse(okMatch.group(3)!);

    final decShift = int.tryParse(
          RegExp(r'\^\(\([a-zA-Z0-9_$]+>>>(\d+)\)&255\)').firstMatch(mDec.group(1)!)?.group(1) ?? '',
        ) ??
        0;

    return IykRuntime._(
      d: dVal,
      seed: seed,
      ops: ops,
      okShift: okShift,
      okMod: okMod,
      okRem: okRem,
      decShift: decShift,
    );
  }
}
