import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/video_post.dart';
import '../screens/author_screen.dart';
import '../screens/collection_screen.dart';
import '../screens/music_screen.dart';
import '../screens/topic_screen.dart';
import '../screens/video_feed_screen.dart';
import '../services/douyin_web_api.dart';
import '../services/media_downloader.dart';
import '../services/video_preloader.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import 'comments_sheet.dart';
import 'common.dart';
import 'video_surface.dart';

class PostFeedPage extends StatelessWidget {
  const PostFeedPage({
    super.key,
    required this.post,
    required this.active,
    this.onCompleted,
    this.preloader,
  });

  final VideoPost post;
  final bool active;

  /// 当前作品播放结束时的回调，用于自动连播。
  final VoidCallback? onCompleted;

  /// 列表上下文的视频预加载器。
  final VideoPreloader? preloader;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final immersive = controller.preferences.immersiveMode;
    return Stack(
      fit: StackFit.expand,
      children: [
        VideoSurface(
          post: post,
          active: active,
          onCompleted: onCompleted,
          preloader: preloader,
        ),
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  AppTheme.overlayScrim,
                  AppTheme.transparent,
                  AppTheme.transparent,
                  AppTheme.overlayScrimStrong,
                ],
                stops: [0, .18, .48, 1],
              ),
            ),
          ),
        ),
        Positioned(
          left: 16,
          right: immersive ? 16 : 92,
          bottom: immersive ? 24 : 20,
          child: _PostCaption(post: post, immersive: immersive),
        ),
        if (!immersive)
          Positioned(
            right: 8,
            bottom: 26,
            child: _PostActions(post: post, controller: controller),
          ),
      ],
    );
  }
}

class _PostCaption extends StatelessWidget {
  const _PostCaption({required this.post, required this.immersive});

  final VideoPost post;

  /// 沉浸模式只显示作品标题（描述），隐藏作者、话题、位置和音乐。
  final bool immersive;

  @override
  Widget build(BuildContext context) {
    const shadow = [Shadow(color: AppTheme.overlayScrim, blurRadius: 3)];
    final topics = post.hashtags
        .where((tag) => tag.isUsable)
        .take(4)
        .toList(growable: false);
    return DefaultTextStyle.merge(
      style: Theme.of(context).textTheme.bodyMedium!
          .copyWith(color: AppTheme.onOverlay, shadows: shadow),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!immersive) ...[
            InkWell(
              onTap: post.author.isUsable
                  ? () => showAuthorScreen(context, post.author)
                  : null,
              borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        '@${post.author.nickname}',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(color: AppTheme.onOverlay),
                      ),
                    ),
                    if (post.author.verified) ...[
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.verified,
                        color: AppTheme.accent,
                        size: 16,
                      ),
                    ],
                    if (post.createdAt != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        '· ${formatRelativeTime(post.createdAt)}',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: AppTheme.onOverlayVariant),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 7),
          ],
          Text.rich(
            _descriptionText(post.description),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style:
                (immersive
                        ? Theme.of(context).textTheme.bodyLarge
                        : Theme.of(context).textTheme.bodyMedium)
                    ?.copyWith(height: 1.45, color: AppTheme.onOverlay),
          ),
          if (!immersive) ...[
            if (topics.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final topic in topics)
                    _TopicChip(
                      tag: topic,
                      onTap: () => showTopicScreen(
                        context,
                        topicId: topic.id,
                        fallbackName: topic.name,
                      ),
                    ),
                ],
              ),
            ],
            if (post.location.isNotEmpty) ...[
              const SizedBox(height: 7),
              Row(
                children: [
                  const Icon(
                    Icons.location_on_outlined,
                    size: 14,
                    color: AppTheme.onOverlay,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    post.location,
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: AppTheme.onOverlay),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 9),
            InkWell(
              onTap: post.musicId.isNotEmpty
                  ? () => showMusicScreen(
                      context,
                      musicId: post.musicId,
                      fallbackTitle: post.musicTitle,
                    )
                  : null,
              borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    const Icon(
                      Icons.music_note_rounded,
                      size: 16,
                      color: AppTheme.onOverlay,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        _musicLabel(post),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: AppTheme.onOverlay),
                      ),
                    ),
                    if (post.musicId.isNotEmpty)
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: AppTheme.onOverlay,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _musicLabel(VideoPost post) {
    if (post.musicTitle.isEmpty) return '原声 · ${post.author.nickname}';
    if (post.musicAuthor.isEmpty) return post.musicTitle;
    return '${post.musicTitle} · ${post.musicAuthor}';
  }

  TextSpan _descriptionText(String text) {
    if (text.isEmpty) return const TextSpan(text: '');
    final spans = <TextSpan>[];
    final matches = RegExp(r'#[^#\s]+').allMatches(text);
    var start = 0;
    for (final match in matches) {
      if (match.start > start) {
        spans.add(TextSpan(text: text.substring(start, match.start)));
      }
      spans.add(
        TextSpan(
          text: match.group(0),
          style: const TextStyle(
            color: AppTheme.onOverlay,
            fontWeight: FontWeight.w500,
          ),
        ),
      );
      start = match.end;
    }
    if (start < text.length) {
      spans.add(TextSpan(text: text.substring(start)));
    }
    return TextSpan(children: spans);
  }
}

class _TopicChip extends StatelessWidget {
  const _TopicChip({required this.tag, required this.onTap});

  final VideoTag tag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.onOverlay.withValues(alpha: .16),
      borderRadius: BorderRadius.circular(AppTheme.radiusPill),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.tag_rounded,
                size: 13,
                color: AppTheme.onOverlay,
              ),
              const SizedBox(width: 3),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 128),
                child: Text(
                  tag.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: AppTheme.onOverlay),
                ),
              ),
              const SizedBox(width: 2),
              const Icon(
                Icons.chevron_right_rounded,
                size: 14,
                color: AppTheme.onOverlayVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PostActions extends StatelessWidget {
  const _PostActions({required this.post, required this.controller});

  final VideoPost post;
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            InkWell(
              onTap: post.author.isUsable
                  ? () => showAuthorScreen(context, post.author)
                  : null,
              customBorder: const CircleBorder(),
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: AppTheme.onOverlay, width: 2),
                ),
                child: NetworkAvatar(url: post.author.avatarUrl, size: 48),
              ),
            ),
            if (post.author.isUsable)
              Positioned(
                bottom: -11,
                child: Material(
                  color: controller.isFollowing(post)
                      ? AppTheme.onOverlay
                      : AppTheme.like,
                  shape: const CircleBorder(),
                  child: InkWell(
                    onTap: () async {
                      final ok = await controller.toggleFollow(post);
                      if (!ok && context.mounted) {
                        showAppSnackBar(context, '已在本机关注，抖音同步失败');
                      }
                    },
                    customBorder: const CircleBorder(),
                    child: SizedBox(
                      width: 23,
                      height: 23,
                      child: Icon(
                        controller.isFollowing(post) ? Icons.check : Icons.add,
                        size: 17,
                        color: controller.isFollowing(post)
                            ? AppTheme.like
                            : AppTheme.onOverlay,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 23),
        _ActionButton(
          icon: controller.isLiked(post)
              ? Icons.favorite_rounded
              : Icons.favorite_border_rounded,
          label: formatCount(
            post.likeCount + (controller.isLiked(post) ? 1 : 0),
          ),
          color: controller.isLiked(post) ? AppTheme.like : AppTheme.onOverlay,
          onTap: () async {
            final ok = await controller.toggleLike(post);
            if (!ok && context.mounted) {
              showAppSnackBar(context, '已在本机点赞，抖音同步失败');
            }
          },
        ),
        _ActionButton(
          icon: Icons.chat_bubble_rounded,
          label: formatCount(post.commentCount),
          onTap: () => showCommentsSheet(context, post),
        ),
        _ActionButton(
          icon: controller.isSaved(post)
              ? Icons.bookmark_rounded
              : Icons.bookmark_border_rounded,
          label: controller.isSaved(post)
              ? '已收藏'
              : formatCount(post.collectCount),
          color: controller.isSaved(post)
              ? AppTheme.collect
              : AppTheme.onOverlay,
          onTap: () async {
            final ok = await controller.toggleSave(post);
            if (!ok && context.mounted) {
              showAppSnackBar(context, '已在本机收藏，抖音同步失败');
            }
          },
        ),
        _ActionButton(
          icon: Icons.share_rounded,
          label: formatCount(post.shareCount),
          onTap: () => _sharePost(context),
        ),
        _ActionButton(
          icon: Icons.more_horiz_rounded,
          label: '更多',
          onTap: () => _showMore(context),
        ),
        const SizedBox(height: 2),
      ],
    );
  }

  Future<void> _sharePost(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.ios_share_rounded),
              title: const Text('分享到其他应用'),
              subtitle: const Text('调用系统分享面板'),
              onTap: () async {
                Navigator.pop(sheetContext);
                await _systemShare(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('复制作品链接'),
              subtitle: const Text('包含作品介绍与网页地址'),
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: post.shareText));
                if (!sheetContext.mounted) return;
                Navigator.pop(sheetContext);
                showAppSnackBar(context, '作品介绍和链接已复制');
              },
            ),
            ListTile(
              leading: const Icon(Icons.open_in_new_rounded),
              title: const Text('在浏览器中打开原作品'),
              subtitle: const Text('查看完整页面、评论与作者主页'),
              onTap: () async {
                Navigator.pop(sheetContext);
                await _openWeb(context, post.webUrl);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _systemShare(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    try {
      await SharePlus.instance.share(
        ShareParams(
          text: post.shareText,
          subject: post.description.isEmpty ? '抖抖作品' : post.description,
          sharePositionOrigin: box == null
              ? null
              : box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (_) {
      if (context.mounted) showAppSnackBar(context, '系统分享不可用，请改用复制链接');
    }
  }

  Future<void> _showMore(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (post.author.isUsable)
              ListTile(
                leading: const Icon(Icons.person_outline_rounded),
                title: const Text('查看作者主页'),
                subtitle: Text(post.author.nickname),
                onTap: () {
                  Navigator.pop(sheetContext);
                  showAuthorScreen(context, post.author);
                },
              ),
            if (post.musicId.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.library_music_outlined),
                title: const Text('查看同款音乐'),
                subtitle: Text(post.musicTitle),
                onTap: () {
                  Navigator.pop(sheetContext);
                  showMusicScreen(
                    context,
                    musicId: post.musicId,
                    fallbackTitle: post.musicTitle,
                  );
                },
              ),
            ListTile(
              leading: const Icon(Icons.folder_special_outlined),
              title: const Text('收藏到收藏夹'),
              subtitle: Text(
                AppScope.of(context).folders.isEmpty
                    ? '新建一个收藏夹来整理作品'
                    : '按主题整理已收藏的作品',
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                _saveToFolder(context, post);
              },
            ),
            ListTile(
              leading: const Icon(Icons.auto_awesome_motion_outlined),
              title: const Text('查看更多相关推荐'),
              subtitle: const Text('通过抖音接口获取相似作品'),
              onTap: () {
                Navigator.pop(sheetContext);
                _openRelated(context);
              },
            ),
            if (!post.isImagePost)
              ListTile(
                leading: const Icon(Icons.download_for_offline_outlined),
                title: const Text('保存视频到本地'),
                subtitle: Text(kIsWeb ? '在浏览器中打开并自行保存' : '下载到本机的「抖抖」目录'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _downloadVideo(context);
                },
              ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.visibility_off_outlined),
              title: const Text('不感兴趣'),
              subtitle: const Text('从推荐流移除这条作品'),
              onTap: () {
                Navigator.pop(sheetContext);
                _hide(context, author: false);
              },
            ),
            if (post.author.isUsable)
              ListTile(
                leading: const Icon(Icons.block_outlined),
                title: const Text('屏蔽该作者'),
                subtitle: Text('不再显示 @${post.author.nickname} 的作品'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _hide(context, author: true);
                },
              ),
            ListTile(
              leading: const Icon(Icons.link_rounded),
              title: const Text('在浏览器中打开'),
              onTap: () {
                Navigator.pop(sheetContext);
                _openWeb(context, post.webUrl);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _saveToFolder(BuildContext context, VideoPost post) async {
    final controller = AppScope.of(context);
    if (controller.folders.isEmpty) {
      final folder = await showCreateFolderDialog(context, controller);
      if (folder == null) return;
      await controller.saveToFolder(folder.id, post);
      if (context.mounted) {
        showAppSnackBar(context, '已收藏到「${folder.name}」');
      }
      return;
    }
    final folderId = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                '收藏到收藏夹',
                style: Theme.of(sheetContext).textTheme.titleMedium,
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final folder in controller.folders)
                    ListTile(
                      leading: const Icon(Icons.folder_outlined),
                      title: Text(folder.name),
                      subtitle: Text('${folder.postIds.length} 个作品'),
                      trailing: controller.isInFolder(folder.id, post.id)
                          ? const Icon(Icons.check_circle_rounded)
                          : null,
                      onTap: () => Navigator.pop(sheetContext, folder.id),
                    ),
                  ListTile(
                    leading: const Icon(Icons.create_new_folder_outlined),
                    title: const Text('新建收藏夹'),
                    onTap: () => Navigator.pop(sheetContext, '__create__'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (folderId == null) return;
    if (!context.mounted) return;
    if (folderId == '__create__') {
      final folder = await showCreateFolderDialog(context, controller);
      if (folder == null) return;
      await controller.saveToFolder(folder.id, post);
      if (context.mounted) {
        showAppSnackBar(context, '已收藏到「${folder.name}」');
      }
      return;
    }
    var folderName = '';
    for (final item in controller.folders) {
      if (item.id == folderId) folderName = item.name;
    }
    await controller.saveToFolder(folderId, post);
    if (folderName.isNotEmpty && context.mounted) {
      showAppSnackBar(context, '已收藏到「$folderName」');
    }
  }

  Future<void> _downloadVideo(BuildContext context) async {
    final app = AppScope.of(context);
    final source = post.playUrls.isNotEmpty
        ? post.playUrls.first
        : post.videoUrl;
    if (source.isEmpty) {
      showAppSnackBar(context, '没有可保存的视频地址');
      return;
    }
    final url = app.api.playbackUrl(source, viaProxy: kIsWeb);
    final fileName =
        'doudou_${post.id}_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final progress = ValueNotifier<double>(0);
    final navigator = Navigator.of(context, rootNavigator: true);

    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('正在保存视频'),
          content: ValueListenableBuilder<double>(
            valueListenable: progress,
            builder: (context, value, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(value: value <= 0 ? null : value),
                const SizedBox(height: 12),
                Text(
                  value <= 0
                      ? '正在连接视频地址…'
                      : '${(value * 100).toStringAsFixed(0)}%',
                ),
              ],
            ),
          ),
        ),
      ),
    );

    try {
      final result = await downloadMedia(
        url: url,
        fileName: fileName,
        headers: const {
          'User-Agent': 'Mozilla/5.0',
          'Referer': 'https://www.douyin.com/',
        },
        onProgress: (value) => progress.value = value,
      );
      if (navigator.canPop()) navigator.pop();
      if (!context.mounted) return;
      showAppSnackBar(
        context,
        result.openedExternally
            ? '已在浏览器打开视频地址，可自行保存'
            : '已保存到 ${result.location}',
      );
    } catch (error) {
      if (navigator.canPop()) navigator.pop();
      if (!context.mounted) return;
      showAppSnackBar(context, '保存失败：$error');
    }
  }

  Future<void> _hide(BuildContext context, {required bool author}) async {
    final app = AppScope.of(context);
    await app.hidePost(post, alsoAuthor: author);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            author ? '已屏蔽 @${post.author.nickname} 的作品' : '已标记为不感兴趣',
          ),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              unawaited(app.unhidePost(post.id));
              if (author) unawaited(app.unhideAuthor(post.author.id));
              unawaited(app.loadFeed(force: true));
            },
          ),
        ),
      );
  }

  Future<void> _openRelated(BuildContext context) async {
    showAppSnackBar(context, '正在获取相关作品…');
    try {
      final related = await AppScope.of(context).api.fetchRelated(post);
      if (!context.mounted) return;
      if (related.isEmpty) {
        showAppSnackBar(context, '暂时没有相关作品');
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoFeedScreen(posts: related),
        ),
      );
    } on DouyinApiException catch (error) {
      if (context.mounted) showAppSnackBar(context, error.message);
    } catch (_) {
      if (context.mounted) showAppSnackBar(context, '相关作品加载失败，请稍后重试');
    }
  }

  Future<void> _openWeb(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      showAppSnackBar(context, '无法打开浏览器');
    }
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color = AppTheme.onOverlay,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          IconButton.filledTonal(
            onPressed: onTap,
            style: IconButton.styleFrom(
              backgroundColor: AppTheme.overlaySurface,
              foregroundColor: color,
              minimumSize: const Size(44, 44),
            ),
            icon: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              transitionBuilder: (child, animation) =>
                  ScaleTransition(scale: animation, child: child),
              child: Icon(
                icon,
                key: ValueKey<IconData>(icon),
                color: color,
                size: 24,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: AppTheme.onOverlay,
              shadows: const [
                Shadow(color: AppTheme.overlayScrim, blurRadius: 3),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
