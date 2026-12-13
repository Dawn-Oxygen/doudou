import 'package:doudou/widgets/douyin_emoji_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('把文本中的抖音表情名渲染为官方表情图片', (tester) async {
    await tester.pumpWidget(
      _host(
        const DouyinEmojiText(
          text: '你好[看]世界',
          emojis: {'[看]': 'https://example.com/kan.png'},
        ),
      ),
    );

    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('多个表情都会渲染图片', (tester) async {
    await tester.pumpWidget(
      _host(
        const DouyinEmojiText(
          text: '[看][捂脸]',
          emojis: {
            '[看]': 'https://example.com/kan.png',
            '[捂脸]': 'https://example.com/wulian.png',
          },
        ),
      ),
    );

    expect(find.byType(Image), findsNWidgets(2));
  });

  testWidgets('没有表情表或表情名未知时保留原文', (tester) async {
    await tester.pumpWidget(
      _host(const DouyinEmojiText(text: '你好[看]世界', emojis: {})),
    );
    expect(find.text('你好[看]世界'), findsOneWidget);

    await tester.pumpWidget(
      _host(
        const DouyinEmojiText(
          text: '你好[不存在]世界',
          emojis: {'[看]': 'https://example.com/kan.png'},
        ),
      ),
    );
    expect(find.byType(Image), findsNothing);
  });
}
