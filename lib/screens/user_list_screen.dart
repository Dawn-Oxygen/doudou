import 'package:flutter/material.dart';

import '../models/video_post.dart';
import '../services/douyin_web_api.dart';
import '../state/app_controller.dart';
import '../widgets/common.dart';
import '../widgets/ui_kit.dart';
import 'author_screen.dart';
import 'settings_screen.dart';

Future<void> showUserListScreen(
  BuildContext context, {
  required String secUid,
  required String title,
  required bool followers,
}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          UserListScreen(secUid: secUid, title: title, followers: followers),
    ),
  );
}

class UserListScreen extends StatefulWidget {
  const UserListScreen({
    super.key,
    required this.secUid,
    required this.title,
    required this.followers,
  });

  final String secUid;
  final String title;
  final bool followers;

  @override
  State<UserListScreen> createState() => _UserListScreenState();
}

class _UserListScreenState extends State<UserListScreen> {
  final _scrollController = ScrollController();
  List<VideoAuthor> _authors = const [];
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
    if (_scrollController.position.extentAfter < 500) _loadMore();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await AppScope.of(context).api
          .fetchUserRelations(widget.secUid, followers: widget.followers);
      if (!mounted) return;
      setState(() {
        _authors = page.items;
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
      final page = await AppScope.of(context).api.fetchUserRelations(
        widget.secUid,
        followers: widget.followers,
        cursor: _cursor,
      );
      if (!mounted) return;
      setState(() {
        final known = _authors.map((author) => author.id).toSet();
        _authors = [
          ..._authors,
          ...page.items.where((author) => known.add(author.id)),
        ];
        _cursor = page.cursor;
        _hasMore = page.hasMore;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
      showAppSnackBar(context, '下一页加载失败，请稍后重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: RefreshIndicator(onRefresh: _load, child: _buildBody(colors)),
    );
  }

  Widget _buildBody(ColorScheme colors) {
    if (_loading) {
      return const LoadingState(label: '正在读取用户列表…');
    }
    if (_error != null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const SizedBox(height: 60),
          ErrorState(
            message: _error!,
            onRetry: _load,
            actions: [
              if (_error!.contains('Cookie'))
                TextButton.icon(
                  onPressed: () => showSettingsScreen(context),
                  icon: const Icon(Icons.login_rounded),
                  label: const Text('前往设置登录'),
                ),
            ],
          ),
        ],
      );
    }
    if (_authors.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const SizedBox(height: 60),
          EmptyState(
            icon: widget.followers
                ? Icons.group_outlined
                : Icons.people_outline_rounded,
            title: widget.followers ? '还没有粉丝' : '还没有关注任何人',
            message: '在抖音里关注更多创作者后，这里会同步显示。',
          ),
        ],
      );
    }
    return ListView.separated(
      controller: _scrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
      itemCount: _authors.length + (_loadingMore ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        if (index == _authors.length) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        final author = _authors[index];
        final following = AppScope.of(context)
            .isFollowingAuthor(author.id, followStatus: author.followStatus);
        return SurfaceCard(
          onTap: author.isUsable
              ? () => showAuthorScreen(context, author)
              : null,
          child: Row(
            children: [
              NetworkAvatar(url: author.avatarUrl, size: 52),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            author.nickname,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                        if (author.verified) ...[
                          const SizedBox(width: 4),
                          Icon(
                            Icons.verified_rounded,
                            size: 15,
                            color: colors.primary,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      author.signature.isNotEmpty
                          ? author.signature
                          : (author.uniqueId.isEmpty
                                ? '抖音创作者'
                                : '抖音号：${author.uniqueId}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        if (author.followerCount > 0)
                          IconPill(
                            icon: Icons.people_alt_rounded,
                            label: '${formatCount(author.followerCount)} 粉丝',
                          ),
                        if (author.followerCount > 0) const SizedBox(width: 6),
                        if (following)
                          IconPill(
                            icon: Icons.check_rounded,
                            label: author.followStatus == 2 ? '互相关注' : '已关注',
                            color: colors.primary,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
            ],
          ),
        );
      },
    );
  }
}
