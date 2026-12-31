import 'package:flutter/foundation.dart' show kIsWeb;

import '../models/video_post.dart';
import 'media_downloader.dart';

const _mediaHeaders = {
  'User-Agent': 'Mozilla/5.0',
  'Referer': 'https://www.douyin.com/',
};

String _imageExtension(String url) {
  final path = Uri.tryParse(url)?.path ?? '';
  final ext = path.contains('.') ? path.substring(path.lastIndexOf('.')) : '';
  final valid = RegExp(
    r'^\.(jpe?g|png|webp|heic)$',
    caseSensitive: false,
  ).hasMatch(ext);
  return valid ? ext : '.jpg';
}

/// Web 端没有可写的本地目录，无法批量落盘。
bool get supportsBatchDownload => !kIsWeb;

/// 保存单条作品的全部媒体：图文逐张保存，视频取最高清晰度一档。
///
/// 返回保存的文件数；失败时抛出异常，由调用方决定是否继续下一条。
Future<int> savePostMedia(VideoPost post) async {
  if (post.isImagePost) {
    var saved = 0;
    for (var i = 0; i < post.images.length; i++) {
      final url = post.images[i];
      await downloadMedia(
        url: url,
        fileName: 'doudou_${post.id}_${i + 1}${_imageExtension(url)}',
        headers: _mediaHeaders,
      );
      saved++;
    }
    return saved;
  }
  final source = post.videoSources.isNotEmpty
      ? post.videoSources.first.url
      : (post.playUrls.isNotEmpty ? post.playUrls.first : post.videoUrl);
  if (source.isEmpty) {
    throw StateError('没有可保存的视频地址');
  }
  await downloadMedia(
    url: source,
    fileName: 'doudou_${post.id}.mp4',
    headers: _mediaHeaders,
  );
  return 1;
}
