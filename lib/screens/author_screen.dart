import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/video_post.dart';
import '../services/douyin_im_api.dart';
import '../services/douyin_web_api.dart';
import '../services/gallery_saver.dart';
import '../services/post_media_saver.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/login_sheet.dart';
import '../widgets/post_grid.dart';
import '../widgets/ui_kit.dart';
import 'im_chat_screen.dart';
import 'user_list_screen.dart';
import 'video_feed_screen.dart';

Future<void> showAuthorScreen(BuildContext context, VideoAuthor author) {
  return Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => AuthorScreen(author: author)));
}

class AuthorScreen extends StatefulWidget {
  const AuthorScreen({super.key, required this.author, this.saveMedia});

  final VideoAuthor author;

  /// 批量保存单条作品的实现；默认写入本机下载目录，测试可注入替身。
  final Future<int> Function(VideoPost post)? saveMedia;

  @override
  State<AuthorScreen> createState() => _AuthorScreenState();
}

class _AuthorScreenState extends State<AuthorScreen> {
  final _scrollController = ScrollController();
  late VideoAuthor _author;
  List<VideoPost> _posts = const [];
  String? _cursor;
  String? _error;
  bool _loading = true;
  bool _loadingMore = false;
  bool _openingChat = false;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    _author = widget.author;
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
      final api = AppScope.of(context).api;
      final profile = await api.fetchUserProfile(_author.id);
      final page = await api.fetchUserPosts(_author.id);
      if (!mounted) return;
      setState(() {
        _author = profile;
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
        _error = '作者主页加载失败，请检查网络后重试';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await AppScope.of(context).api
          .fetchUserPosts(_author.id, cursor: _cursor);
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
      showAppSnackBar(context, '更多作品加载失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_author.nickname),
        actions: [
          IconButton(
            key: const ValueKey('author_batch_download'),
            onPressed: _posts.isEmpty ? null : () => _batchDownload(context),
            icon: const Icon(Icons.download_for_offline_outlined),
            tooltip: '批量保存作品',
          ),
          IconButton(
            onPressed: _author.webUrl.isEmpty
                ? null
                : () => launchUrl(
                    Uri.parse(_author.webUrl),
                    mode: LaunchMode.externalApplication,
                  ),
            icon: const Icon(Icons.open_in_new_rounded),
            tooltip: '在抖音中打开',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: _buildHeader(context, controller)),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
                child: SectionHeader(
                  title: '作品',
                  eyebrow: 'Posts',
                  icon: Icons.grid_on_rounded,
                  subtitle: '${_posts.length}${_hasMore ? '+' : ''} 条公开作品',
                  action: _loadingMore
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                ),
              ),
            ),
            if (_loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null && _posts.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _ErrorState(message: _error!, onRetry: _load),
              )
            else if (_posts.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: const _EmptyState(),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverLayoutBuilder(
                  builder: (context, constraints) => SliverGrid(
                    gridDelegate: PostGrid.delegateFor(
                      constraints.crossAxisExtent,
                      textScaler: MediaQuery.textScalerOf(context),
                      density: AppScope.of(context).preferences.gridDensity,
                      showDetails: AppScope.of(context)
                          .preferences
                          .showPostDetails,
                    ),
                    delegate: SliverChildBuilderDelegate((context, index) {
                      return PostGridCard(
                        post: _posts[index],
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => VideoFeedScreen(
                              posts: _posts,
                              initialIndex: index,
                              title: _author.nickname,
                            ),
                          ),
                        ),
                      );
                    }, childCount: _posts.length),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleFollow(
    BuildContext context,
    AppController controller,
  ) async {
    if (!controller.hasCookie) {
      await showLoginSheet(context);
      return;
    }
    final ok = await controller.toggleAuthorFollow(
      _author.id,
      uid: _author.uid,
      followStatus: _author.followStatus,
    );
    if (!ok && context.mounted) {
      showAppSnackBar(context, controller.interactionError ?? '关注失败，请稍后重试');
    }
  }

  /// 批量保存当前已加载的作品：视频取最高清晰度，图文逐张保存。
  Future<void> _batchDownload(BuildContext context) async {
    final posts = _posts
        .where((post) => post.hasPlayableMedia)
        .toList(growable: false);
    if (posts.isEmpty) {
      showAppSnackBar(context, '当前没有可保存的作品');
      return;
    }
    if (!supportsBatchDownload) {
      showAppSnackBar(context, 'Web 端暂不支持批量保存，请在单条作品里逐个保存');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('批量保存作品'),
        content: Text(
          '将把当前已加载的 ${posts.length} 条作品保存到本机的「抖抖」目录，'
          '视频按最高清晰度保存，图文保存全部图片。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('author_batch_confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('开始保存'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final progress = ValueNotifier<String>('准备中…');
    final navigator = Navigator.of(context, rootNavigator: true);
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('正在批量保存'),
          content: ValueListenableBuilder<String>(
            valueListenable: progress,
            builder: (context, value, _) => Row(
              children: [
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 14),
                Expanded(child: Text(value)),
              ],
            ),
          ),
        ),
      ),
    );

    final saver = widget.saveMedia ?? savePostMedia;
    var saved = 0;
    var failed = 0;
    for (var i = 0; i < posts.length; i++) {
      final post = posts[i];
      progress.value = '正在保存 ${i + 1} / ${posts.length} 条作品…';
      try {
        await saver(post);
        saved++;
      } catch (_) {
        failed++;
      }
    }
    if (navigator.canPop()) navigator.pop();
    if (!context.mounted) return;
    showAppSnackBar(
      context,
      failed == 0
          ? gallerySaveSupported
                ? '已保存 $saved 条作品到系统相册「抖抖」'
                : '已保存 $saved 条作品到「抖抖」目录'
          : '已保存 $saved 条，$failed 条保存失败',
    );
  }

  /// 打开与该作者的私信会话；还没有会话时主动用官方 609 创建。
  Future<void> _openChat(BuildContext context) async {
    if (_openingChat) return;
    final controller = AppScope.of(context);
    if (!controller.hasCookie) {
      await showLoginSheet(context);
      return;
    }
    setState(() => _openingChat = true);
    try {
      final conversation = await controller.startConversationWith(_author);
      if (!context.mounted) return;
      await showImChatScreen(context, conversation);
    } on DouyinImException catch (error) {
      if (!context.mounted) return;
      showAppSnackBar(
        context,
        error.message.isEmpty ? '发起私信失败，请稍后重试' : error.message,
      );
    } catch (_) {
      if (!context.mounted) return;
      showAppSnackBar(context, '发起私信失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _openingChat = false);
    }
  }

  Widget _buildHeader(BuildContext context, AppController controller) {
    final colors = Theme.of(context).colorScheme;
    final following = controller.isFollowingAuthor(
      _author.id,
      followStatus: _author.followStatus,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: HeroCard(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.primaryContainer,
                  ),
                  child: NetworkAvatar(url: _author.avatarUrl, size: 78),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              _author.nickname,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                          if (_author.verified) ...[
                            const SizedBox(width: 4),
                            Icon(
                              Icons.verified_rounded,
                              size: 19,
                              color: colors.primary,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _author.uniqueId.isEmpty
                            ? '抖音创作者'
                            : '抖音号：${_author.uniqueId}',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                      const SizedBox(height: 8),
                      if (_author.signature.isNotEmpty)
                        Text(
                          _author.signature,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                _Stat(
                  value: _author.followingCount,
                  label: '关注',
                  onTap: () => showUserListScreen(
                    context,
                    secUid: _author.id,
                    title: '${_author.nickname} 的关注',
                    followers: false,
                  ),
                ),
                _Stat(
                  value: _author.followerCount,
                  label: '粉丝',
                  onTap: () => showUserListScreen(
                    context,
                    secUid: _author.id,
                    title: '${_author.nickname} 的粉丝',
                    followers: true,
                  ),
                ),
                _Stat(value: _author.totalLikes, label: '获赞'),
                const Spacer(),
                if (_author.contentCount > 0)
                  Text(
                    '${_author.contentCount} 个作品',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.onSurfaceVariant),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: following
                      ? FilledButton.tonalIcon(
                          onPressed: () => _toggleFollow(context, controller),
                          icon: const Icon(Icons.check_rounded, size: 18),
                          label: const Text('已关注'),
                        )
                      : FilledButton.icon(
                          onPressed: () => _toggleFollow(context, controller),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('关注'),
                        ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  key: const ValueKey('author_message'),
                  onPressed: _openingChat ? null : () => _openChat(context),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  icon: _openingChat
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.mail_outline_rounded, size: 18),
                  label: const Text('私信'),
                ),
                const SizedBox(width: 8),
                IconButton.outlined(
                  key: const ValueKey('author_web'),
                  onPressed: _author.webUrl.isEmpty
                      ? null
                      : () => launchUrl(
                          Uri.parse(_author.webUrl),
                          mode: LaunchMode.externalApplication,
                        ),
                  tooltip: '抖音主页',
                  icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label, this.onTap});

  final int value;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
      child: Padding(
        padding: const EdgeInsets.only(right: 22, top: 2, bottom: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              formatCount(value),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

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

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.video_library_outlined,
              size: 42,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              '该主页暂无可展示的公开作品',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
