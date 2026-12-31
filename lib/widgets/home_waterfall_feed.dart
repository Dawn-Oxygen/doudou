import 'package:flutter/material.dart';

import '../models/video_post.dart';
import '../state/app_controller.dart';
import 'post_grid.dart';

/// 首页双栏瀑布流：两列独立排布，按封面宽高比估算卡片高度并保持左右均衡。
class HomeWaterfallFeed extends StatefulWidget {
  const HomeWaterfallFeed({
    super.key,
    required this.posts,
    required this.onRefresh,
    required this.onOpen,
    this.onLoadMore,
  });

  final List<VideoPost> posts;
  final Future<void> Function() onRefresh;
  final ValueChanged<int> onOpen;

  /// 滚动接近底部时触发加载更多；由调用方决定是否真正请求。
  final VoidCallback? onLoadMore;

  @override
  State<HomeWaterfallFeed> createState() => _HomeWaterfallFeedState();
}

class _HomeWaterfallFeedState extends State<HomeWaterfallFeed> {
  static const _padding = 12.0;
  static const _gap = 10.0;

  /// 滚到底部触发一次加载更多后解除，滚回上方再重新武装，避免连续重复请求。
  bool _loadMoreArmed = true;

  static double _textHeight(TextScaler scaler, bool showDetails) {
    final desc = scaler.scale(12) * 1.42 * 2;
    final details = showDetails
        ? 6 + (scaler.scale(11) * 1.6 < 16 ? 16.0 : scaler.scale(11) * 1.6)
        : 0.0;
    return 8 + desc + details + 2;
  }

  static List<List<_WaterfallEntry>> _distribute(
    List<VideoPost> posts,
    double columnWidth,
    TextScaler scaler,
    bool showDetails,
  ) {
    final columns = <List<_WaterfallEntry>>[[], []];
    final heights = <double>[0, 0];
    final textHeight = _textHeight(scaler, showDetails);
    for (var i = 0; i < posts.length; i++) {
      final post = posts[i];
      final height = columnWidth / post.coverAspectRatio + textHeight;
      final target = heights[0] <= heights[1] ? 0 : 1;
      columns[target].add(
        _WaterfallEntry(index: i, post: post, height: height),
      );
      heights[target] += height + _gap;
    }
    return columns;
  }

  bool _handleScroll(ScrollNotification notification) {
    final metrics = notification.metrics;
    if (metrics.axis != Axis.vertical) return false;
    if (metrics.extentAfter > 700) {
      _loadMoreArmed = true;
      return false;
    }
    if (_loadMoreArmed && metrics.extentAfter < 480) {
      _loadMoreArmed = false;
      widget.onLoadMore?.call();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final preferences = AppScope.of(context).preferences;
    final scaler = MediaQuery.textScalerOf(context);
    final showDetails = preferences.showPostDetails;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columnWidth = (constraints.maxWidth - _padding * 2 - _gap) / 2;
        final columns = _distribute(
          widget.posts,
          columnWidth,
          scaler,
          showDetails,
        );
        return RefreshIndicator(
          onRefresh: widget.onRefresh,
          child: NotificationListener<ScrollNotification>(
            onNotification: _handleScroll,
            child: SingleChildScrollView(
              key: const ValueKey('home_waterfall_scroll'),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(_padding, 6, _padding, 24),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _buildColumn(columns[0])),
                  const SizedBox(width: _gap),
                  Expanded(child: _buildColumn(columns[1])),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildColumn(List<_WaterfallEntry> entries) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry in entries)
          Padding(
            padding: const EdgeInsets.only(bottom: _gap),
            child: SizedBox(
              height: entry.height,
              child: PostGridCard(
                key: ValueKey('waterfall_post_${entry.post.id}'),
                post: entry.post,
                onTap: () => widget.onOpen(entry.index),
              ),
            ),
          ),
      ],
    );
  }
}

class _WaterfallEntry {
  const _WaterfallEntry({
    required this.index,
    required this.post,
    required this.height,
  });

  final int index;
  final VideoPost post;
  final double height;
}
