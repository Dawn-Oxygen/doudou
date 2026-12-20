import 'package:doudou/models/danmaku.dart';
import 'package:doudou/models/im_models.dart';
import 'package:doudou/widgets/douyin_emoji_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('官方表情面板展示表情图片并回调选中的表情文本', (tester) async {
    DouyinEmoji? selected;
    await tester.pumpWidget(
      _host(
        DouyinEmojiPanel(
          emojis: const [
            DouyinEmoji(name: '[捂脸]', url: 'https://example.com/wulian.png'),
            DouyinEmoji(name: '[流泪]', url: 'https://example.com/liulei.png'),
          ],
          error: null,
          onSelected: (emoji) => selected = emoji,
          onRetry: () {},
        ),
      ),
    );

    expect(find.byTooltip('[捂脸]'), findsOneWidget);
    expect(find.byTooltip('[流泪]'), findsOneWidget);

    await tester.tap(find.byTooltip('[捂脸]'));
    expect(selected?.name, '[捂脸]');
  });

  testWidgets('互动表情单独成组，可切换回全部表情', (tester) async {
    DouyinEmoji? selected;
    await tester.pumpWidget(
      _host(
        DouyinEmojiPanel(
          emojis: const [
            DouyinEmoji(name: '[赞]', url: 'https://example.com/zan.png'),
            DouyinEmoji(
              name: '[续火花吧]',
              url: 'https://example.com/xuhuohua.png',
            ),
            DouyinEmoji(name: '[点火]', url: 'https://example.com/dianhuo.png'),
            DouyinEmoji(name: '[贴贴]', url: 'https://example.com/tietie.png'),
            DouyinEmoji(name: '[击掌]', url: 'https://example.com/jizhang.png'),
            DouyinEmoji(name: '[捂脸]', url: 'https://example.com/wulian.png'),
          ],
          error: null,
          onSelected: (emoji) => selected = emoji,
          onRetry: () {},
        ),
      ),
    );

    expect(find.byType(ChoiceChip), findsNWidgets(2));
    expect(find.byType(Tooltip), findsNWidgets(5));
    expect(find.byTooltip('[续火花吧]'), findsOneWidget);
    expect(find.byTooltip('[捂脸]'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, '全部'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('[捂脸]'), findsOneWidget);
    expect(find.byType(Tooltip), findsNWidgets(6));

    await tester.tap(find.widgetWithText(ChoiceChip, '互动'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('[续火花吧]'));
    expect(selected?.name, '[续火花吧]');
  });

  testWidgets('官方表情加载失败时可以重试', (tester) async {
    var retried = false;
    await tester.pumpWidget(
      _host(
        DouyinEmojiPanel(
          emojis: const [],
          error: '官方表情加载失败',
          onSelected: (_) {},
          onRetry: () => retried = true,
        ),
      ),
    );

    expect(find.text('官方表情加载失败'), findsOneWidget);
    await tester.tap(find.text('重新加载'));
    expect(retried, isTrue);
  });

  testWidgets('官方表情未返回时显示加载中', (tester) async {
    await tester.pumpWidget(
      _host(
        DouyinEmojiPanel(
          emojis: const [],
          error: null,
          onSelected: (_) {},
          onRetry: () {},
        ),
      ),
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('动态表情默认成组展示，点按直接回调动态表情', (tester) async {
    DouyinDynamicEmoji? selectedDynamic;
    DouyinEmoji? selectedEmoji;
    const dynamic = DouyinDynamicEmoji(
      displayName: '续火花',
      staticUrl: 'https://example.com/xuhuohua.png',
      animateUrl: 'https://example.com/xuhuohua.webp',
      width: 100,
      height: 100,
      resourceType: 4,
      version: 2,
      bizType: 1,
      lightInteraction: '续火花',
    );
    await tester.pumpWidget(
      _host(
        DouyinEmojiPanel(
          emojis: const [
            DouyinEmoji(name: '[赞]', url: 'https://example.com/zan.png'),
            DouyinEmoji(name: '[捂脸]', url: 'https://example.com/wulian.png'),
          ],
          dynamicEmojis: const [dynamic],
          error: null,
          onSelected: (emoji) => selectedEmoji = emoji,
          onDynamicSelected: (emoji) => selectedDynamic = emoji,
          onRetry: () {},
        ),
      ),
    );

    expect(find.byType(ChoiceChip), findsNWidgets(3));
    expect(find.byTooltip('续火花'), findsOneWidget);
    expect(find.byTooltip('[赞]'), findsNothing);
    expect(find.byTooltip('[捂脸]'), findsNothing);

    await tester.tap(find.byTooltip('续火花'));
    expect(selectedDynamic?.displayName, '续火花');
    expect(selectedEmoji, isNull);

    await tester.tap(find.widgetWithText(ChoiceChip, '全部'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('续火花'), findsOneWidget);
    expect(find.byTooltip('[赞]'), findsOneWidget);
    expect(find.byTooltip('[捂脸]'), findsOneWidget);

    await tester.tap(find.byTooltip('[赞]'));
    expect(selectedEmoji?.name, '[赞]');
  });
}
