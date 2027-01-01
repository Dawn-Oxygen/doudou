import 'package:doudou/models/danmaku.dart';
import 'package:doudou/models/im_models.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/screens/messages_screen.dart';
import 'package:doudou/screens/video_feed_screen.dart';
import 'package:doudou/services/douyin_im_api.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/widgets/comments_sheet.dart';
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
  _NoticeApi({this.noticeType = 41})
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  final int noticeType;
  final calls = <(int, bool, int)>[];
  int unread = 3;

  @override
  Future<NoticePage> fetchNoticesPage({
    int group = 700,
    bool markRead = false,
    int maxTime = 0,
  }) async {
    calls.add((group, markRead, maxTime));
    if (maxTime == 0 && markRead) unread = 0;
    if (maxTime == 0) {
      return NoticePage(
        items: [
          DouyinNotice(
            id: 'n-$group',
            title: switch (noticeType) {
              31 => '小明 评论了你的作品',
              45 => '小明 在评论中提到了你',
              _ => '小明 赞了你的评论',
            },
            content: '分组 $group',
            type: noticeType,
            secUid: 'sec-1',
            actorName: '小明',
            awemeId: 'aweme-1',
          ),
        ],
        maxTime: 100,
        hasMore: true,
      );
    }
    return NoticePage(
      items: [
        DouyinNotice(
          id: 'n-$group-old',
          title: '更早的通知',
          content: '第二页',
          type: 33,
          secUid: 'sec-2',
          actorName: '小红',
        ),
      ],
      maxTime: 50,
      hasMore: false,
    );
  }

  @override
  Future<int> fetchNoticeUnreadCount() async => unread;

  @override
  Future<VideoPost> fetchPost(String input) async => VideoPost(
    id: 'aweme-1',
    description: '评论通知对应作品',
    author: const VideoAuthor(id: 'sec-1', nickname: '小明', avatarUrl: ''),
    coverUrl: '',
    videoUrl: '',
    webUrl: 'https://www.douyin.com/video/aweme-1',
    likeCount: 0,
    commentCount: 0,
    shareCount: 0,
    collectCount: 0,
    duration: Duration.zero,
    kind: 'images',
    images: const ['https://example.com/pic.jpg'],
  );

  @override
  Future<CommentPage> fetchComments(VideoPost post, {String? cursor}) async =>
      const CommentPage(items: [], cursor: null, hasMore: false);

  @override
  Future<List<DouyinEmoji>> fetchEmojis({bool force = false}) async => const [];
}

void main() {
  testWidgets('通知页签展示未读角标，进入时标记已读并支持分组与分页', (tester) async {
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
    expect(controller.unreadTotal, 3, reason: '未读总数合并私信与通知');
    expect(find.text('通知'), findsOneWidget);

    // 切到「通知」页签：自动读取未读并以 is_mark_read=1 标记已读。
    await tester.tap(find.text('通知'));
    await tester.pumpAndSettle();
    expect(api.calls, contains((700, true, 0)));
    expect(controller.unreadNotices, 0);
    expect(find.text('小明 赞了你的评论'), findsOneWidget);
    expect(find.byKey(const ValueKey('notice_load_more')), findsOneWidget);

    // 加载下一页：带 max_time 游标且不再标记已读，追加旧通知。
    await tester.tap(find.byKey(const ValueKey('notice_load_more')));
    await tester.pumpAndSettle();
    expect(api.calls.last, (700, false, 100));
    expect(find.text('更早的通知'), findsOneWidget);
    expect(find.byKey(const ValueKey('notice_load_more')), findsNothing);

    // 切换到「评论」分组重新拉取，游标重置为 0。
    await tester.tap(find.byKey(const ValueKey('notice_group_2')));
    await tester.pumpAndSettle();
    expect(api.calls.last, (2, false, 0));
    expect(find.text('分组 2'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('评论类通知先打开对应作品并自动拉起评论区', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final api = _NoticeApi(noticeType: 31);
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
    await tester.tap(find.text('通知'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('小明 评论了你的作品'));
    await tester.pumpAndSettle();
    expect(find.byType(VideoFeedScreen), findsOneWidget);
    expect(find.byType(CommentsSheet), findsOneWidget);
    expect(find.text('还没有评论，来抢占沙发吧'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('@我 通知打开对应作品并自动拉起评论区', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final api = _NoticeApi(noticeType: 45);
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
    await tester.tap(find.text('通知'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('小明 在评论中提到了你'));
    await tester.pumpAndSettle();
    expect(find.byType(VideoFeedScreen), findsOneWidget);
    expect(find.byType(CommentsSheet), findsOneWidget);
    expect(find.text('还没有评论，来抢占沙发吧'), findsOneWidget);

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
