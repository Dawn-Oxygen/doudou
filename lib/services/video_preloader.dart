import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:video_player/video_player.dart';

import '../models/video_post.dart';
import 'douyin_web_api.dart';

/// 与 [VideoSurface] 一致的播放请求头，原生端 CDN 需要校验 Referer。
const videoRequestHeaders = <String, String>{
  'User-Agent': 'Mozilla/5.0',
  'Referer': 'https://www.douyin.com/',
};

/// 作品的可用播放地址：优先多档位地址，最后补上单视频地址，去重并忽略空值。
List<String> playableVideoSources(VideoPost post) {
  final sources = <String>[];
  for (final url in post.playUrls) {
    if (url.isEmpty || sources.contains(url)) continue;
    sources.add(url);
  }
  if (post.videoUrl.isNotEmpty && !sources.contains(post.videoUrl)) {
    sources.add(post.videoUrl);
  }
  return sources;
}

class _PreloadEntry {
  _PreloadEntry({
    required this.post,
    required this.rawSource,
    required this.url,
  });

  final VideoPost post;
  final String rawSource;
  final String url;
  VideoPlayerController? controller;
  bool ready = false;
  bool cancelled = false;
}

/// 为列表中当前作品之后的若干条作品预建播放器，提前完成初始化与首段缓冲。
///
/// 与 [VideoSurface] 的交接约定：只有完整预热（[VideoPlayerController] 已
/// paused、位置归零、音量恢复 1）的条目才会被 [takeReady] 取走；其余条目
/// 在离开预加载窗口时直接释放，不会影响正在播放的控制器。
class VideoPreloader {
  VideoPreloader({
    required this.api,
    this.ahead = 3,
    this.primeDuration = const Duration(milliseconds: 1000),
    this.initTimeout = const Duration(seconds: 15),
  }) : assert(ahead >= 0);

  final DouyinWebApi api;

  /// 预加载当前作品之后的条数。
  final int ahead;

  /// 预热播放器静音播放多久后暂停，用来让浏览器/解码器缓冲首段媒体。
  final Duration primeDuration;

  /// 单条播放器的初始化超时，避免弱网下长期占着连接。
  final Duration initTimeout;

  final Map<String, _PreloadEntry> _entries = {};
  final Map<String, int> _attempts = {};
  final Set<String> _failed = {};
  bool _disposed = false;

  @visibleForTesting
  int get entryCount => _entries.length;

  @visibleForTesting
  bool isReady(String postId) => _entries[postId]?.ready ?? false;

  /// 同步窗口：为 `index` 之后最多 [ahead] 条作品启动预加载，并释放窗口外条目。
  void update(List<VideoPost> posts, int index) {
    if (_disposed || posts.isEmpty) return;
    final window = <String>{};
    final end = (index + ahead).clamp(0, posts.length - 1);
    for (var i = index + 1; i <= end; i++) {
      final post = posts[i];
      if (post.isImagePost) continue;
      if (playableVideoSources(post).isEmpty) continue;
      window.add(post.id);
    }
    for (final id in _entries.keys.toList(growable: false)) {
      if (!window.contains(id)) _drop(id);
    }
    for (var i = index + 1; i <= end; i++) {
      final post = posts[i];
      if (post.isImagePost || window.contains(post.id) == false) continue;
      if (_entries.containsKey(post.id) || _failed.contains(post.id)) continue;
      final sources = playableVideoSources(post);
      if (sources.isEmpty) continue;
      final rawSource = sources.first;
      final url = api.playbackUrl(rawSource, viaProxy: kIsWeb);
      final entry = _PreloadEntry(post: post, rawSource: rawSource, url: url);
      _entries[post.id] = entry;
      unawaited(_prepare(entry));
    }
  }

  /// 取走已经预热完毕、且地址匹配的控制器；没有可用条目时返回 null。
  VideoPlayerController? takeReady(VideoPost post, String rawSource) {
    final entry = _entries[post.id];
    if (entry == null) return null;
    if (!entry.ready || entry.cancelled) {
      // 还没预热完但用户已经切到它：释放掉，让界面自行创建并播放。
      _drop(post.id);
      return null;
    }
    if (entry.rawSource != rawSource) {
      _drop(post.id);
      return null;
    }
    _entries.remove(post.id);
    return entry.controller;
  }

  Future<void> _prepare(_PreloadEntry entry) async {
    final controller = VideoPlayerController.networkUrl(
      Uri.parse(entry.url),
      httpHeaders: videoRequestHeaders,
    );
    entry.controller = controller;
    try {
      await controller.initialize().timeout(initTimeout);
      if (_abandoned(entry)) {
        await _safeDispose(controller);
        return;
      }
      if (primeDuration > Duration.zero) {
        await controller.setVolume(0);
        await controller.play();
        await Future<void>.delayed(primeDuration);
        if (_abandoned(entry)) {
          await _safeDispose(controller);
          return;
        }
        await controller.pause();
        await controller.seekTo(Duration.zero);
        await controller.setVolume(1);
      }
      if (_abandoned(entry)) {
        await _safeDispose(controller);
        return;
      }
      entry.ready = true;
    } catch (_) {
      final attempts = (_attempts[entry.post.id] ?? 0) + 1;
      _attempts[entry.post.id] = attempts;
      if (attempts >= 2) _failed.add(entry.post.id);
      if (identical(_entries[entry.post.id], entry)) {
        _entries.remove(entry.post.id);
      }
      await _safeDispose(controller);
    }
  }

  bool _abandoned(_PreloadEntry entry) =>
      _disposed ||
      entry.cancelled ||
      !identical(_entries[entry.post.id], entry);

  void _drop(String postId) {
    final entry = _entries.remove(postId);
    if (entry == null) return;
    entry.cancelled = true;
    final controller = entry.controller;
    if (controller != null && entry.ready) {
      unawaited(_safeDispose(controller));
    }
  }

  Future<void> _safeDispose(VideoPlayerController controller) async {
    try {
      await controller.dispose();
    } catch (_) {
      // 预加载失败或已释放时忽略释放异常。
    }
  }

  /// 释放当前预热的全部条目（例如首页切换到双栏瀑布流时）。
  void clear() {
    for (final postId in _entries.keys.toList(growable: false)) {
      _drop(postId);
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    clear();
  }
}
