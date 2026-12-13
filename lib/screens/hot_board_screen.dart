import 'package:flutter/material.dart';

import '../models/video_post.dart';
import '../services/douyin_web_api.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/trending_tile.dart';
import '../widgets/ui_kit.dart';
import 'hotspot_screen.dart';
import 'search_screen.dart';

Future<void> showHotBoardScreen(BuildContext context, {bool rising = false}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => HotBoardScreen(initialRising: rising),
    ),
  );
}

/// 完整热榜：匿名可读，词条点入后查看公开的相关视频。
class HotBoardScreen extends StatefulWidget {
  const HotBoardScreen({super.key, this.initialRising = false});

  final bool initialRising;

  @override
  State<HotBoardScreen> createState() => _HotBoardScreenState();
}

enum _BoardTab { hot, rising }

class _HotBoardScreenState extends State<HotBoardScreen> {
  String? _error;
  bool _loading = false;
  _BoardTab _tab = _BoardTab.hot;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialRising ? _BoardTab.rising : _BoardTab.hot;
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool force = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await AppScope.of(context).loadTrending(force: force);
    } on DouyinApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '热榜暂时无法加载，请检查网络');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openHotspot(
    Map<String, dynamic> item,
    List<Map<String, dynamic>> board,
  ) {
    final word = trendingWordOf(item);
    if (word.isEmpty) return;
    showHotspotScreen(
      context,
      item: item,
      word: word,
      board: board,
      boardTitle: _tab == _BoardTab.rising ? '实时上升热点' : '实时热榜',
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final hotItems = controller.trending;
    final risingItems = controller.risingTrending;
    final items = _tab == _BoardTab.hot ? hotItems : risingItems;
    final loading =
        _loading ||
        (controller.loadingTrending && hotItems.isEmpty && risingItems.isEmpty);
    return Scaffold(
      appBar: AppBar(
        title: const Text('抖音热榜'),
        actions: [
          IconButton(
            onPressed: () => showSearchScreen(context),
            icon: const Icon(Icons.search_rounded),
            tooltip: '搜索相关内容',
          ),
          IconButton(
            onPressed: _loading ? null : () => _load(force: true),
            icon: const Icon(Icons.refresh_rounded),
            tooltip: '刷新热榜',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _load(force: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            if (items.isNotEmpty)
              _BoardHeader(items: items, rising: _tab == _BoardTab.rising),
            if (hotItems.isNotEmpty || risingItems.isNotEmpty) ...[
              const SizedBox(height: 14),
              Center(
                child: SegmentedButton<_BoardTab>(
                  segments: [
                    ButtonSegment(
                      value: _BoardTab.hot,
                      label: Text('热榜 ${hotItems.length}'),
                    ),
                    ButtonSegment(
                      value: _BoardTab.rising,
                      label: Text('上升热点 ${risingItems.length}'),
                    ),
                  ],
                  selected: {_tab},
                  showSelectedIcon: false,
                  onSelectionChanged: (selection) =>
                      setState(() => _tab = selection.first),
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            if (_error != null)
              _ErrorBanner(
                message: _error!,
                retryable: !_loading,
                onRetry: () => _load(force: true),
              ),
            if (loading && items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 56),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (items.isEmpty && _error == null)
              EmptyState(
                icon: Icons.local_fire_department_outlined,
                title: _tab == _BoardTab.hot ? '热榜暂时没有数据' : '暂时没有上升热点',
                message: '下拉刷新试试',
                compact: true,
              )
            else if (items.isNotEmpty) ...[
              if (_error != null) const SizedBox(height: 10),
              SurfaceCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (var index = 0; index < items.length; index++)
                      TrendingTile(
                        item: items[index],
                        index: index,
                        onTap: () => _openHotspot(items[index], items),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BoardHeader extends StatelessWidget {
  const _BoardHeader({required this.items, this.rising = false});

  final List<Map<String, dynamic>> items;
  final bool rising;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final first = items.first;
    final rawDesc = (first['trending_desc'] ?? '').toString().trim();
    final desc = rising ? (rawDesc.isEmpty ? '实时上升热点' : rawDesc) : '实时热榜';
    final clock = formatClock((first['active_time'] ?? '').toString());
    final subtitle = [desc, if (clock != null) '更新于 $clock'].join(' · ');
    return Container(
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
                child: Icon(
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
                      '抖音热榜',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(color: colors.onTertiaryContainer),
                    ),
                    const SizedBox(height: 3),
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
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: colors.surface.withValues(alpha: .62),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${items.length} 条',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            rising ? '公开数据 · 点击词条查看相关视频' : '公开热榜 · 点击词条查看相关视频',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colors.onTertiaryContainer.withValues(alpha: .72),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({
    required this.message,
    required this.retryable,
    required this.onRetry,
  });

  final String message;
  final bool retryable;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            TextButton(
              onPressed: retryable ? onRetry : null,
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}
