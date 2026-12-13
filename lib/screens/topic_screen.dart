import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/topic_info.dart';
import '../models/video_post.dart';
import '../services/douyin_web_api.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'remote_posts_screen.dart';

Future<void> showTopicScreen(
  BuildContext context, {
  required String topicId,
  String fallbackName = '',
}) {
  if (topicId.isEmpty) return Future<void>.value();
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => TopicScreen(topicId: topicId, fallbackName: fallbackName),
    ),
  );
}

/// 话题页：资料匿名可读，作品列表与搜索一样需要登录 Cookie。
class TopicScreen extends StatefulWidget {
  const TopicScreen({super.key, required this.topicId, this.fallbackName = ''});

  final String topicId;
  final String fallbackName;

  @override
  State<TopicScreen> createState() => _TopicScreenState();
}

class _TopicScreenState extends State<TopicScreen> {
  TopicInfo? _topic;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadTopic());
  }

  Future<void> _loadTopic() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final topic = await AppScope.of(context).api.fetchTopic(widget.topicId);
      if (!mounted) return;
      setState(() {
        _topic = topic;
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
        _error = '话题资料加载失败，请检查网络后重试';
        _loading = false;
      });
    }
  }

  String get _title {
    final name = _topic?.name ?? widget.fallbackName;
    return name.isEmpty ? '话题' : '#$name';
  }

  @override
  Widget build(BuildContext context) {
    final topic = _topic;
    return Scaffold(
      appBar: AppBar(
        title: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (topic != null && topic.webUrl.isNotEmpty)
            IconButton(
              tooltip: '在浏览器中打开话题',
              onPressed: () => _openWeb(topic.webUrl),
              icon: const Icon(Icons.open_in_new_rounded),
            ),
        ],
      ),
      body: RemotePostsView(
        loader: (controller, cursor) =>
            controller.api.fetchTopicVideos(widget.topicId, cursor: cursor),
        emptyText: '该话题下暂时没有可展示的作品',
        icon: Icons.tag_rounded,
        title: _title,
        header: _TopicHeader(
          topic: topic,
          fallbackName: widget.fallbackName,
          loading: _loading,
          error: _error,
          onRetry: _loadTopic,
        ),
      ),
    );
  }

  Future<void> _openWeb(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) showAppSnackBar(context, '无法打开浏览器');
  }
}

class _TopicHeader extends StatefulWidget {
  const _TopicHeader({
    required this.topic,
    required this.fallbackName,
    required this.loading,
    required this.error,
    required this.onRetry,
  });

  final TopicInfo? topic;
  final String fallbackName;
  final bool loading;
  final String? error;
  final Future<void> Function() onRetry;

  @override
  State<_TopicHeader> createState() => _TopicHeaderState();
}

class _TopicHeaderState extends State<_TopicHeader> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final topic = widget.topic;
    final name = topic?.name ?? widget.fallbackName;
    final description = topic?.description ?? '';
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTheme.radiusXLarge),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.primaryContainer, colors.surfaceContainerHigh],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [colors.primary, colors.tertiary],
                  ),
                ),
                child: Icon(
                  Icons.tag_rounded,
                  color: colors.onPrimary,
                  size: 26,
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name.isEmpty ? '话题' : '# $name',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(color: colors.onPrimaryContainer),
                    ),
                    const SizedBox(height: AppTheme.spaceXs),
                    Text(
                      widget.loading
                          ? '正在读取话题资料…'
                          : (topic == null ? '话题资料暂不可用' : '抖音话题 · 公开资料'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onPrimaryContainer.withValues(alpha: .7),
                      ),
                    ),
                  ],
                ),
              ),
              if (topic != null && topic.coverUrl.isNotEmpty) ...[
                const SizedBox(width: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                  child: SizedBox(
                    width: 58,
                    height: 58,
                    child: PostCover(url: topic.coverUrl),
                  ),
                ),
              ],
            ],
          ),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              description,
              maxLines: _expanded ? null : 3,
              overflow: _expanded ? null : TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(height: 1.55, color: colors.onSurface),
            ),
            if (description.length > 60)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  style: TextButton.styleFrom(
                    foregroundColor: colors.onPrimaryContainer,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(_expanded ? '收起' : '展开'),
                ),
              ),
          ],
          if (topic != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _Pill(
                  icon: Icons.play_circle_outline_rounded,
                  label: '${formatCount(topic.viewCount)} 次播放',
                ),
                _Pill(
                  icon: Icons.groups_2_outlined,
                  label: '${formatCount(topic.userCount)} 人参与',
                ),
                if (topic.webUrl.isNotEmpty)
                  ActionChip(
                    avatar: const Icon(Icons.open_in_new_rounded, size: 15),
                    label: const Text('抖音话题页'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      final uri = Uri.tryParse(topic.webUrl);
                      if (uri != null) {
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      }
                    },
                  ),
              ],
            ),
          ],
          if (widget.error != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 16,
                  color: colors.error,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.error!,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.error),
                  ),
                ),
                TextButton(onPressed: widget.onRetry, child: const Text('重试')),
              ],
            ),
          ],
        ],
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
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: .62),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: colors.onSurfaceVariant),
          const SizedBox(width: 4),
          Text(label, style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
    );
  }
}
