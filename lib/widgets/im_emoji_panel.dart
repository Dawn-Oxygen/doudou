import 'package:flutter/material.dart';

import '../models/danmaku.dart';
import '../models/im_models.dart';
import '../theme/app_theme.dart';

/// 私信表情面板的四个分组，对应抖音私信面板底部标签栏。
enum ImEmojiTab { interactive, emoji, favorites, gif }

extension ImEmojiTabLabel on ImEmojiTab {
  String get label => switch (this) {
    ImEmojiTab.interactive => '互动表情',
    ImEmojiTab.emoji => '表情',
    ImEmojiTab.favorites => '收藏表情',
    ImEmojiTab.gif => 'GIF',
  };
}

/// 私信表情面板（Material 3）。
///
/// 布局对齐抖音：上方内容区 + 底部四个图标标签（互动表情 / 表情 / 收藏 / GIF）。
/// 互动表情点击直接发送动态表情；普通表情插入输入框；收藏与 GIF 以图片格展示。
class ImEmojiPanel extends StatelessWidget {
  const ImEmojiPanel({
    super.key,
    required this.tab,
    required this.onTabChanged,
    required this.interactive,
    required this.emojis,
    required this.favorites,
    required this.gifs,
    required this.onInteractiveSelected,
    required this.onEmojiSelected,
    required this.onFavoriteSelected,
    required this.onGifSelected,
    required this.onRetryEmojis,
    required this.onRetryFavorites,
    required this.onRetryGifs,
    this.emojisLoading = false,
    this.emojisError,
    this.favoritesLoading = false,
    this.favoritesError,
    this.gifsLoading = false,
    this.gifsError,
    this.height = 300,
  });

  final ImEmojiTab tab;
  final ValueChanged<ImEmojiTab> onTabChanged;
  final List<DouyinDynamicEmoji> interactive;
  final List<DouyinEmoji> emojis;
  final List<DouyinSticker> favorites;
  final List<DouyinSticker> gifs;
  final ValueChanged<DouyinDynamicEmoji> onInteractiveSelected;
  final ValueChanged<DouyinEmoji> onEmojiSelected;
  final ValueChanged<DouyinSticker> onFavoriteSelected;
  final ValueChanged<DouyinSticker> onGifSelected;
  final VoidCallback onRetryEmojis;
  final VoidCallback onRetryFavorites;
  final VoidCallback onRetryGifs;
  final bool emojisLoading;
  final String? emojisError;
  final bool favoritesLoading;
  final String? favoritesError;
  final bool gifsLoading;
  final String? gifsError;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppTheme.radiusLarge),
        ),
      ),
      child: Column(
        children: [
          Expanded(child: _buildContent(context)),
          _EmojiTabBar(tab: tab, onChanged: onTabChanged),
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    switch (tab) {
      case ImEmojiTab.interactive:
        if (interactive.isEmpty) {
          return _PanelState(
            loading: emojisLoading,
            error: emojisError,
            emptyIcon: Icons.emoji_emotions_outlined,
            emptyText: '暂时没有互动表情',
            onRetry: onRetryEmojis,
          );
        }
        return _InteractiveGrid(
          items: interactive,
          onSelected: onInteractiveSelected,
        );
      case ImEmojiTab.emoji:
        if (emojis.isEmpty) {
          return _PanelState(
            loading: emojisLoading,
            error: emojisError,
            emptyIcon: Icons.mood_outlined,
            emptyText: '暂时没有表情',
            onRetry: onRetryEmojis,
          );
        }
        return _EmojiGrid(items: emojis, onSelected: onEmojiSelected);
      case ImEmojiTab.favorites:
        if (favorites.isEmpty) {
          return _PanelState(
            loading: favoritesLoading,
            error: favoritesError,
            emptyIcon: Icons.favorite_border_rounded,
            emptyText: '还没有收藏的表情',
            onRetry: onRetryFavorites,
          );
        }
        return _StickerGrid(
          items: favorites,
          kind: DouyinStickerKind.favorite,
          onSelected: onFavoriteSelected,
        );
      case ImEmojiTab.gif:
        if (gifs.isEmpty) {
          return _PanelState(
            loading: gifsLoading,
            error: gifsError,
            emptyIcon: Icons.gif_box_outlined,
            emptyText: '暂时没有热门 GIF',
            onRetry: onRetryGifs,
          );
        }
        return _StickerGrid(
          items: gifs,
          kind: DouyinStickerKind.gif,
          onSelected: onGifSelected,
        );
    }
  }
}

class _InteractiveGrid extends StatelessWidget {
  const _InteractiveGrid({required this.items, required this.onSelected});

  final List<DouyinDynamicEmoji> items;
  final ValueChanged<DouyinDynamicEmoji> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 5,
        mainAxisSpacing: 8,
        crossAxisSpacing: 4,
        childAspectRatio: .82,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return Tooltip(
          message: item.displayName,
          child: InkWell(
            key: ValueKey('im_emoji_interactive_$index'),
            borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
            onTap: () => onSelected(item),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              child: Column(
                children: [
                  Expanded(
                    child: Image.network(
                      item.previewUrl,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => Icon(
                        Icons.emoji_emotions_outlined,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _EmojiGrid extends StatelessWidget {
  const _EmojiGrid({required this.items, required this.onSelected});

  final List<DouyinEmoji> items;
  final ValueChanged<DouyinEmoji> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 8,
        mainAxisSpacing: 2,
        crossAxisSpacing: 2,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final emoji = items[index];
        return Tooltip(
          message: emoji.name,
          child: InkWell(
            key: ValueKey('im_emoji_$index'),
            borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
            onTap: () => onSelected(emoji),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Image.network(
                emoji.url,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => FittedBox(
                  child: Text(
                    emoji.name,
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StickerGrid extends StatelessWidget {
  const _StickerGrid({
    required this.items,
    required this.kind,
    required this.onSelected,
  });

  final List<DouyinSticker> items;
  final DouyinStickerKind kind;
  final ValueChanged<DouyinSticker> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final sticker = items[index];
        return Tooltip(
          message: sticker.name,
          child: Material(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('im_sticker_${kind.name}_$index'),
              onTap: () => onSelected(sticker),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Image.network(
                  sticker.previewUrl,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => Icon(
                    Icons.broken_image_outlined,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PanelState extends StatelessWidget {
  const _PanelState({
    required this.loading,
    required this.error,
    required this.emptyIcon,
    required this.emptyText,
    required this.onRetry,
  });

  final bool loading;
  final String? error;
  final IconData emptyIcon;
  final String emptyText;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (loading) return const Center(child: CircularProgressIndicator());
    if (error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              error!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            TextButton(onPressed: onRetry, child: const Text('重新加载')),
          ],
        ),
      );
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(emptyIcon, size: 28, color: colors.onSurfaceVariant),
          const SizedBox(height: 6),
          Text(
            emptyText,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmojiTabBar extends StatelessWidget {
  const _EmojiTabBar({required this.tab, required this.onChanged});

  final ImEmojiTab tab;
  final ValueChanged<ImEmojiTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: colors.outlineVariant.withValues(alpha: .6),
            width: .5,
          ),
        ),
      ),
      child: SizedBox(
        height: 54,
        child: Row(
          children: [
            for (final item in ImEmojiTab.values)
              Expanded(
                child: _TabIconButton(
                  tab: item,
                  selected: tab == item,
                  onTap: () => onChanged(item),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TabIconButton extends StatelessWidget {
  const _TabIconButton({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  final ImEmojiTab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = selected
        ? colors.onSecondaryContainer
        : colors.onSurfaceVariant;
    return Tooltip(
      message: tab.label,
      child: InkWell(
        key: ValueKey('im_emoji_tab_${tab.name}'),
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        onTap: onTap,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            width: 56,
            height: 34,
            decoration: BoxDecoration(
              color: selected ? colors.secondaryContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(AppTheme.radiusPill),
            ),
            child: Center(child: _buildIcon(color)),
          ),
        ),
      ),
    );
  }

  Widget _buildIcon(Color color) {
    switch (tab) {
      case ImEmojiTab.interactive:
        // 两个错位的小表情，对应「互动表情」叠放图标。
        return SizedBox(
          width: 24,
          height: 22,
          child: Stack(
            children: [
              Positioned(
                left: 1,
                top: 1,
                child: Icon(Icons.mood_rounded, size: 15, color: color),
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: Icon(Icons.mood_rounded, size: 15, color: color),
              ),
            ],
          ),
        );
      case ImEmojiTab.emoji:
        return Icon(
          Icons.sentiment_satisfied_alt_rounded,
          size: 22,
          color: color,
        );
      case ImEmojiTab.favorites:
        return Icon(Icons.favorite_border_rounded, size: 22, color: color);
      case ImEmojiTab.gif:
        return Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: color, width: 1.6),
          ),
          child: Text(
            'GIF',
            style: TextStyle(
              fontSize: 6.5,
              height: 1,
              fontWeight: FontWeight.w800,
              color: color,
              letterSpacing: -.2,
            ),
          ),
        );
    }
  }
}
