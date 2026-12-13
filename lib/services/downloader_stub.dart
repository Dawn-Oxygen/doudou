import 'package:url_launcher/url_launcher.dart';

import 'download_result.dart';

/// Web 端没有可写的本地目录，改为交给浏览器打开并由其处理下载。
Future<DownloadResult> downloadMedia({
  required String url,
  required String fileName,
  Map<String, String> headers = const {},
  void Function(double progress)? onProgress,
}) async {
  final uri = Uri.tryParse(url);
  if (uri == null) throw const FormatException('视频地址无效');
  final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!opened) throw StateError('浏览器未能打开视频地址');
  onProgress?.call(1);
  return DownloadResult(location: uri.toString(), openedExternally: true);
}
