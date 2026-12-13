import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'download_result.dart';

/// 把视频流式写入本地目录，返回最终文件路径。
Future<DownloadResult> downloadMedia({
  required String url,
  required String fileName,
  Map<String, String> headers = const {},
  void Function(double progress)? onProgress,
}) async {
  final uri = Uri.tryParse(url);
  if (uri == null) throw const FormatException('视频地址无效');

  final directory = await _resolveDirectory();
  final target = File('${directory.path}${Platform.pathSeparator}$fileName');

  final client = http.Client();
  try {
    final request = http.Request('GET', uri)..headers.addAll(headers);
    final response = await client.send(request);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('下载失败：HTTP ${response.statusCode}');
    }
    final total = response.contentLength ?? 0;
    var received = 0;
    final sink = target.openWrite();
    try {
      await for (final chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          onProgress?.call((received / total).clamp(0.0, 1.0));
        }
      }
    } finally {
      await sink.close();
    }
    onProgress?.call(1);
    return DownloadResult(location: target.path);
  } finally {
    client.close();
  }
}

Future<Directory> _resolveDirectory() async {
  Directory? base;
  try {
    base = await getDownloadsDirectory();
  } catch (_) {
    base = null;
  }
  if (base == null) {
    try {
      // 仅 Android 提供；其他平台会抛出未实现异常。
      base = await getExternalStorageDirectory();
    } catch (_) {
      base = null;
    }
  }
  base ??= await getApplicationDocumentsDirectory();
  final target = Directory('${base.path}${Platform.pathSeparator}抖抖');
  if (!await target.exists()) {
    await target.create(recursive: true);
  }
  return target;
}
