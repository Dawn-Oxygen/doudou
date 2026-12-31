import 'package:doudou/models/im_models.dart';
import 'package:doudou/screens/messages_screen.dart';
import 'package:doudou/services/douyin_im_api.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CountingIm extends DouyinImApi {
  _CountingIm()
    : super(
        DouyinWebApi(client: MockClient((_) async => http.Response('{}', 404))),
      );

  int loads = 0;

  @override
  Future<List<ImConversation>> loadConversations({int maxPages = 8}) async {
    loads++;
    return const [];
  }
}

class _NoticeApi extends DouyinWebApi {
  _NoticeApi()
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  final calls = <(int, bool)>[];
  int unread = 3;

  @override
  Future<List<DouyinNotice>> fetchNotices({
    int group = 700,
    bool markRead = false,
  }) async {
    calls.add((group, markRead));
    if (markRead) unread = 0;
    return [
      DouyinNotice(
        id: 'n-$group',
        title: '小明 赞了你的评论',
        content: '分组 $group',
        type: 41,
        secUid: 'sec-1',
        actorName: '小明',
        awemeId: 'aweme-1',
      ),
    ];
  }

  @override
  Future<int> fetchNoticeUnreadCount() async => unread;
}

void main() {
  testWidgets('通知页签展示未读角标，进入时标记已读并支持分组筛选', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final api = _NoticeApi();
    final controller = AppController(api: api, im: _CountingIm());
    addTearDown(controller.dispose);
    await controller.init();

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(home: MessagesScreen()),
      ),
    );
    await tester.pumpAndSettle();

    controller.setNavigationIndex(1);
    await tester.pumpAndSettle();
    // 私信页签加载时预取未读数，「通知」页签显示 3 的角标。
    expect(controller.unreadNotices, 3);
    expect(find.text('通知'), findsOneWidget);

    // 切到「通知」页签：自动读取未读并以 is_mark_read=1 标记已读。
    await tester.tap(find.text('通知'));
    await tester.pumpAndSettle();
    expect(api.calls, contains((700, true)));
    expect(controller.unreadNotices, 0);
    expect(find.text('小明 赞了你的评论'), findsOneWidget);

    // 切换到「评论」分组重新拉取。
    await tester.tap(find.byKey(const ValueKey('notice_group_2')));
    await tester.pumpAndSettle();
    expect(api.calls.last, (2, false));
    expect(find.text('分组 2'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('切换到消息页会强制刷新私信会话', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final im = _CountingIm();
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: im,
    );
    addTearDown(controller.dispose);
    await controller.init();

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(home: MessagesScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(im.loads, 0, reason: '未进入消息页时不应预加载会话');

    controller.setNavigationIndex(1);
    await tester.pumpAndSettle();
    expect(im.loads, 1);

    controller.setNavigationIndex(0);
    await tester.pumpAndSettle();
    controller.setNavigationIndex(1);
    await tester.pumpAndSettle();
    expect(im.loads, 2, reason: '再次进入消息页需要拉取最新会话');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
