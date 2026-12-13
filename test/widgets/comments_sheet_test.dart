import 'dart:convert';

import 'package:doudou/models/danmaku.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/widgets/comments_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

AppController _controller() => AppController(
  api: DouyinWebApi(
    client: MockClient((request) async {
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {
            'set-cookie': 'ttwid=test-ttwid; Path=/; Domain=.bytedance.com',
          },
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/comment/list/') {
        return _json({
          'status_code': 0,
          'comments': [
            {
              'cid': 'c1',
              'text': '热门旧评论',
              'digg_count': 100,
              'reply_comment_total': 0,
              'user': {'sec_uid': 'u1', 'nickname': '甲'},
              'create_time': 1000,
            },
            {
              'cid': 'c2',
              'text': '冷门新评论',
              'digg_count': 1,
              'reply_comment_total': 0,
              'user': {'sec_uid': 'u2', 'nickname': '乙'},
              'create_time': 2000,
            },
          ],
          'has_more': 0,
        });
      }
      return http.Response('{}', 404);
    }),
  ),
);

class _EmojiApi extends DouyinWebApi {
  _EmojiApi()
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  @override
  Future<VideoPage> fetchFeed({int count = 12}) async =>
      const VideoPage(items: [], cursor: null, hasMore: false);

  @override
  Future<CommentPage> fetchComments(VideoPost post, {String? cursor}) async =>
      const CommentPage(items: [], cursor: null, hasMore: false);

  @override
  Future<List<DouyinEmoji>> fetchEmojis({bool force = false}) async => const [
    DouyinEmoji(name: '[捂脸]', url: 'https://example.com/wulian.png'),
    DouyinEmoji(name: '[流泪]', url: 'https://example.com/liulei.png'),
  ];
}

const _post = VideoPost(
  id: 'post-1',
  description: '作品',
  author: VideoAuthor(id: 'author', nickname: '作者', avatarUrl: ''),
  coverUrl: '',
  videoUrl: '',
  webUrl: '',
  likeCount: 0,
  commentCount: 2,
  shareCount: 0,
  collectCount: 0,
  duration: Duration.zero,
);

List<String> _texts(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((text) => text.data ?? '')
    .toList(growable: false);

void main() {
  testWidgets('评论区支持最热与最新排序切换', (tester) async {
    final controller = _controller();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppScope(
            controller: controller,
            child: const CommentsSheet(post: _post),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final initial = _texts(tester);
    expect(initial, containsAll(['热门旧评论', '冷门新评论']));
    expect(
      initial.indexOf('热门旧评论'),
      lessThan(initial.indexOf('冷门新评论')),
      reason: '默认按最热排序，点赞多的排在前面',
    );

    await tester.tap(find.text('最新'));
    await tester.pumpAndSettle();

    final latest = _texts(tester);
    expect(
      latest.indexOf('冷门新评论'),
      lessThan(latest.indexOf('热门旧评论')),
      reason: '切到最新后时间新的排在前面',
    );

    await tester.tap(find.text('最热'));
    await tester.pumpAndSettle();

    final hot = _texts(tester);
    expect(hot.indexOf('热门旧评论'), lessThan(hot.indexOf('冷门新评论')));
  });

  testWidgets('评论输入框使用抖音官方表情并在光标处插入表情文本', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final controller = AppController(api: _EmojiApi());
    addTearDown(controller.dispose);
    await controller.init();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppScope(
            controller: controller,
            child: const CommentsSheet(post: _post),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('表情'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('[捂脸]'), findsOneWidget);

    await tester.tap(find.byTooltip('[捂脸]'));
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller?.text, '[捂脸]');
    expect(find.byTooltip('键盘'), findsOneWidget);
  });
}
