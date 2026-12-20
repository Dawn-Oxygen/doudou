import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

import '../models/danmaku.dart';

/// 视频弹幕浮层。
///
/// 只负责显示：调用方按播放进度传入 [positionMs]，这里把
/// `offsetTime` 落在 `[positionMs - trailMs, positionMs]` 区间内的弹幕
/// 滚动显示出来。弹幕轨道分 4 行，按 id 取模分配，避免相互遮挡。
class DanmakuOverlay extends StatefulWidget {
  const DanmakuOverlay({
    super.key,
    required this.items,
    required this.positionMs,
    this.enabled = true,
    this.opacity = 0.92,
    this.fontSize = 15,
  });

  final List<Danmaku> items;
  final int positionMs;
  final bool enabled;
  final double opacity;
  final double fontSize;

  /// 一条弹幕从出现到完全滚出屏幕的时长。
  static const _lifetime = Duration(milliseconds: 5200);

  /// 只显示最近这段时间内出现的弹幕，避免拖动进度条后一次性涌出。
  static const _windowMs = 5200;

  static const _lanes = 4;

  @override
  State<DanmakuOverlay> createState() => _DanmakuOverlayState();
}

class _DanmakuOverlayState extends State<DanmakuOverlay> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  /// 弹幕在屏幕上的横向进度：0 = 刚进入右边缘，1 = 完全滚出左边缘。
  double _progress(Danmaku item) {
    final elapsed = widget.positionMs - item.offsetTime;
    if (elapsed < 0) return -1;
    final value = elapsed / DanmakuOverlay._lifetime.inMilliseconds;
    return value > 1 ? -1 : value;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || widget.items.isEmpty) {
      return const SizedBox.shrink();
    }
    final now = widget.positionMs;
    final visible = <Danmaku>[];
    for (final item in widget.items) {
      final age = now - item.offsetTime;
      if (age < 0 || age > DanmakuOverlay._windowMs) continue;
      visible.add(item);
    }
    if (visible.isEmpty) return const SizedBox.shrink();

    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          // 弹幕宽度按字数估算，保证滚动距离与实际文字长度匹配。
          final laneHeight = widget.fontSize * 1.9;
          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              for (final item in visible)
                if (_progress(item) >= 0) _buildItem(item, width, laneHeight),
            ],
          );
        },
      ),
    );
  }

  Widget _buildItem(Danmaku item, double width, double laneHeight) {
    final progress = _progress(item);
    final lane = item.id.hashCode.abs() % DanmakuOverlay._lanes;
    // 估算文字宽度，让同一条弹幕从右边缘完整滑到左边缘外。
    final textWidth = item.text.length * widget.fontSize * 1.05;
    final travel = width + textWidth;
    final left = width - progress * travel;

    return Positioned(
      left: left,
      top: 24 + lane * laneHeight,
      child: Opacity(
        opacity: widget.opacity,
        child: Text(
          item.text,
          maxLines: 1,
          overflow: TextOverflow.visible,
          softWrap: false,
          style: TextStyle(
            color: AppTheme.onOverlay,
            fontSize: widget.fontSize,
            fontWeight: FontWeight.w500,
            height: 1.2,
            shadows: const [
              Shadow(color: AppTheme.overlayScrimStrong, blurRadius: 3),
              Shadow(color: AppTheme.overlayScrim, blurRadius: 6),
            ],
          ),
        ),
      ),
    );
  }
}
