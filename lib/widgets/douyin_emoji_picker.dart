import 'package:flutter/material.dart';

import '../models/danmaku.dart';

/// 抖音官方表情选择面板。
///
/// 表情来自 `emoji/list`，名称本身就是可直接插入评论的 `[表情名]` 文本；
/// 有互动表情时会多出「互动 / 全部」分组，默认展示互动表情。
class DouyinEmojiPanel extends StatefulWidget {
  const DouyinEmojiPanel({
    super.key,
    required this.emojis,
    required this.error,
    required this.onSelected,
    required this.onRetry,
    this.height = 216,
  });

  final List<DouyinEmoji> emojis;
  final String? error;
  final ValueChanged<DouyinEmoji> onSelected;
  final VoidCallback onRetry;
  final double height;

  @override
  State<DouyinEmojiPanel> createState() => _DouyinEmojiPanelState();
}

class _DouyinEmojiPanelState extends State<DouyinEmojiPanel> {
  /// null 表示跟随数据：有互动表情时默认展示互动分组。
  bool? _interactiveOnly;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      height: widget.height,
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: _buildBody(context, colors),
    );
  }

  Widget _buildBody(BuildContext context, ColorScheme colors) {
    if (widget.emojis.isEmpty) {
      if (widget.error == null) {
        return const Center(child: CircularProgressIndicator());
      }
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.error!,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 2),
            TextButton.icon(
              onPressed: widget.onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重新加载'),
            ),
          ],
        ),
      );
    }
    final specials = widget.emojis
        .where((emoji) => emoji.isSpecial)
        .toList(growable: false);
    final interactiveOnly = _interactiveOnly ?? specials.isNotEmpty;
    final items = interactiveOnly && specials.isNotEmpty
        ? specials
        : widget.emojis;
    return Column(
      children: [
        if (specials.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
            child: Row(
              children: [
                _GroupChip(
                  label: '互动',
                  selected: interactiveOnly,
                  onSelected: () => setState(() => _interactiveOnly = true),
                ),
                const SizedBox(width: 6),
                _GroupChip(
                  label: '全部',
                  selected: !interactiveOnly,
                  onSelected: () => setState(() => _interactiveOnly = false),
                ),
              ],
            ),
          ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(8),
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: interactiveOnly && specials.isNotEmpty
                  ? 52
                  : 46,
              mainAxisSpacing: 2,
              crossAxisSpacing: 2,
            ),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final emoji = items[index];
              return Tooltip(
                message: emoji.name,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => widget.onSelected(emoji),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Image.network(
                      emoji.url,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => FittedBox(
                        child: Text(
                          emoji.name,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 表情分组切换按钮。
class _GroupChip extends StatelessWidget {
  const _GroupChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      labelStyle: Theme.of(context).textTheme.labelMedium,
      onSelected: (_) => onSelected(),
    );
  }
}
