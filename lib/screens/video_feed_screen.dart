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
  bool _landscape = false;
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
    final api = AppScope.of(context).api;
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
    if (_landscape) {
      unawaited(
        SystemChrome.setPreferredOrientations(DeviceOrientation.values),
      );
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    _pageController.dispose();
    super.dispose();
  }

  /// 移动端进入横屏沉浸模式；桌面与 Web 端仍按窗口尺寸自适应。
  Future<void> _toggleLandscape() async {
    final next = !_landscape;
    setState(() => _landscape = next);
    try {
      if (next) {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      } else {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      }
    } catch (_) {
      // Web 与桌面端可能不支持方向锁定，保持当前窗口即可。
    }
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
                                Shadow(color: AppTheme.overlayScrim, blurRadius: 4),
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
                      onPressed: _toggleLandscape,
                      style: IconButton.styleFrom(
                        backgroundColor: AppTheme.overlaySurface,
                        foregroundColor: AppTheme.onOverlay,
                      ),
                      icon: Icon(
                        _landscape
                            ? Icons.fullscreen_exit_rounded
                            : Icons.fullscreen_rounded,
                      ),
                      tooltip: _landscape ? '退出横屏全屏' : '横屏全屏',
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
