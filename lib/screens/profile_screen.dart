import 'package:flutter/material.dart';

import '../models/video_post.dart';
import '../services/douyin_web_api.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/login_sheet.dart';
import '../widgets/post_grid.dart';
import '../widgets/ui_kit.dart';
import 'cloud_collection_screen.dart';
import 'remote_posts_screen.dart';
import 'settings_screen.dart';
import 'user_list_screen.dart';
import 'video_feed_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  AppController? _controller;
  VideoAuthor? _account;
  String? _accountError;
  bool _loadingAccount = false;
  bool _lastHasCookie = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppScope.of(context);
    if (identical(controller, _controller)) return;
    _controller?.removeListener(_handleControllerChanged);
    _controller = controller;
    controller.addListener(_handleControllerChanged);
    _lastHasCookie = controller.hasCookie;
    if (_lastHasCookie) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadAccount());
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_handleControllerChanged);
    super.dispose();
  }

  void _handleControllerChanged() {
    final controller = _controller;
    if (controller == null || controller.hasCookie == _lastHasCookie) return;
    _lastHasCookie = controller.hasCookie;
    if (controller.hasCookie) {
      _loadAccount();
    } else if (_account != null || _accountError != null) {
      setState(() {
        _account = null;
        _accountError = null;
      });
    }
  }

  Future<void> _loadAccount() async {
    final controller = _controller;
    if (controller == null || !controller.hasCookie || _loadingAccount) return;
    setState(() {
      _loadingAccount = true;
      _accountError = null;
    });
    try {
      final author = await controller.api.fetchSelfProfile();
      if (!mounted) return;
      setState(() {
        _account = author;
        _loadingAccount = false;
      });
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _accountError = error.message;
        _loadingAccount = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _accountError = '账号资料同步失败，请稍后重试';
        _loadingAccount = false;
      });
    }
  }

  String? _selfUid;

  /// 喜欢列表需要自己的 sec_uid；账号资料未就绪时按需拉取并缓存。
  Future<String> _selfSecUid(AppController controller) async {
    final cached = _selfUid;
    if (cached != null && cached.isNotEmpty) return cached;
    final fromAccount = _account?.id;
    if (fromAccount != null && fromAccount.isNotEmpty) {
      return _selfUid = fromAccount;
    }
    final author = await controller.api.fetchSelfProfile();
    return _selfUid = author.id;
  }

  Future<VideoPage> _loadLikedPage(
    AppController controller,
    String? cursor,
  ) async {
    final secUid = await _selfSecUid(controller);
    return controller.api.fetchUserLiked(secUid, cursor: cursor);
  }

  Widget _remoteSavedHeader(BuildContext context, AppController controller) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ActionChip(
          avatar: const Icon(Icons.folder_copy_outlined, size: 17),
          label: const Text('抖音收藏夹'),
          onPressed: () => showCloudFoldersScreen(context),
        ),
      ),
    );
  }

  Widget _remoteHistoryHeader(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
      child: Text(
        '云端历史为只读，不会修改或清除账号里的观看记录。',
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: colors.onSurfaceVariant),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final history = controller.historyPosts;
    final loggedIn = controller.hasCookie;
    final account = _account;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tabLabelStyle = theme.textTheme.labelLarge;
    final scaledTabFontSize = MediaQuery.textScalerOf(context)
        .scale(tabLabelStyle?.fontSize ?? 14);
    final tabHeight = 26 + scaledTabFontSize * (tabLabelStyle?.height ?? 1.4);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final contentWidth = screenWidth > 840 ? 840.0 : screenWidth;
    final scrollableTabs = (scaledTabFontSize * 2 + 32) * 5 > contentWidth;
    final tabBar = TabBar(
      isScrollable: scrollableTabs,
      tabAlignment: scrollableTabs ? TabAlignment.center : TabAlignment.fill,
      labelStyle: tabLabelStyle,
      unselectedLabelStyle: tabLabelStyle,
      tabs: [
        Tab(height: tabHeight, text: '作品'),
        Tab(height: tabHeight, text: '喜欢'),
        Tab(height: tabHeight, text: '收藏'),
        Tab(height: tabHeight, text: '历史'),
        Tab(height: tabHeight, text: '稍后'),
      ],
    );
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: const AppLogo(),
          actions: [
            if (controller.hasCookie)
              IconButton(
                onPressed: _loadingAccount ? null : _loadAccount,
                icon: _loadingAccount
                    ? const SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync_rounded),
                tooltip: '同步账号资料',
              ),
            IconButton(
              onPressed: () => showSettingsScreen(context),
              icon: const Icon(Icons.settings_outlined),
              tooltip: '设置',
            ),
          ],
        ),
        body: NestedScrollView(
          headerSliverBuilder: (context, innerBoxIsScrolled) => [
            SliverToBoxAdapter(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 840),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: HeroCard(
                      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                      child: !loggedIn
                          ? const _LoginHero()
                          : account == null
                          ? _AccountSyncCard(
                              error: _accountError,
                              onRetry: _loadAccount,
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                      width: 72,
                                      height: 72,
                                      child: Stack(
                                        children: [
                                          Container(
                                            width: 72,
                                            height: 72,
                                            foregroundDecoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color:
                                                    colors.secondaryContainer,
                                                width: 2,
                                              ),
                                            ),
                                            child: NetworkAvatar(
                                              url: account.avatarUrl,
                                              size: 72,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  account.nickname,
                                                  style: theme
                                                      .textTheme
                                                      .titleLarge,
                                                ),
                                              ),
                                              if (account.verified) ...[
                                                const SizedBox(width: 5),
                                                Icon(
                                                  Icons.verified_rounded,
                                                  size: 18,
                                                  color: colors.primary,
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            '抖音号：${account.uniqueId.isNotEmpty ? account.uniqueId : account.id}',
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color:
                                                      colors.onSurfaceVariant,
                                                ),
                                          ),
                                          if (account.signature
                                              .trim()
                                              .isNotEmpty) ...[
                                            const SizedBox(height: 8),
                                            Text(
                                              account.signature.trim(),
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                    color:
                                                        colors.onSurfaceVariant,
                                                  ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    _ProfileStat(
                                      value: account.followingCount,
                                      label: '关注',
                                      compact: true,
                                      onTap: () => showUserListScreen(
                                        context,
                                        secUid: account.id,
                                        title: '${account.nickname} 的关注',
                                        followers: false,
                                      ),
                                    ),
                                    _ProfileStat(
                                      value: account.followerCount,
                                      label: '粉丝',
                                      compact: true,
                                      onTap: () => showUserListScreen(
                                        context,
                                        secUid: account.id,
                                        title: '${account.nickname} 的粉丝',
                                        followers: true,
                                      ),
                                    ),
                                    _ProfileStat(
                                      value: account.totalLikes,
                                      label: '获赞',
                                      compact: true,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ),
            SliverOverlapAbsorber(
              handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
              sliver: SliverPersistentHeader(
                pinned: true,
                delegate: _ProfileTabsHeader(
                  tabBar: tabBar,
                  backgroundColor: colors.surface,
                ),
              ),
            ),
          ],
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: TabBarView(
                children: [
                  if (loggedIn)
                    _AccountPostsTab(
                      key: const ValueKey('profile_works_remote'),
                      loader: (controller, cursor) async {
                        final secUid = await _selfSecUid(controller);
                        return controller.api.fetchUserPosts(
                          secUid,
                          cursor: cursor,
                        );
                      },
                      emptyIcon: Icons.video_library_outlined,
                      emptyText: '账号还没有发布作品',
                    )
                  else
                    _PostCollection(
                      posts: const [],
                      emptyIcon: Icons.video_library_outlined,
                      emptyText: '登录后查看你发布的抖音作品',
                    ),
                  if (loggedIn)
                    _AccountPostsTab(
                      key: const ValueKey('profile_liked_remote'),
                      loader: _loadLikedPage,
                      emptyIcon: Icons.favorite_border_rounded,
                      emptyText: '账号还没有喜欢的作品',
                    )
                  else
                    _PostCollection(
                      posts: const [],
                      emptyIcon: Icons.favorite_border_rounded,
                      emptyText: '登录后查看你在抖音喜欢的作品',
                    ),
                  if (loggedIn)
                    _AccountPostsTab(
                      key: const ValueKey('profile_collected_remote'),
                      loader: (controller, cursor) =>
                          controller.api.fetchCollectedPosts(cursor: cursor),
                      header: _remoteSavedHeader(context, controller),
                      emptyIcon: Icons.bookmark_border_rounded,
                      emptyText: '账号还没有收藏作品',
                    )
                  else
                    _PostCollection(
                      posts: const [],
                      emptyIcon: Icons.bookmark_border_rounded,
                      emptyText: '登录后查看你在抖音收藏的作品',
                    ),
                  if (loggedIn)
                    _AccountPostsTab(
                      key: const ValueKey('profile_history_remote'),
                      loader: (controller, cursor) =>
                          controller.api.fetchWatchHistory(cursor: cursor),
                      header: _remoteHistoryHeader(context),
                      emptyIcon: Icons.history_rounded,
                      emptyText: '账号还没有云端观看历史',
                    )
                  else
                    _HistoryTab(posts: history),
                  const _WatchLaterTab(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 未登录时的个人卡片：只保留「登录抖音」按钮，不展示访客资料与本机统计。
class _LoginHero extends StatelessWidget {
  const _LoginHero();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FilledButton.icon(
        onPressed: () => showLoginSheet(context),
        icon: const Icon(Icons.qr_code_2_rounded, size: 18),
        label: const Text('登录抖音'),
      ),
    );
  }
}

class _ProfileTabsHeader extends SliverPersistentHeaderDelegate {
  _ProfileTabsHeader({required this.tabBar, required this.backgroundColor});

  final TabBar tabBar;
  final Color backgroundColor;

  @override
  double get minExtent => tabBar.preferredSize.height;

  @override
  double get maxExtent => minExtent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Material(
      color: backgroundColor,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: tabBar,
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _ProfileTabsHeader oldDelegate) {
    return tabBar != oldDelegate.tabBar ||
        backgroundColor != oldDelegate.backgroundColor;
  }
}

/// 已登录但账号资料尚未返回时的占位，不伪造访客身份。
class _AccountSyncCard extends StatelessWidget {
  const _AccountSyncCard({required this.error, required this.onRetry});

  final String? error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final loading = error == null;
    return Row(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            shape: BoxShape.circle,
          ),
          child: Icon(
            loading ? Icons.person_outline_rounded : Icons.cloud_off_outlined,
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                loading ? '正在同步账号资料…' : '账号资料暂未同步',
                style: theme.textTheme.titleMedium,
              ),
              if (!loading) ...[
                const SizedBox(height: 4),
                Text(
                  error!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!loading) ...[
          const SizedBox(width: 8),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ],
    );
  }
}

class _ProfileStat extends StatelessWidget {
  const _ProfileStat({
    required this.value,
    required this.label,
    this.onTap,
    this.compact = false,
  });

  final int value;
  final String label;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              compact ? formatCount(value) : '$value',
              style: theme.textTheme.titleLarge,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
    return Expanded(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: onTap == null
            ? content
            : InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                child: content,
              ),
      ),
    );
  }
}

class _HistoryTab extends StatelessWidget {
  const _HistoryTab({required this.posts});

  final List<VideoPost> posts;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    return CustomScrollView(
      primary: true,
      slivers: [
        SliverOverlapInjector(
          handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
        ),
        if (posts.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.history_rounded,
                      size: 44,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '看过的作品会自动记录在这里',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.tonalIcon(
                      onPressed: () => showCloudHistoryScreen(context),
                      icon: const Icon(Icons.cloud_outlined, size: 18),
                      label: const Text('查看云端历史'),
                    ),
                  ],
                ),
              ),
            ),
          )
        else ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
              child: SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '最近观看 ${posts.length} 条',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        TextButton.icon(
                          onPressed: () => showCloudHistoryScreen(context),
                          icon: const Icon(Icons.cloud_outlined, size: 18),
                          label: const Text('云端'),
                        ),
                        TextButton.icon(
                          onPressed: () => _clearHistory(context, controller),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                          ),
                          label: const Text('清空'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          _ProfilePostGridSliver(posts: posts),
        ],
      ],
    );
  }

  Future<void> _clearHistory(
    BuildContext context,
    AppController controller,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清空观看历史'),
        content: const Text('只会清除本机的历史记录，不影响抖音账号。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed == true) await controller.clearHistory();
  }
}

/// 稍后再看：纯本地队列，支持单条移除与一键清空。
class _WatchLaterTab extends StatelessWidget {
  const _WatchLaterTab();

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final posts = controller.watchLaterPosts;
    return CustomScrollView(
      primary: true,
      slivers: [
        SliverOverlapInjector(
          handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
        ),
        if (posts.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.watch_later_outlined,
                      size: 44,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '把作品加入稍后再看，会保存在本机这里',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '稍后再看 ${posts.length} 条',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => _clearWatchLater(context, controller),
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('清空'),
                  ),
                ],
              ),
            ),
          ),
          _ProfilePostGridSliver(posts: posts),
        ],
      ],
    );
  }

  Future<void> _clearWatchLater(
    BuildContext context,
    AppController controller,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清空稍后再看'),
        content: const Text('只会清除本机的稍后再看列表，不影响抖音账号。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed == true) await controller.clearWatchLater();
  }
}

class _PostCollection extends StatelessWidget {
  const _PostCollection({
    required this.posts,
    required this.emptyIcon,
    required this.emptyText,
  });

  final List<VideoPost> posts;
  final IconData emptyIcon;
  final String emptyText;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      primary: true,
      slivers: [
        SliverOverlapInjector(
          handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
        ),
        if (posts.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      emptyIcon,
                      size: 44,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      emptyText,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          _ProfilePostGridSliver(posts: posts),
      ],
    );
  }
}

class _ProfilePostGridSliver extends StatelessWidget {
  const _ProfilePostGridSliver({required this.posts});

  final List<VideoPost> posts;

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) => SliverPadding(
        padding: const EdgeInsets.all(16),
        sliver: SliverGrid(
          gridDelegate: PostGrid.delegateFor(
            constraints.crossAxisExtent - 32,
            textScaler: MediaQuery.textScalerOf(context),
            density: AppScope.of(context).preferences.gridDensity,
            showDetails: AppScope.of(context).preferences.showPostDetails,
          ),
          delegate: SliverChildBuilderDelegate(
            (context, index) => PostGridCard(
              post: posts[index],
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      VideoFeedScreen(posts: posts, initialIndex: index),
                ),
              ),
            ),
            childCount: posts.length,
          ),
        ),
      ),
    );
  }
}

/// 「我的」账号标签共用的分页网格：喜欢 / 收藏 / 云端历史。
class _AccountPostsTab extends StatefulWidget {
  const _AccountPostsTab({
    super.key,
    required this.loader,
    required this.emptyIcon,
    required this.emptyText,
    this.header,
  });

  final RemotePostsLoader loader;
  final IconData emptyIcon;
  final String emptyText;
  final Widget? header;

  @override
  State<_AccountPostsTab> createState() => _AccountPostsTabState();
}

class _AccountPostsTabState extends State<_AccountPostsTab>
    with AutomaticKeepAliveClientMixin {
  List<VideoPost> _posts = const [];
  String? _cursor;
  String? _error;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.loader(AppScope.of(context), null);
      if (!mounted) return;
      setState(() {
        _posts = page.items;
        _cursor = page.cursor;
        _hasMore = page.hasMore;
        _loading = false;
      });
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '列表加载失败，请检查网络后重试';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.loader(AppScope.of(context), _cursor);
      if (!mounted) return;
      setState(() {
        final known = _posts.map((post) => post.id).toSet();
        _posts = [..._posts, ...page.items.where((post) => known.add(post.id))];
        _cursor = page.cursor;
        _hasMore = page.hasMore;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
    }
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.extentAfter < 600) _loadMore();
    return false;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = Theme.of(context).colorScheme;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          primary: true,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverOverlapInjector(
              handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
            ),
            if (widget.header != null) SliverToBoxAdapter(child: widget.header),
            if (!_loading && _error == null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
                  child: Row(
                    children: [
                      Text(
                        '${_posts.length}${_hasMore ? '+' : ''} 条',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                      const Spacer(),
                      if (_loadingMore)
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                    ],
                  ),
                ),
              ),
            if (_loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _AccountTabError(message: _error!, onRetry: _load),
              )
            else if (_posts.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _AccountTabEmpty(
                  icon: widget.emptyIcon,
                  text: widget.emptyText,
                ),
              )
            else ...[
              _ProfilePostGridSliver(posts: _posts),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  child: _hasMore
                      ? Center(
                          child: TextButton(
                            onPressed: _loadingMore ? null : _loadMore,
                            child: Text(_loadingMore ? '加载中…' : '加载更多'),
                          ),
                        )
                      : const SizedBox(height: 8),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AccountTabError extends StatelessWidget {
  const _AccountTabError({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_outlined,
              size: 42,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 14),
            FilledButton.tonalIcon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重新加载'),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountTabEmpty extends StatelessWidget {
  const _AccountTabEmpty({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: colors.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
