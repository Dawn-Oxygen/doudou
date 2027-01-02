import 'dart:io';
import 'dart:typed_data';

import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail.dart';
import 'package:path_provider/path_provider.dart';

/// 原生端（Android / iOS / macOS / Windows / Linux）自动抽帧：
/// 先把视频字节落到临时文件，交给系统视频接口生成 JPEG 封面，再清理临时文件。
Future<Uint8List?> generateVideoCover(
  Uint8List videoBytes,
  String fileName,
) async {
  if (videoBytes.isEmpty) return null;
  final tempDir = await getTemporaryDirectory();
  final separator = Platform.pathSeparator;
  final stamp = DateTime.now().microsecondsSinceEpoch;
  final srcPath = '${tempDir.path}$separator$_tempName($stamp, fileName)';
  final file = File(srcPath);
  try {
    await file.writeAsBytes(videoBytes, flush: true);
    final thumbnail = FcNativeVideoThumbnail();
    final bytes = await thumbnail.saveThumbnailToBytes(
      srcFile: srcPath,
      width: 480,
      height: 480,
      quality: 85,
    );
    return bytes != null && bytes.isNotEmpty ? bytes : null;
  } catch (_) {
    return null;
  } finally {
    try {
      if (file.existsSync()) await file.delete();
    } catch (_) {
      // 清理临时文件失败不影响封面结果。
    }
  }
}

String _tempName(int stamp, String fileName) {
  final lower = fileName.toLowerCase();
  final dot = lower.lastIndexOf('.');
  const allowed = {'.mp4', '.mov', '.m4v', '.3gp', '.mkv', '.webm', '.avi'};
  final ext = dot > 0 && allowed.contains(lower.substring(dot))
      ? lower.substring(dot)
      : '.mp4';
  return 'im_video_$stamp$ext';
}
