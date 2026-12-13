import 'package:flutter/material.dart';

import '../models/video_post.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/trending_tile.dart';
import 'remote_posts_screen.dart';
import 'search_screen.dart';

Future<void> showHotspotScreen(
  BuildContext context, {
  required Map<String, dynamic> item,
  required String word,
  List<Map<String, dynamic>> board = const [],
  String boardTitle = '实时热榜',
}) {
  final query = word.trim();
  if (query.isEmpty) return Future<void>.value();
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => HotspotScreen(
        item: item,
        word: query,
        board: board,
        boardTitle: boardTitle,
      ),
    ),
  );
}

/// 热榜词条详情：匿名即可查看热点数据与相关视频，并可在榜单内连续浏览。
class HotspotScreen extends StatefulWidget {
  const HotspotScreen({
    super.key,
    required this.item,
    required this.word,
    this.board = const [],
    this.boardTitle = '实时热榜',
  });

  final Map<String, dynamic> item;
  final String word;
  final List<Map<String, dynamic>> board;
  final String boardTitle;

  @override
  State<HotspotScreen> createState() => _HotspotScreenState();
}

class _HotspotScreenState extends State<HotspotScreen> {
  late final List<Map<String, dynamic>> _entries;
  late int _index;
  late Map<String, dynamic> _item;
  late String _word;

  @override
  void initState() {
    super.initState();
    _entries = [
      for (final entry in widget.board)
        if (trendingWordOf(entry).isNotEmpty) entry,
    ];
    var index = _entries.indexWhere((entry) => identical(entry, widget.item));
    if (index < 0) {
      index = _entries.indexWhere(
        (entry) => trendingWordOf(entry) == widget.word,
      );
    }
    if (index < 0) {
      _entries.insert(0, widget.item);
      index = 0;
    }
    _setIndex(index);
  }

  void _setIndex(int index) {
    _index = index;
    _item = _entries[index];
    final word = trendingWordOf(_item);
    _word = word.isEmpty ? widget.word : word;
  }

  void _step(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= _entries.length) return;
    setState(() => _setIndex(next));
  }

  @override
  Widget build(BuildContext context) {
    final boardTitle = widget.boardTitle;
    return Scaffold(
      appBar: AppBar(
        title: const Text('热点详情'),
        actions: [
          IconButton(
            tooltip: '搜索相关内容',
            onPressed: () => showSearchScreen(context, initialQuery: _word),
            icon: const Icon(Icons.search_rounded),
          ),
        ],
      ),
      body: RemotePostsView(
        key: ValueKey('$boardTitle:$_word'),
        loader: (controller, cursor) =>
            controller.api.fetchHotVideos(_word, cursor: cursor),
        emptyText: '该热点暂时没有返回相关视频',
        icon: Icons.local_fire_department_rounded,
        title: _word,
        header: _HotspotHeader(
          item: _item,
          word: _word,
          boardTitle: boardTitle,
          position: _entries.length > 1 ? _index + 1 : null,
        ),
      ),
      bottomNavigationBar: _entries.length > 1
          ? _BoardPager(
              title: boardTitle,
              index: _index,
              total: _entries.length,
              onPrevious: _index > 0 ? () => _step(-1) : null,
              onNext: _index + 1 < _entries.length ? () => _step(1) : null,
            )
          : null,
    );
  }
}

class _HotspotHeader extends StatelessWidget {
  const _HotspotHeader({
    required this.item,
    required this.word,
    required this.boardTitle,
    this.position,
  });

  final Map<String, dynamic> item;
  final String word;
  final String boardTitle;
  final int? position;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final rank = position ?? _asInt(item['rank']);
    final hot = _asInt(item['hot_value']);
    final views = _asInt(item['view_count']);
    var videos = _asInt(item['video_count']);
    if (videos == 0) videos = _asInt(item['discuss_video_count']);
    final cover = mediaUrl(item['cover']);
    final clock = formatClock((item['active_time'] ?? '').toString());
    final subtitle = [boardTitle, if (clock != null) '更新于 $clock'].join(' · ');
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTheme.radiusXLarge),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.tertiaryContainer, colors.surfaceContainerHigh],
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
                    colors: [colors.tertiary, colors.primary],
                  ),
                ),
                alignment: Alignment.center,
                child: rank > 0
                    ? Text(
                        '$rank',
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(color: colors.onTertiary),
                      )
                    : Icon(
                        Icons.local_fire_department_rounded,
                        color: colors.onTertiary,
                        size: 26,
                      ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      word,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(color: colors.onTertiaryContainer),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onTertiaryContainer.withValues(
                          alpha: .72,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (cover.isNotEmpty) ...[
                const SizedBox(width: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
                  child: SizedBox(
                    width: 58,
                    height: 58,
                    child: PostCover(url: cover),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (hot > 0)
                _Pill(
                  icon: Icons.local_fire_department_outlined,
                  label: '${formatCount(hot)} 热度',
                ),
              if (views > 0)
                _Pill(
                  icon: Icons.visibility_outlined,
                  label: '${formatCount(views)} 次浏览',
                ),
              if (videos > 0)
                _Pill(
                  icon: Icons.play_circle_outline_rounded,
                  label: '${formatCount(videos)} 个相关视频',
                ),
              ActionChip(
                avatar: const Icon(Icons.search_rounded, size: 15),
                label: const Text('搜索相关内容'),
                visualDensity: VisualDensity.compact,
                onPressed: () => showSearchScreen(context, initialQuery: word),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BoardPager extends StatelessWidget {
  const _BoardPager({
    required this.title,
    required this.index,
    required this.total,
    required this.onPrevious,
    required this.onNext,
  });

  final String title;
  final int index;
  final int total;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: colors.outlineVariant)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              TextButton.icon(
                onPressed: onPrevious,
                icon: const Icon(Icons.chevron_left_rounded, size: 20),
                label: const Text('上一条'),
              ),
              Expanded(
                child: Text(
                  '$title · 第 ${index + 1} / $total 条',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ),
              TextButton.icon(
                onPressed: onNext,
                icon: const Icon(Icons.chevron_right_rounded, size: 20),
                label: const Text('下一条'),
              ),
            ],
          ),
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

int _asInt(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}
