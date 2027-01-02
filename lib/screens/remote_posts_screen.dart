import 'package:flutter/material.dart';

import '../models/video_post.dart';
import '../services/douyin_web_api.dart';
import '../theme/app_theme.dart';
import '../state/app_controller.dart';
import '../widgets/common.dart';
import '../widgets/post_grid.dart';
import 'settings_screen.dart';
import 'video_feed_screen.dart';

typedef RemotePostsLoader = Future<VideoPage> Function(
  AppController controller,
  String? cursor,
);

/// 云端作品列表的通用分页网格：喜欢、收藏、收藏夹和观看历史共用。
class RemotePostsScreen extends StatelessWidget {
  const RemotePostsScreen({
    super.key,
    required this.title,
    required this.loader,
    required this.emptyText,
    this.actions = const [],
    this.header,
    this.onRemovePost,
    this.removeLabel = '移出',
  });

  final String title;
  final RemotePostsLoader loader;
  final String emptyText;
  final List<Widget> actions;
  final Widget? header;

  /// 非空时每张卡片右上角提供移出操作（例如从收藏夹移出作品）。
  final Future<void> Function(VideoPost post)? onRemovePost;
  final String removeLabel;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: actions,
      ),
      body: RemotePostsView(
        loader: loader,
        emptyText: emptyText,
        header: header,
        title: title,
        onRemovePost: onRemovePost,
        removeLabel: removeLabel,
      ),
    );
  }
}

/// 不带 Scaffold 的分页作品网格，便于嵌入搜索页等自定义页面。
class RemotePostsView extends StatefulWidget {
  const RemotePostsView({
    super.key,
    required this.loader,
    required this.emptyText,
    this.header,
    this.icon = Icons.cloud_outlined,
    this.title,
    this.errorActions = const [],
    this.onRemovePost,
    this.removeLabel = '移出',
  });

  final RemotePostsLoader loader;
  final String emptyText;
  final Widget? header;
  final IconData icon;
  final String? title;
  final List<Widget> errorActions;
  final Future<void> Function(VideoPost post)? onRemovePost;
  final String removeLabel;

  @override
  State<RemotePostsView> createState() => _RemotePostsViewState();
}

class _RemotePostsViewState extends State<RemotePostsView> {
  final _scrollController = ScrollController();
  List<VideoPost> _posts = const [];
  String? _cursor;
  String? _error;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.extentAfter < 600) _loadMore();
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

  Future<void> _removePost(VideoPost post) async {
    final action = widget.onRemovePost;
    if (action == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(widget.removeLabel),
        content: const Text('将这条作品从当前列表中移出？'),
        actions: [
          TextButton(
            key: const ValueKey('post_remove_cancel'),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('post_remove_confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('移出'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await action(post);
      if (!mounted) return;
      setState(() {
        _posts = _posts.where((item) => item.id != post.id).toList();
      });
      showAppSnackBar(context, '已${widget.removeLabel}');
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        error.message.isEmpty ? '${widget.removeLabel}失败，请稍后重试' : error.message,
      );
    } catch (_) {
      if (!mounted) return;
      showAppSnackBar(context, '${widget.removeLabel}失败，请稍后重试');
    }
  }

  Widget _removeButton(VideoPost post) {
    return Tooltip(
      message: widget.removeLabel,
      child: Material(
        color: AppTheme.overlayScrim,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('post_remove_${post.id}'),
          onTap: () => _removePost(post),
          child: const Padding(
            padding: EdgeInsets.all(7),
            child: Icon(
              Icons.playlist_remove_rounded,
              size: 18,
              color: AppTheme.onOverlay,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) => RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (widget.header != null) SliverToBoxAdapter(child: widget.header),
            if (!_loading && _error == null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
                  child: Row(
                    children: [
                      Icon(widget.icon, size: 18, color: colors.primary),
                      const SizedBox(width: 7),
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
                child: _ErrorState(
                  message: _error!,
                  onRetry: _load,
                  actions: widget.errorActions,
                ),
              )
            else if (_posts.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _EmptyState(text: widget.emptyText),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverGrid(
                  gridDelegate: PostGrid.delegateFor(
                    constraints.maxWidth - 32,
                    textScaler: MediaQuery.textScalerOf(context),
                    density: AppScope.of(context).preferences.gridDensity,
                    showDetails: AppScope.of(context)
                        .preferences
                        .showPostDetails,
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final post = _posts[index];
                    return PostGridCard(
                      post: post,
                      overlay: widget.onRemovePost == null
                          ? null
                          : _removeButton(post),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => VideoFeedScreen(
                            posts: _posts,
                            initialIndex: index,
                            title: widget.title,
                          ),
                        ),
                      ),
                    );
                  }, childCount: _posts.length),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({
    required this.message,
    required this.onRetry,
    this.actions = const [],
  });

  final String message;
  final Future<void> Function() onRetry;
  final List<Widget> actions;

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
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: actions,
              ),
            ],
            if (message.contains('Cookie')) ...[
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
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.inbox_outlined,
              size: 44,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                height: 1.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
