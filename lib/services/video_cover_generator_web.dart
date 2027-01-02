import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Web 端自动抽帧：把视频字节转成 Blob URL，用离屏 video 解码后 seek 到约 0.5s，
/// 再用 OffscreenCanvas 画一帧并导出 JPEG。浏览器不支持或解码失败时返回 null，
/// 由界面回退为手动选择封面。
Future<Uint8List?> generateVideoCover(
  Uint8List videoBytes,
  String fileName,
) async {
  if (videoBytes.isEmpty) return null;
  final blob = web.Blob(
    <JSAny>[videoBytes.toJS].toJS,
    web.BlobPropertyBag(type: _mimeType(fileName)),
  );
  final url = web.URL.createObjectURL(blob);
  final video = web.HTMLVideoElement()
    ..muted = true
    ..preload = 'auto'
    ..src = url;
  final completer = Completer<Uint8List?>();
  var seeking = false;
  var started = false;

  void cleanup() {
    try {
      web.URL.revokeObjectURL(url);
    } catch (_) {}
    try {
      video
        ..removeAttribute('src')
        ..load();
    } catch (_) {}
  }

  void finish(Uint8List? bytes) {
    if (completer.isCompleted) return;
    cleanup();
    completer.complete(bytes);
  }

  Future<void> capture() async {
    if (started) return;
    started = true;
    try {
      final vw = video.videoWidth;
      final vh = video.videoHeight;
      if (vw <= 0 || vh <= 0) {
        finish(null);
        return;
      }
      const maxSide = 480;
      final scale = vw >= vh ? maxSide / vw : maxSide / vh;
      final width = (vw * scale).clamp(1, maxSide).toInt();
      final height = (vh * scale).clamp(1, maxSide).toInt();
      final canvas = web.OffscreenCanvas(width, height);
      final context = canvas.getContext('2d');
      if (context == null) {
        finish(null);
        return;
      }
      final ctx = context as web.OffscreenCanvasRenderingContext2D;
      ctx.drawImage(video, 0, 0, width, height);
      final out = await canvas
          .convertToBlob(
            web.ImageEncodeOptions(type: 'image/jpeg', quality: 0.85),
          )
          .toDart;
      final buffer = await out.arrayBuffer().toDart;
      finish(buffer.toDart.asUint8List());
    } catch (_) {
      finish(null);
    }
  }

  final timer = Timer(const Duration(seconds: 15), () => finish(null));
  completer.future.whenComplete(timer.cancel);

  video.addEventListener(
    'loadedmetadata',
    ((web.Event _) {
      try {
        final duration = video.duration;
        double target = 0;
        if (duration.isFinite && duration > 0.2) {
          target = duration < 1 ? duration / 2 : 0.5;
        }
        if (target > 0) {
          seeking = true;
          video.currentTime = target;
        }
      } catch (_) {
        finish(null);
      }
    }).toJS,
  );
  video.addEventListener(
    'loadeddata',
    ((web.Event _) {
      if (!seeking) unawaited(capture());
    }).toJS,
  );
  video.addEventListener(
    'seeked',
    ((web.Event _) {
      if (seeking) unawaited(capture());
    }).toJS,
  );
  video.addEventListener('error', ((web.Event _) => finish(null)).toJS);
  try {
    video.load();
  } catch (_) {
    finish(null);
  }
  return completer.future;
}

String _mimeType(String fileName) {
  final lower = fileName.toLowerCase();
  if (lower.endsWith('.webm')) return 'video/webm';
  if (lower.endsWith('.mov')) return 'video/quicktime';
  if (lower.endsWith('.mkv')) return 'video/x-matroska';
  if (lower.endsWith('.m4v')) return 'video/x-m4v';
  return 'video/mp4';
}
