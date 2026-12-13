import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/video_post.dart';
import '../services/douyin_web_api.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/post_grid.dart';
import '../widgets/ui_kit.dart';
import 'video_feed_screen.dart';

Future<void> showMusicScreen(
  BuildContext context, {
  required String musicId,
  String fallbackTitle = '',
}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          MusicScreen(musicId: musicId, fallbackTitle: fallbackTitle),
    ),
  );
}

class MusicScreen extends StatefulWidget {
  const MusicScreen({
    super.key,
    required this.musicId,
    this.fallbackTitle = '',
  });

  final String musicId;
  final String fallbackTitle;

  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> {
  final _scrollController = ScrollController();
  MusicInfo? _music;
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
      final api = AppScope.of(context).api;
      final results = await Future.wait<Object>([
        api.fetchMusic(widget.musicId),
        api.fetchMusicPosts(widget.musicId),
      ]);
      if (!mounted) return;
      final page = results[1] as VideoPage;
      setState(() {
        _music = results[0] as MusicInfo;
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
        _error = '音乐信息加载失败，请检查网络后重试';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await AppScope.of(context).api
          .fetchMusicPosts(widget.musicId, cursor: _cursor);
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
    final colors = Theme.of(context).colorScheme;
    final music = _music;
    final title = music?.title ?? widget.fallbackTitle;
    return Scaffold(
      appBar: AppBar(title: const Text('音乐')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Container(
                margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppTheme.radiusXLarge),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      colors.secondaryContainer,
                      colors.surfaceContainerHigh,
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(
                        AppTheme.radiusMedium,
                      ),
                      child: SizedBox(
                        width: 88,
                        height: 88,
                        child: PostCover(url: music?.coverUrl ?? ''),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title.isEmpty ? '未知音乐' : title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          if (music != null && music.author.isNotEmpty)
                            Text(
                              music.isOriginal
                                  ? '原声 · ${music.author}'
                                  : music.author,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: colors.onSecondaryContainer,
                                  ),
                            ),
                          const SizedBox(height: 5),
                          if (music != null && music.contentCount > 0)
                            Text(
                              '${formatCount(music.contentCount)} 个作品使用',
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              if (music != null && music.duration.inSeconds > 0)
                                _Pill(
                                  icon: Icons.timer_outlined,
                                  label: formatDuration(music.duration),
                                ),
                              if (music != null && music.webUrl.isNotEmpty)
                                ActionChip(
                                  avatar: const Icon(
                                    Icons.open_in_new_rounded,
                                    size: 15,
                                  ),
                                  label: const Text('抖音音乐页'),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => launchUrl(
                                    Uri.parse(music.webUrl),
                                    mode: LaunchMode.externalApplication,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 20, 18, 10),
                child: SectionHeader(
                  title: '使用该音乐的作品',
                  eyebrow: 'Related videos',
                  icon: Icons.queue_music_rounded,
                  subtitle: '${_posts.length}${_hasMore ? '+' : ''} 条',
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
                child: _MusicError(message: _error!, onRetry: _load),
              )
            else if (_posts.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: Text('暂时没有使用该音乐的作品')),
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
                              title: title,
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
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: .6),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: colors.onSurfaceVariant),
          const SizedBox(width: 3),
          Text(label, style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
    );
  }
}

class _MusicError extends StatelessWidget {
  const _MusicError({required this.message, required this.onRetry});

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
              Icons.music_off_outlined,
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
