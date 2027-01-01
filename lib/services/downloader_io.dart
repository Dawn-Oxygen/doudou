import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'download_result.dart';
import 'gallery_saver.dart';

/// 测试可替换的相册写入钩子，签名与 [saveToGallery] 一致。
typedef GallerySaveHook =
    Future<bool> Function(String filePath, {required bool isVideo});

/// 把视频流式写入本地目录，返回最终文件路径。
///
/// 先写入 `<fileName>.part`，中断后再次保存会带 `Range` 续传；
/// 服务端不支持 Range（返回 200）时从头覆盖重下。
Future<DownloadResult> downloadMedia({
  required String url,
  required String fileName,
  Map<String, String> headers = const {},
  void Function(double progress)? onProgress,
  Future<Directory> Function()? resolveDirectory,
  GallerySaveHook? saveToGalleryHook,
}) async {
  final uri = Uri.tryParse(url);
  if (uri == null) throw const FormatException('视频地址无效');

  final directory = await (resolveDirectory ?? _resolveDirectory)();
  final target = File('${directory.path}${Platform.pathSeparator}$fileName');
  final part = File('${target.path}.part');

  final client = http.Client();
  try {
    var existing = await part.exists() ? await part.length() : 0;
    final request = http.Request('GET', uri)..headers.addAll(headers);
    if (existing > 0) request.headers['Range'] = 'bytes=$existing-';
    final response = await client.send(request);
    final resumable = existing > 0 && response.statusCode == 206;
    if (!resumable) existing = 0;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('下载失败：HTTP ${response.statusCode}');
    }
    final total = existing + (response.contentLength ?? 0);
    var received = existing;
    final sink = part.openWrite(
      mode: resumable ? FileMode.append : FileMode.write,
    );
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
    if (await target.exists()) await target.delete();
    await part.rename(target.path);

    // Android / iOS：顺手写进系统相册；成功后清理落盘的源文件。
    var savedToGallery = false;
    final kind = galleryMediaType(fileName);
    if (kind != null) {
      final saver = saveToGalleryHook ?? saveToGallery;
      try {
        savedToGallery = await saver(
          target.path,
          isVideo: kind == GalleryMediaType.video,
        );
      } catch (_) {
        savedToGallery = false;
      }
    }
    if (savedToGallery) {
      try {
        await target.delete();
      } catch (_) {}
    }

    onProgress?.call(1);
    return DownloadResult(
      location: target.path,
      savedToGallery: savedToGallery,
    );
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
