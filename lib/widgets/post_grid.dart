import 'package:flutter/material.dart';

import '../models/app_preferences.dart';
import '../models/video_post.dart';
import '../screens/video_feed_screen.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'ui_kit.dart';

class PostGrid extends StatelessWidget {
  const PostGrid({
    super.key,
    required this.posts,
    this.padding = const EdgeInsets.all(16),
    this.crossAxisCount,
    this.shrinkWrap = false,
    this.onTap,
    this.onLongPress,
  });

  final List<VideoPost> posts;
  final EdgeInsets padding;
  final int? crossAxisCount;
  final bool shrinkWrap;
  final ValueChanged<int>? onTap;
  final ValueChanged<int>? onLongPress;

  static SliverGridDelegateWithFixedCrossAxisCount delegateFor(
    double width, {
    int? columns,
    TextScaler textScaler = TextScaler.noScaling,
    GridDensity density = GridDensity.standard,
    bool showDetails = true,
  }) {
    final count =
        columns ?? ((width + 12) / density.cardWidth).floor().clamp(2, 6);
    final cardWidth = (width - (count - 1) * 12) / count;
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: count,
      mainAxisExtent: cardWidth * 1.2 + textScaler.scale(showDetails ? 96 : 64),
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
    );
  }

  @override
  Widget build(BuildContext context) {
    final preferences = AppScope.of(context).preferences;
    return LayoutBuilder(
      builder: (context, constraints) => GridView.builder(
        padding: padding,
        shrinkWrap: shrinkWrap,
        physics: shrinkWrap ? const NeverScrollableScrollPhysics() : null,
        itemCount: posts.length,
        gridDelegate: delegateFor(
          constraints.maxWidth - padding.horizontal,
          columns: crossAxisCount,
          textScaler: MediaQuery.textScalerOf(context),
          density: preferences.gridDensity,
          showDetails: preferences.showPostDetails,
        ),
        itemBuilder: (context, index) => PostGridCard(
          post: posts[index],
          onTap: () => _open(context, index),
          onLongPress: onLongPress == null ? null : () => onLongPress!(index),
        ),
      ),
    );
  }

  void _open(BuildContext context, int index) {
    final callback = onTap;
    if (callback != null) {
      callback(index);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoFeedScreen(posts: posts, initialIndex: index),
      ),
    );
  }
}

class PostGridCard extends StatelessWidget {
  const PostGridCard({
    super.key,
    required this.post,
    this.onTap,
    this.onLongPress,
    this.overlay,
  });

  final VideoPost post;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// 封面右上角的附加操作（例如从收藏夹移出）。
  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final images = post.isImagePost;
    final showDetails = AppScope.of(context).preferences.showPostDetails;
    final scaler = MediaQuery.textScalerOf(context);
    final open =
        onTap ??
        () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => VideoFeedScreen(posts: [post]),
          ),
        );
    return InkWell(
      key: ValueKey('post_${post.id}_action'),
      onTap: open,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
              child: ColoredBox(
                color: colors.surfaceContainerHigh,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    PostCover(url: post.coverUrl),
                    const Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 72,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [
                              AppTheme.overlayScrimStrong,
                              AppTheme.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (images)
                      const Positioned(
                        left: 8,
                        top: 8,
                        child: CoverBadge(
                          icon: Icons.collections_rounded,
                          label: '图文',
                        ),
                      ),
                    if (!images)
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: CoverBadge(
                          icon: Icons.play_arrow_rounded,
                          label: post.duration.inSeconds > 0
                              ? formatDuration(post.duration)
                              : '播放',
                        ),
                      ),
                    if (overlay != null)
                      Positioned(right: 6, top: 6, child: overlay!),
                    Positioned(
                      left: 10,
                      bottom: 10,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.favorite_rounded,
                            size: 13,
                            color: AppTheme.onOverlay,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            formatCount(post.likeCount),
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: AppTheme.onOverlay,
                                  shadows: const [
                                    Shadow(
                                      color: AppTheme.overlayScrim,
                                      blurRadius: 3,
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
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: scaler.scale(12) * 1.42 * 2,
            child: Text(
              post.description.isEmpty ? '无描述' : post.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                height: 1.42,
                color: colors.onSurface,
              ),
            ),
          ),
          if (showDetails) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                NetworkAvatar(url: post.author.avatarUrl, size: 16),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    post.author.nickname,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                if (post.createdAt != null)
                  Flexible(
                    child: Text(
                      formatRelativeTime(post.createdAt),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
