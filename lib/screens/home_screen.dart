import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/video_post.dart';
import '../services/douyin_web_api.dart';
import '../services/video_preloader.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/post_feed_page.dart';
import 'live_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';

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
    _syncDynamicColor(controller, posts);
    _schedulePreload(posts);
    if (_followingTab &&
        controller.hasCookie &&
        !controller.followingLoaded &&
        !controller.loadingFollowing &&
        controller.followingError == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) AppScope.of(context).loadFollowingFeed();
      });
    }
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
          if (controller.preferences.immersiveMode)
            _buildImmersiveExit(controller)
          else
            _buildHeader(controller),
        ],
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

  /// 沉浸模式只保留视频标题；这里提供唯一的退出入口。
  Widget _buildImmersiveExit(AppController controller) {
    return Positioned(
      top: 0,
      right: 0,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: IconButton.filledTonal(
            onPressed: () => controller.updatePreferences(
              controller.preferences.copyWith(immersiveMode: false),
            ),
            tooltip: '退出沉浸模式',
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

  Widget _followingLoginState(AppController controller) {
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
              '关注视频流需要登录 Cookie\n登录后可直接读取你关注创作者的最新作品',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: AppTheme.onOverlayVariant, height: 1.5),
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
    // 首页盖在视频黑底上，始终用深色方案的强调色，保证胶囊选中态可读。
    final accent = AppTheme.colorScheme(
      controller.themeSeedColor,
      Brightness.dark,
    );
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
          child: Column(
            children: [
              SizedBox(
                height: 54,
                width: double.infinity,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned(
                      left: 8,
                      child: IconButton.filledTonal(
                        onPressed: () => showSettingsScreen(context),
                        tooltip: '接口设置',
                        style: IconButton.styleFrom(
                          backgroundColor: AppTheme.overlaySurface,
                          foregroundColor: AppTheme.onOverlay,
                        ),
                        icon: const Icon(Icons.tune_rounded),
                      ),
                    ),
                    Listener(
                      onPointerDown: _handleRecommendPointerDown,
                      child: Material(
                        color: AppTheme.overlaySurface,
                        clipBehavior: Clip.antiAlias,
                        shape: const StadiumBorder(
                          side: BorderSide(color: AppTheme.overlayOutline),
                        ),
                        child: SegmentedButton<bool>(
                          segments: [
                            const ButtonSegment(value: true, label: Text('关注')),
                            ButtonSegment(
                              value: false,
                              label: Text('推荐', key: _recommendTabKey),
                            ),
                          ],
                          selected: {_followingTab},
                          showSelectedIcon: false,
                          onSelectionChanged: (selection) =>
                              _switchTab(selection.first),
                          style: SegmentedButton.styleFrom(
                            backgroundColor: AppTheme.transparent,
                            foregroundColor: AppTheme.onOverlayVariant,
                            selectedBackgroundColor: accent.primary,
                            selectedForegroundColor: accent.onPrimary,
                            side: BorderSide.none,
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            visualDensity: VisualDensity.compact,
                            textStyle: Theme.of(context).textTheme.labelLarge,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 8,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton.filledTonal(
                            onPressed: () => showLiveScreen(context),
                            tooltip: '直播',
                            style: IconButton.styleFrom(
                              backgroundColor: AppTheme.overlaySurface,
                              foregroundColor: AppTheme.onOverlay,
                            ),
                            icon: const Icon(Icons.live_tv_rounded),
                          ),
                          const SizedBox(width: 2),
                          IconButton.filledTonal(
                            onPressed: () => showSearchScreen(context),
                            tooltip: '搜索',
                            style: IconButton.styleFrom(
                              backgroundColor: AppTheme.overlaySurface,
                              foregroundColor: AppTheme.onOverlay,
                            ),
                            icon: const Icon(Icons.search_rounded),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 首页加载态：Material 3 线性进度指示器（4dp 圆角轨道 + 主题强调色）。
class _HomeLoading extends StatelessWidget {
  const _HomeLoading({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = AppTheme.colorScheme(
      AppScope.of(context).themeSeedColor,
      Brightness.dark,
    );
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
                backgroundColor: AppTheme.onOverlay.withValues(alpha: .18),
                semanticsLabel: label,
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spaceLg),
          Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: AppTheme.onOverlayVariant),
          ),
        ],
      ),
    );
  }
}

Future<void> showImportVideoSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _ImportVideoSheet(),
  );
}

class _ImportVideoSheet extends StatefulWidget {
  const _ImportVideoSheet();

  @override
  State<_ImportVideoSheet> createState() => _ImportVideoSheetState();
}

class _ImportVideoSheetState extends State<_ImportVideoSheet> {
  final _textController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    final url = _textController.text.trim();
    if (url.isEmpty) {
      setState(() => _error = '请先粘贴抖音视频链接或分享文案');
      return;
    }
    setState(() => _error = null);
    final app = AppScope.of(context);
    try {
      final count = await app.importVideo(url);
      if (!mounted) return;
      Navigator.pop(context);
      showAppSnackBar(context, '解析成功，已加载 $count 条可播放作品');
    } on DouyinApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '网络连接失败，请稍后重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = AppScope.of(context).busy;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('导入抖音作品', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text(
            '粘贴视频链接或完整分享文案，直接通过抖音 Web 接口解析作品和相关推荐。',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _textController,
            minLines: 2,
            maxLines: 4,
            autofocus: true,
            decoration: InputDecoration(
              hintText: 'https://www.douyin.com/video/…',
              errorText: _error,
              prefixIcon: const Icon(Icons.link_rounded),
              suffixIcon: IconButton(
                onPressed: () async {
                  final data = await Clipboard.getData(Clipboard.kTextPlain);
                  _textController.text = data?.text ?? '';
                },
                icon: const Icon(Icons.content_paste_rounded),
                tooltip: '从剪贴板粘贴',
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
              ),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: busy ? null : _import,
              icon: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.download_rounded),
              label: Text(busy ? '正在解析，可能需要几十秒…' : '解析并播放'),
            ),
          ),
          TextButton.icon(
            onPressed: () => showSettingsScreen(context),
            icon: const Icon(Icons.settings_outlined, size: 18),
            label: const Text('查看接口设置'),
          ),
        ],
      ),
    );
  }
}
