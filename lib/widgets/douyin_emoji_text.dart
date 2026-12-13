import 'package:flutter/material.dart';

/// 把抖音 `[表情名]` 文本渲染成官方表情图片。
///
/// 私信和评论使用同一套表情名；找不到对应图片时保留原文本。
class DouyinEmojiText extends StatelessWidget {
  const DouyinEmojiText({
    super.key,
    required this.text,
    required this.emojis,
    this.style,
    this.emojiSize = 22,
    this.maxLines,
    this.textAlign,
  });

  final String text;
  final Map<String, String> emojis;
  final TextStyle? style;
  final double emojiSize;
  final int? maxLines;
  final TextAlign? textAlign;

  static final _pattern = RegExp(r'\[[^\[\]]{1,12}\]');

  @override
  Widget build(BuildContext context) {
    final matches = _pattern.allMatches(text).toList(growable: false);
    if (matches.isEmpty || emojis.isEmpty) {
      return Text(text, style: style, maxLines: maxLines, textAlign: textAlign);
    }
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in matches) {
      final name = match.group(0)!;
      final url = emojis[name];
      if (url == null) continue;
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1),
            child: Image.network(
              url,
              width: emojiSize,
              height: emojiSize,
              errorBuilder: (_, _, _) => Text(name, style: style),
            ),
          ),
        ),
      );
      cursor = match.end;
    }
    if (cursor == 0) {
      return Text(text, style: style, maxLines: maxLines, textAlign: textAlign);
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return Text.rich(
      TextSpan(style: style, children: spans),
      maxLines: maxLines,
      textAlign: textAlign,
    );
  }
}
