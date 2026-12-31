import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/video_post.dart';
import '../services/video_preloader.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/post_feed_page.dart';
import '../widgets/ui_kit.dart';

class VideoFeedScreen extends StatefulWidget {
  const VideoFeedScreen({
    super.key,
    required this.posts,
    this.initialIndex = 0,
    this.title,
  });

  final List<VideoPost> posts;
  final int initialIndex;
  final String? title;

  @override
  State<VideoFeedScreen> createState() => _VideoFeedScreenState();
}

class _VideoFeedScreenState extends State<VideoFeedScreen> {
  late final PageController _pageController;
  late int _index;
  AppController? _appController;
  String? _lastDynamicPostId;
  VideoPreloader? _preloader;
  bool _preloadScheduled = false;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.posts.length - 1);
    _pageController = PageController(initialPage: _index);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppScope.of(context);
    _appController = controller;
    final api = controller.api;
    if (_preloader?.api == api) return;
    _preloader?.dispose();
    _preloader = VideoPreloader(api: api);
  }

  void _schedulePreload() {
    final preloader = _preloader;
    if (preloader == null || widget.posts.isEmpty || _preloadScheduled) return;
    _preloadScheduled = true;
    final index = _index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _preloadScheduled = false;
      if (!mounted) return;
      preloader.update(widget.posts, index);
    });
  }

  @override
  void dispose() {
    _preloader?.dispose();
    final controller = _appController;
    // 退出页面时归还屏幕方向，避免其他页面仍停留在横屏全屏。
    if (controller != null && controller.videoLandscape) {
      unawaited(controller.setVideoLandscape(false));
    }
    _pageController.dispose();
    super.dispose();
  }

  /// 自动连播：切到下一条作品。
  void _playNext() {
    final next = _index + 1;
    if (next >= widget.posts.length) return;
    _pageController.nextPage(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  /// 动态取色：作品详情连播页也跟随当前作品封面。
  void _syncDynamicColor(BuildContext context) {
    final controller = AppScope.of(context);
    if (!controller.preferences.dynamicColor) {
      _lastDynamicPostId = null;
      return;
    }
    if (_index < 0 || _index >= widget.posts.length) return;
    final post = widget.posts[_index];
    if (_lastDynamicPostId == post.id) return;
    _lastDynamicPostId = post.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AppScope.of(context).updateDynamicColorFromPost(post);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.posts.isEmpty) {
      return Scaffold(
        backgroundColor: AppTheme.mediaSurface,
        body: Center(
          child: Text(
            '没有可播放的作品',
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: AppTheme.onOverlayVariant),
          ),
        ),
      );
    }
    final controller = AppScope.of(context);
    final landscape = controller.videoLandscape;
    _syncDynamicColor(context);
    _schedulePreload();
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: AppTheme.mediaSurface,
        body: Stack(
          children: [
            PageView.builder(
              controller: _pageController,
              scrollDirection: Axis.vertical,
              itemCount: widget.posts.length,
              onPageChanged: (index) => setState(() => _index = index),
              itemBuilder: (context, index) => PostFeedPage(
                key: ValueKey(widget.posts[index].id),
                post: widget.posts[index],
                active: index == _index,
                onCompleted: _playNext,
                preloader: _preloader,
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    IconButton.filledTonal(
                      onPressed: () => Navigator.pop(context),
                      style: IconButton.styleFrom(
                        backgroundColor: AppTheme.overlaySurface,
                        foregroundColor: AppTheme.onOverlay,
                      ),
                      icon: const Icon(Icons.arrow_back_rounded),
                      tooltip: '返回',
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.title ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              color: AppTheme.onOverlay,
                              shadows: const [
                                Shadow(
                                  color: AppTheme.overlayScrim,
                                  blurRadius: 4,
                                ),
                              ],
                            ),
                      ),
                    ),
                    GlassPanel(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      borderRadius: 999,
                      child: Text(
                        '${_index + 1} / ${widget.posts.length}',
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(color: AppTheme.onOverlay),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton.filledTonal(
                      key: const ValueKey('video_feed_landscape'),
                      onPressed: () =>
                          unawaited(controller.setVideoLandscape(!landscape)),
                      style: IconButton.styleFrom(
                        backgroundColor: AppTheme.overlaySurface,
                        foregroundColor: AppTheme.onOverlay,
                      ),
                      icon: Icon(
                        landscape
                            ? Icons.fullscreen_exit_rounded
                            : Icons.fullscreen_rounded,
                      ),
                      tooltip: landscape ? '退出横屏全屏' : '横屏全屏',
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
