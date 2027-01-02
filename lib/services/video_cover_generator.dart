import 'dart:typed_data';

import 'video_cover_generator_stub.dart'
    if (dart.library.js_interop) 'video_cover_generator_web.dart'
    if (dart.library.io) 'video_cover_generator_io.dart'
    as impl;

/// 自动从视频提取封面的函数签名；失败或无法解码时返回 null。
///
/// 返回 JPEG 字节（约 480px 以内），用于私信视频消息的封面图与发送前预览。
typedef ImVideoCoverGenerator = Future<Uint8List?> Function(
  Uint8List videoBytes,
  String fileName,
);

/// 从视频字节自动抽取一帧作为封面（原生端用系统视频接口，Web 端用 video + canvas）。
Future<Uint8List?> generateVideoCover(Uint8List videoBytes, String fileName) {
  return impl.generateVideoCover(videoBytes, fileName);
}
