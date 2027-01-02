import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/app_preferences.dart';
import '../models/video_post.dart';
import '../services/video_preloader.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/home_waterfall_feed.dart';
import '../widgets/post_feed_page.dart';
import 'live_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'video_feed_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _pageController = PageController();
  int _currentPage = 0;
  bool _followingTab = false;
  String? _lastDynamicPostId;
  VideoPreloader? _preloader;
  bool _preloadScheduled = false;
  int _seenFeedResetTick = 0;

  /// 「推荐」分段按钮的标签，用于识别双击位置。
  final _recommendTabKey = GlobalKey();
  DateTime? _lastRecommendTap;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final api = AppScope.of(context).api;
    if (_preloader?.api == api) return;
    _preloader?.dispose();
    _preloader = VideoPreloader(api: api);
  }

  @override
  void dispose() {
    _preloader?.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _schedulePreload(List<VideoPost> posts) {
    final preloader = _preloader;
    if (preloader == null || posts.isEmpty || _preloadScheduled) return;
    _preloadScheduled = true;
    final index = _currentPage;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _preloadScheduled = false;
      if (!mounted) return;
      preloader.update(posts, index);
    });
  }

  void _switchTab(bool following) {
    setState(() {
      _followingTab = following;
      _currentPage = 0;
      _lastDynamicPostId = null;
      if (_pageController.hasClients) _pageController.jumpToPage(0);
    });
    if (following) AppScope.of(context).loadFollowingFeed();
  }

  /// 双击「推荐」刷新推荐流：第一次点击仍走正常切换，第二次点击才触发。
  void _handleRecommendPointerDown(PointerDownEvent event) {
    final box =
        _recommendTabKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    if (!rect.inflate(16).contains(event.position)) {
      _lastRecommendTap = null;
      return;
    }
    final now = DateTime.now();
    final last = _lastRecommendTap;
    if (last != null &&
        now.difference(last) <= const Duration(milliseconds: 400)) {
      _lastRecommendTap = null;
      unawaited(_refreshRecommended());
      return;
    }
    _lastRecommendTap = now;
  }

  Future<void> _refreshRecommended() async {
    final controller = AppScope.of(context);
    if (_followingTab || controller.loadingFeed) return;
    unawaited(HapticFeedback.mediumImpact());
    if (_pageController.hasClients) _pageController.jumpToPage(0);
    setState(() {
      _currentPage = 0;
      _lastDynamicPostId = null;
    });
    await controller.loadFeed(force: true);
    if (!mounted) return;
    showAppSnackBar(context, controller.feedError ?? '推荐已刷新');
  }

  List<VideoPost> _postsFor(AppController controller) {
    if (!_followingTab) return controller.posts;
    return controller.followingPosts;
  }

  /// 自动连播：当前作品播完切到下一条；已在末尾时继续加载。
  void _playNext() {
    final controller = AppScope.of(context);
    final posts = _postsFor(controller);
    if (_currentPage + 1 >= posts.length) {
      if (_followingTab) {
        if (controller.hasCookie) unawaited(controller.loadMoreFollowing());
      } else {
        unawaited(controller.loadMoreFeed());
      }
      return;
    }
    _pageController.nextPage(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final posts = _postsFor(controller);
    if (controller.feedResetTick != _seenFeedResetTick) {
      _seenFeedResetTick = controller.feedResetTick;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _followingTab = false;
          _currentPage = 0;
          _lastDynamicPostId = null;
        });
        if (_pageController.hasClients) _pageController.jumpToPage(0);
      });
    }
    final waterfall = controller.preferences.homeLayout == HomeLayout.waterfall;
    if (!waterfall) {
      _syncDynamicColor(controller, posts);
      _schedulePreload(posts);
    }
    if (_followingTab &&
        controller.hasCookie &&
        !controller.followingLoaded &&
        !controller.loadingFollowing &&
        controller.followingError == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) AppScope.of(context).loadFollowingFeed();
      });
    }
    if (waterfall) return _buildWaterfall(context, controller, posts);
    return Scaffold(
      backgroundColor: AppTheme.mediaSurface,
      body: Stack(
        children: [
          if (posts.isEmpty)
            _emptyState(controller)
          else
            PageView.builder(
              controller: _pageController,
              scrollDirection: Axis.vertical,
              itemCount: posts.length,
              onPageChanged: (index) {
                setState(() => _currentPage = index);
                if (index < posts.length - 3) return;
                if (_followingTab) {
                  if (controller.hasCookie) controller.loadMoreFollowing();
                } else {
                  controller.loadMoreFeed();
                }
              },
              itemBuilder: (context, index) => PostFeedPage(
                key: ValueKey(posts[index].id),
                post: posts[index],
                active:
                    index == _currentPage &&
                    (controller.navigationIndex == 0 ||
                        controller.preferences.listenMode),
                onCompleted: _playNext,
                preloader: _preloader,
              ),
            ),
          if (controller.preferences.immersiveMode || controller.videoLandscape)
            _buildImmersiveExit(controller)
          else
            _buildHeader(controller),
        ],
      ),
    );
  }

  /// 双栏瀑布流首页：浅色表面背景 + 顶部栏 + 两列瀑布流卡片。
  Widget _buildWaterfall(
    BuildContext context,
    AppController controller,
    List<VideoPost> posts,
  ) {
    // 双栏模式不接管预加载控制器，切过来时释放之前预热的播放器。
    _preloader?.clear();
    final theme = Theme.of(context);
    final title = _followingTab ? '关注' : '推荐';
    Future<void> refresh() async {
      if (_followingTab) {
        await controller.loadFollowingFeed(force: true);
      } else {
        await controller.loadFeed(force: true);
      }
    }

    void loadMore() {
      if (_followingTab) {
        if (controller.hasCookie) unawaited(controller.loadMoreFollowing());
      } else if (!controller.loadingMoreFeed && !controller.loadingFeed) {
        unawaited(controller.loadMoreFeed());
      }
    }

    final Widget body;
    if (posts.isEmpty) {
      body = _waterfallEmptyState(controller);
    } else {
      body = HomeWaterfallFeed(
        posts: posts,
        onRefresh: refresh,
        onLoadMore: loadMore,
        onOpen: (index) => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => VideoFeedScreen(
              posts: posts,
              initialIndex: index,
              title: title,
            ),
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _headerBar(controller, overlay: false),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }

  Widget _waterfallEmptyState(AppController controller) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (_followingTab) {
      if (!controller.hasCookie) {
        return _followingLoginState(controller, dark: false);
      }
      if (controller.loadingFollowing ||
          (!controller.followingLoaded && controller.followingError == null)) {
        return const _HomeLoading(label: '正在读取关注视频流…', dark: false);
      }
      final error = controller.followingError;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.people_outline_rounded,
                size: 56,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(height: 16),
              Text(
                error ?? '关注的创作者还没有新作品',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 16),
                FilledButton.tonalIcon(
                  onPressed: () => controller.loadFollowingFeed(force: true),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('重新加载关注流'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    if (controller.loadingFeed) {
      return const _HomeLoading(label: '正在连接抖音…', dark: false);
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_outlined,
              size: 56,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text(
              controller.feedError ?? '还没有推荐内容',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.tonalIcon(
              onPressed: () => controller.loadFeed(force: true),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重新加载推荐'),
            ),
          ],
        ),
      ),
    );
  }

  /// 动态取色：跟随当前作品的封面生成主题色。
  void _syncDynamicColor(AppController controller, List<VideoPost> posts) {
    if (!controller.preferences.dynamicColor) {
      _lastDynamicPostId = null;
      return;
    }
    // 只有停留在首页时才跟随当前作品取色。
    if (controller.navigationIndex != 0) return;
    if (posts.isEmpty) return;
    final post = posts[_currentPage.clamp(0, posts.length - 1)];
    if (_lastDynamicPostId == post.id) return;
    _lastDynamicPostId = post.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AppScope.of(context).updateDynamicColorFromPost(post);
    });
  }

  /// 沉浸模式 / 横屏全屏只保留视频画面；这里提供唯一的退出入口。
  Widget _buildImmersiveExit(AppController controller) {
    final landscape = controller.videoLandscape;
    return Positioned(
      top: 0,
      right: 0,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: IconButton.filledTonal(
            onPressed: () {
              if (landscape) {
                unawaited(controller.setVideoLandscape(false));
              } else {
                controller.updatePreferences(
                  controller.preferences.copyWith(immersiveMode: false),
                );
              }
            },
            tooltip: landscape ? '退出横屏全屏' : '退出沉浸模式',
            style: IconButton.styleFrom(
              backgroundColor: AppTheme.overlaySurface,
              foregroundColor: AppTheme.onOverlay,
            ),
            icon: const Icon(Icons.fullscreen_exit_rounded),
          ),
        ),
      ),
    );
  }

  Widget _followingLoginState(AppController controller, {bool dark = true}) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.people_outline_rounded,
              color: dark
                  ? AppTheme.onOverlayDisabled
                  : colors.onSurfaceVariant,
              size: 56,
            ),
            const SizedBox(height: 16),
            Text(
              '关注视频流需要登录 Cookie\n登录后可直接读取你关注创作者的最新作品',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: dark
                    ? AppTheme.onOverlayVariant
                    : colors.onSurfaceVariant,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.tonalIcon(
              onPressed: () => showSettingsScreen(context),
              icon: const Icon(Icons.login_rounded),
              label: const Text('前往设置登录'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyFollowing(AppController controller) {
    final error = controller.followingError;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.cloud_off_outlined,
                color: AppTheme.onOverlayDisabled,
                size: 56,
              ),
              const SizedBox(height: 16),
              Text(
                error,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: AppTheme.onOverlayVariant, height: 1.5),
              ),
              const SizedBox(height: 18),
              FilledButton.tonalIcon(
                onPressed: () => controller.loadFollowingFeed(force: true),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('重新加载关注流'),
              ),
              if (error.contains('Cookie')) ...[
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () => showSettingsScreen(context),
                  icon: const Icon(Icons.login_rounded),
                  label: const Text('前往设置登录'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.people_outline_rounded,
              color: AppTheme.onOverlayDisabled,
              size: 56,
            ),
            const SizedBox(height: 16),
            Text(
              '关注的创作者还没有新作品',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: AppTheme.onOverlayVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState(AppController controller) {
    if (_followingTab) {
      if (!controller.hasCookie) return _followingLoginState(controller);
      if (controller.loadingFollowing ||
          (!controller.followingLoaded && controller.followingError == null)) {
        return const _HomeLoading(label: '正在读取关注视频流…');
      }
      return _emptyFollowing(controller);
    }
    if (controller.loadingFeed) {
      return const _HomeLoading(label: '正在连接抖音…');
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_outlined,
              color: AppTheme.onOverlayDisabled,
              size: 56,
            ),
            const SizedBox(height: 16),
            Text(
              controller.feedError ?? '还没有推荐内容',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: AppTheme.onOverlayVariant, height: 1.5),
            ),
            const SizedBox(height: 18),
            FilledButton.tonalIcon(
              onPressed: () => controller.loadFeed(force: true),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重新加载推荐'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(AppController controller) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [AppTheme.overlayScrim, AppTheme.transparent],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: _headerBar(controller, overlay: true),
        ),
      ),
    );
  }

  /// 顶栏内容：全屏流叠在视频上（深色胶囊），双栏瀑布流放在浅色表面顶部。
  Widget _headerBar(AppController controller, {required bool overlay}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // 全屏流盖在视频黑底上，始终用深色方案强调色；瀑布流跟随当前主题。
    final accent = overlay
        ? AppTheme.colorScheme(controller.themeSeedColor, Brightness.dark)
        : colors;
    final pillColor = overlay
        ? AppTheme.overlaySurface
        : colors.surfaceContainerHigh;
    final iconColor = overlay ? AppTheme.onOverlay : colors.onSurfaceVariant;
    final watermark = controller.preferences.homeLayout == HomeLayout.waterfall;
    // 极窄屏（如 320dp）顶栏两侧按钮已占去大部分宽度，隐藏选中勾选图标避免与右侧重叠。
    final compactHeader = MediaQuery.sizeOf(context).width < 340;
    final buttonStyle = IconButton.styleFrom(
      backgroundColor: pillColor,
      foregroundColor: iconColor,
    );

    Widget actionButton({
      required VoidCallback onPressed,
      required String tooltip,
      required IconData icon,
      Key? key,
    }) => IconButton.filledTonal(
      key: key,
      onPressed: onPressed,
      tooltip: tooltip,
      style: buttonStyle,
      icon: Icon(icon),
    );

    return SizedBox(
      height: 54,
      width: double.infinity,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            left: 8,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                actionButton(
                  key: const ValueKey('home_layout_toggle'),
                  onPressed: () => controller.updatePreferences(
                    controller.preferences.copyWith(
                      homeLayout: watermark
                          ? HomeLayout.feed
                          : HomeLayout.waterfall,
                    ),
                  ),
                  tooltip: watermark ? '切换到全屏滑动' : '切换到双栏瀑布流',
                  icon: watermark
                      ? Icons.view_stream_rounded
                      : Icons.grid_view_rounded,
                ),
              ],
            ),
          ),
          Listener(
            onPointerDown: _handleRecommendPointerDown,
            // 按 M3 分段按钮规范：1dp 外框 + 分段分隔线、选中段用 secondary container
            // 底色与 on-secondary-container 内容并带勾选图标；瀑布流走主题默认，
            // 视频遮罩上改用深色方案色板（透底 + 白色外框/未选文字）。
            child: SegmentedButton<bool>(
              segments: [
                const ButtonSegment(value: true, label: Text('关注')),
                ButtonSegment(
                  value: false,
                  label: Text('推荐', key: _recommendTabKey),
                ),
              ],
              selected: {_followingTab},
              showSelectedIcon: !compactHeader,
              onSelectionChanged: (selection) => _switchTab(selection.first),
              style: overlay
                  ? ButtonStyle(
                      minimumSize: const WidgetStatePropertyAll(Size(48, 40)),
                      padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 8),
                      ),
                      shape: const WidgetStatePropertyAll(StadiumBorder()),
                      side: WidgetStatePropertyAll(
                        BorderSide(
                          color: AppTheme.onOverlay.withValues(alpha: .38),
                        ),
                      ),
                      backgroundColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? accent.secondaryContainer
                            : AppTheme.transparent,
                      ),
                      foregroundColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? accent.onSecondaryContainer
                            : AppTheme.onOverlayVariant,
                      ),
                      iconColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? accent.onSecondaryContainer
                            : AppTheme.onOverlayVariant,
                      ),
                      textStyle: WidgetStatePropertyAll(
                        theme.textTheme.labelLarge,
                      ),
                    )
                  : const ButtonStyle(
                      // 与 M3 分段按钮的紧凑内边距对齐，320 窄屏下仍能容下选中勾选图标。
                      padding: WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 8),
                      ),
                    ),
            ),
          ),
          Positioned(
            right: 8,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                actionButton(
                  onPressed: () => showLiveScreen(context),
                  tooltip: '直播',
                  icon: Icons.live_tv_rounded,
                ),
                const SizedBox(width: 2),
                actionButton(
                  onPressed: () => showSearchScreen(context),
                  tooltip: '搜索',
                  icon: Icons.search_rounded,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 首页加载态：Material 3 线性进度指示器（4dp 圆角轨道 + 主题强调色）。
class _HomeLoading extends StatelessWidget {
  const _HomeLoading({required this.label, this.dark = true});

  final String label;

  /// 是否处于全屏视频的深色底上；双栏瀑布流使用主题表面色。
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = dark
        ? AppTheme.colorScheme(
            AppScope.of(context).themeSeedColor,
            Brightness.dark,
          )
        : theme.colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 168,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppTheme.radiusXSmall),
              child: LinearProgressIndicator(
                minHeight: 4,
                color: scheme.primary,
                backgroundColor: dark
                    ? AppTheme.onOverlay.withValues(alpha: .18)
                    : scheme.surfaceContainerHighest,
                semanticsLabel: label,
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spaceLg),
          Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: dark ? AppTheme.onOverlayVariant : scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
