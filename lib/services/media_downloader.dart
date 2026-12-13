import 'download_result.dart';
import 'downloader_stub.dart' if (dart.library.io) 'downloader_io.dart' as impl;

export 'download_result.dart';

/// 保存媒体文件：桌面与移动端写入本地目录，Web 端交给浏览器。
Future<DownloadResult> downloadMedia({
  required String url,
  required String fileName,
  Map<String, String> headers = const {},
  void Function(double progress)? onProgress,
}) => impl.downloadMedia(
  url: url,
  fileName: fileName,
  headers: headers,
  onProgress: onProgress,
);
