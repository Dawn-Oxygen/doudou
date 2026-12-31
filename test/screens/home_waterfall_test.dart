import 'dart:convert';

import 'package:doudou/models/app_preferences.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/screens/home_screen.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/widgets/home_waterfall_feed.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoPost _post(int i) => VideoPost(
  id: 'p$i',
  description: '瀑布流作品 $i',
  author: VideoAuthor(id: 'a$i', nickname: '作者$i', avatarUrl: ''),
  coverUrl: '',
  videoUrl: '',
  webUrl: '',
  likeCount: 100 + i,
  commentCount: 0,
  shareCount: 0,
  collectCount: 0,
  duration: const Duration(seconds: 15),
  kind: 'images',
  images: ['https://example.com/$i.jpg'],
  coverWidth: i.isEven ? 1080 : 1920,
  coverHeight: i.isEven ? 1920 : 1080,
);

class _FeedApi extends DouyinWebApi {
  _FeedApi() : super(client: MockClient((_) async => http.Response('{}', 404)));

  int calls = 0;

  @override
  Future<void> warmUp() async {}

  @override
  Future<VideoPage> fetchFeed({int count = 12}) async {
    calls += 1;
    if (calls == 1) {
      return VideoPage(
        items: [for (var i = 0; i < 12; i++) _post(i)],
        cursor: null,
        hasMore: false,
      );
    }
    return VideoPage(
      items: [_post(12), _post(13)],
      cursor: null,
      hasMore: false,
    );
  }
}

void main() {
  testWidgets('首页可切换到双栏瀑布流，卡片分两列排布并持久化', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({});
    final controller = AppController(api: _FeedApi());
    await controller.init();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    Finder verticalFeed() => find.byWidgetPredicate(
      (widget) => widget is PageView && widget.scrollDirection == Axis.vertical,
    );
    expect(verticalFeed(), findsOneWidget);
    expect(find.byType(HomeWaterfallFeed), findsNothing);
    expect(find.byTooltip('切换到双栏瀑布流'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('home_layout_toggle')));
    await tester.pumpAndSettle();

    expect(controller.preferences.homeLayout, HomeLayout.waterfall);
    expect(find.byType(HomeWaterfallFeed), findsOneWidget);
    expect(verticalFeed(), findsNothing);
    expect(find.byTooltip('切换到全屏滑动'), findsOneWidget);

    // 第一张卡片在左列顶部，第二张在右列顶部。
    final first = tester.getRect(
      find.byKey(const ValueKey('waterfall_post_p0')),
    );
    final second = tester.getRect(
      find.byKey(const ValueKey('waterfall_post_p1')),
    );
    expect(second.left, greaterThan(first.left + 100));
    expect(second.top, closeTo(first.top, 1));
    // 首列为竖屏封面（更高），次列为横屏封面（更矮）。
    expect(first.height, greaterThan(second.height));

    final prefs = await SharedPreferences.getInstance();
    final stored = jsonDecode(prefs.getString('app_preferences')!);
    expect(stored['home_layout'], 'waterfall');

    // 再点一次切回全屏滑动。
    await tester.tap(find.byKey(const ValueKey('home_layout_toggle')));
    await tester.pumpAndSettle();
    expect(controller.preferences.homeLayout, HomeLayout.feed);
    expect(verticalFeed(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('瀑布流滚动到底部继续加载更多作品，且不会重复请求', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({
      'app_preferences': jsonEncode(
        const AppPreferences(homeLayout: HomeLayout.waterfall).toJson(),
      ),
    });
    final api = _FeedApi();
    final controller = AppController(api: api);
    await controller.init();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(HomeWaterfallFeed), findsOneWidget);
    expect(controller.posts, hasLength(12));
    final callsBeforeScroll = api.calls;

    await tester.drag(
      find.byKey(const ValueKey('home_waterfall_scroll')),
      const Offset(0, -3000),
    );
    await tester.pumpAndSettle();

    expect(controller.posts.length, greaterThan(12));
    expect(controller.posts.map((post) => post.id), contains('p12'));
    expect(api.calls, greaterThan(callsBeforeScroll));
    // 首次加载 1 次 + 一次到底只触发一轮加载更多（8 轮内去重后提前结束）。
    expect(api.calls, lessThanOrEqualTo(12));
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏与放大字号下瀑布流卡片不溢出', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({
      'app_preferences': jsonEncode(
        const AppPreferences(
          homeLayout: HomeLayout.waterfall,
          textScale: 1.3,
        ).toJson(),
      ),
    });
    final controller = AppController(api: _FeedApi());
    await controller.init();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(HomeWaterfallFeed), findsOneWidget);
    expect(find.byKey(const ValueKey('waterfall_post_p0')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
