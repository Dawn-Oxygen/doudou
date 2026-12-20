import 'package:flutter/material.dart';

import '../models/danmaku.dart';
import '../models/im_models.dart';
import '../theme/app_theme.dart';

/// 抖音官方表情选择面板。
///
/// 表情来自 `emoji/list`，名称本身就是可直接插入评论的 `[表情名]` 文本；
/// 有互动表情时会多出「互动 / 全部」分组，默认展示互动表情。
/// 私信场景还会传入 [dynamicEmojis]（续火花、比心等动态表情），点按后直接发送。
class DouyinEmojiPanel extends StatefulWidget {
  const DouyinEmojiPanel({
    super.key,
    required this.emojis,
    required this.error,
    required this.onSelected,
    required this.onRetry,
    this.dynamicEmojis = const [],
    this.onDynamicSelected,
    this.height = 216,
  });

  final List<DouyinEmoji> emojis;
  final String? error;
  final ValueChanged<DouyinEmoji> onSelected;
  final VoidCallback onRetry;

  /// 私信互动/动态表情；评论面板不传，保持纯表情文本插入。
  final List<DouyinDynamicEmoji> dynamicEmojis;
  final ValueChanged<DouyinDynamicEmoji>? onDynamicSelected;
  final double height;

  @override
  State<DouyinEmojiPanel> createState() => _DouyinEmojiPanelState();
}

enum _EmojiGroup { dynamic, interactive, all }

class _GridEntry {
  const _GridEntry({
    required this.label,
    required this.url,
    required this.onTap,
  });

  final String label;
  final String url;
  final VoidCallback onTap;
}

class _DouyinEmojiPanelState extends State<DouyinEmojiPanel> {
  /// null 表示跟随数据：有动态/互动表情时优先展示。
  _EmojiGroup? _group;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      height: widget.height,
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppTheme.radiusLarge),
      ),
      child: _buildBody(context, colors),
    );
  }

  Widget _buildBody(BuildContext context, ColorScheme colors) {
    if (widget.emojis.isEmpty && widget.dynamicEmojis.isEmpty) {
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
    final dynamicEntries = <_GridEntry>[
      if (widget.onDynamicSelected != null)
        for (final emoji in widget.dynamicEmojis)
          _GridEntry(
            label: emoji.displayName,
            url: emoji.previewUrl,
            onTap: () => widget.onDynamicSelected!(emoji),
          ),
    ];
    final specials = widget.emojis
        .where((emoji) => emoji.isSpecial)
        .toList(growable: false);
    final group = _group ??
        (dynamicEntries.isNotEmpty
            ? _EmojiGroup.dynamic
            : specials.isNotEmpty
            ? _EmojiGroup.interactive
            : _EmojiGroup.all);
    final items = switch (group) {
      _EmojiGroup.dynamic when dynamicEntries.isNotEmpty => dynamicEntries,
      _EmojiGroup.interactive when specials.isNotEmpty => [
        for (final emoji in specials)
          _GridEntry(
            label: emoji.name,
            url: emoji.url,
            onTap: () => widget.onSelected(emoji),
          ),
      ],
      _ => [
        ...dynamicEntries,
        for (final emoji in widget.emojis)
          _GridEntry(
            label: emoji.name,
            url: emoji.url,
            onTap: () => widget.onSelected(emoji),
          ),
      ],
    };
    final showDynamicChip = dynamicEntries.isNotEmpty;
    final showInteractiveChip = specials.isNotEmpty;
    final showChips = showDynamicChip || showInteractiveChip;
    final largeGrid =
        group != _EmojiGroup.all && (showDynamicChip || showInteractiveChip);
    return Column(
      children: [
        if (showChips)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
            child: Row(
              children: [
                if (showDynamicChip)
                  _GroupChip(
                    label: '动态',
                    selected: group == _EmojiGroup.dynamic,
                    onSelected: () =>
                        setState(() => _group = _EmojiGroup.dynamic),
                  ),
                if (showDynamicChip && showInteractiveChip)
                  const SizedBox(width: 6),
                if (showInteractiveChip)
                  _GroupChip(
                    label: '互动',
                    selected: group == _EmojiGroup.interactive,
                    onSelected: () =>
                        setState(() => _group = _EmojiGroup.interactive),
                  ),
                const SizedBox(width: 6),
                _GroupChip(
                  label: '全部',
                  selected: group == _EmojiGroup.all,
                  onSelected: () => setState(() => _group = _EmojiGroup.all),
                ),
              ],
            ),
          ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(8),
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: largeGrid ? 52 : 46,
              mainAxisSpacing: 2,
              crossAxisSpacing: 2,
            ),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final entry = items[index];
              return Tooltip(
                message: entry.label,
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  onTap: entry.onTap,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Image.network(
                      entry.url,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => FittedBox(
                        child: Text(
                          entry.label,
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
