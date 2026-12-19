import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// 头像专用的本地缓存。
///
/// 默认缓存与视频封面共用 200 个对象，头像容易被大图挤掉；
/// 抖音头像地址带过期签名，每次接口返回的查询参数都不同，
/// 因此这里用稳定的资源路径作为缓存键，让同一张头像只下载一次。
class AvatarCache {
  AvatarCache._();

  static const cacheKey = 'doudou_avatars';

  static final CacheManager instance = CacheManager(
    Config(
      cacheKey,
      stalePeriod: const Duration(days: 90),
      maxNrOfCacheObjects: 600,
    ),
  );

  /// 从头像地址得到稳定缓存键：忽略 CDN 主机与过期签名。
  static String keyFor(String url, {int attempt = 0}) {
    final uri = Uri.tryParse(url);
    final path = uri == null || uri.path.isEmpty ? url : uri.path;
    final key = 'avatar:$path';
    return attempt > 0 ? '$key#$attempt' : key;
  }
}
