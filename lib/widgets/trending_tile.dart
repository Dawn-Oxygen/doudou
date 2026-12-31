import 'package:flutter/material.dart';

import '../models/video_post.dart';
import '../theme/app_theme.dart';

String trendingWordOf(Map<String, dynamic> item) {
  return [item['word'], item['title'], item['sentence'], item['name']]
      .map((value) => value?.toString().trim() ?? '')
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
}

class TrendingTile extends StatelessWidget {
  const TrendingTile({
    super.key,
    required this.item,
    required this.index,
    required this.onTap,
  });

  final Map<String, dynamic> item;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hot = _asInt(item['hot_value']);
    var videos = _asInt(item['video_count']);
    if (videos == 0) videos = _asInt(item['discuss_video_count']);
    final cover = mediaUrl(item['cover']);
    final labelUrl = (item['label_url'] ?? '').toString();
    final word = trendingWordOf(item);
    final title = word.isEmpty ? '抖音热点' : word;
    final meta = [
      if (hot > 0) '${formatCount(hot)} 热度',
      if (videos > 0) '$videos 个视频',
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: index < 3
                    ? [colors.primary, colors.tertiary, colors.secondary][index]
                    : AppTheme.transparent,
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              ),
              child: Text(
                '${index + 1}',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: index < 3
                      ? [
                          colors.onPrimary,
                          colors.onTertiary,
                          colors.onSecondary,
                        ][index]
                      : colors.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              child: SizedBox(
                width: 44,
                height: 44,
                child: cover.isEmpty
                    ? Container(
                        color: colors.surfaceContainerHighest,
                        child: Icon(
                          Icons.tag_rounded,
                          size: 20,
                          color: colors.onSurfaceVariant,
                        ),
                      )
                    : Image.network(
                        cover,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          color: colors.surfaceContainerHighest,
                          child: Icon(
                            Icons.tag_rounded,
                            size: 20,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(height: 1.35),
                        ),
                      ),
                      if (labelUrl.isNotEmpty) ...[
                        const SizedBox(width: 5),
                        Image.network(
                          labelUrl,
                          height: 16,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                      ],
                    ],
                  ),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      meta,
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: colors.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

int _asInt(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}
