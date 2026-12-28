import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import '../models/models.dart';

/// 跨三端（Android / iOS / Windows）Anime4K v4.0 GLSL 着色器管理器。
/// 注意：mpv 的 glsl-shaders 分隔符在 Windows 上必须为 `;`，在 Android / iOS / Unix 上必须为 `:`。
class Anime4kShaders {
  static Directory? _shaderDir;

  static const List<String> _allFiles = [
    'Anime4K_AutoDownscalePre_x2.glsl',
    'Anime4K_Clamp_Highlights.glsl',
    'Anime4K_Restore_CNN_M.glsl',
    'Anime4K_Restore_CNN_S.glsl',
    'Anime4K_Restore_CNN_Soft_M.glsl',
    'Anime4K_Upscale_CNN_x2_M.glsl',
    'Anime4K_Upscale_CNN_x2_S.glsl',
  ];

  static Future<Directory> ensureExtracted() async {
    if (_shaderDir != null && await _shaderDir!.exists()) {
      return _shaderDir!;
    }
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}anime4k_shaders');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    for (final name in _allFiles) {
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      if (!await file.exists() || await file.length() == 0) {
        final data = await rootBundle.load('assets/shaders/$name');
        await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      }
    }
    _shaderDir = dir;
    return dir;
  }

  static Future<String> buildShaderChain(Anime4kMode mode) async {
    if (mode == Anime4kMode.off || mode.shaders.isEmpty) return '';
    final dir = await ensureExtracted();
    final sep = Platform.isWindows ? ';' : ':';
    final paths = <String>[];
    for (final name in mode.shaders) {
      final f = File('${dir.path}${Platform.pathSeparator}$name');
      if (await f.exists()) {
        // Windows 路径统一用正斜杠，防止 libmpv 把反斜杠当转义字符吃掉
        paths.add(Platform.isWindows ? f.path.replaceAll('\\', '/') : f.path);
      }
    }
    return paths.join(sep);
  }
}
