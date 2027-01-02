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

  testWidgets('自己的评论显示删除入口，确认后调删除接口并从列表移除', (tester) async {
    final captured = <http.Request>[];
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final api = DouyinWebApi(
      client: MockClient((request) async {
        captured.add(request);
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
                'text': '我自己发的评论',
                'digg_count': 3,
                'reply_comment_total': 0,
                'user': {'sec_uid': 'self-sec', 'nickname': '我'},
                'create_time': 1000,
              },
              {
                'cid': 'c2',
                'text': '别人发的评论',
                'digg_count': 1,
                'reply_comment_total': 0,
                'user': {'sec_uid': 'other-sec', 'nickname': '乙'},
                'create_time': 2000,
              },
            ],
            'has_more': 0,
          });
        }
        if (request.url.path == '/aweme/v1/web/user/profile/self/') {
          return _json({
            'status_code': 0,
            'user': {'sec_uid': 'self-sec', 'nickname': '我'},
          });
        }
        if (request.url.path == '/aweme/v1/web/comment/del/') {
          return _json({'status_code': 0});
        }
        return http.Response('{}', 404);
      }),
    );
    // 覆盖直连写实现细节；生产默认禁用由 risk_guard_test 单独断言。
    api.allowUnsafeDirectWrites = true;
    final controller = AppController(api: api);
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

    // 只有自己发的评论带删除入口。
    expect(find.byKey(const ValueKey('comment_delete_c1')), findsOneWidget);
    expect(find.byKey(const ValueKey('comment_delete_c2')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('comment_delete_c1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('comment_delete_confirm')));
    await tester.pumpAndSettle();

    final request = captured.singleWhere(
      (request) => request.url.path == '/aweme/v1/web/comment/del/',
    );
    expect(
      request.body,
      contains('aweme_id=${Uri.encodeComponent('post-1')}'),
    );
    expect(request.body, contains('cid=c1'));
    expect(_texts(tester), isNot(contains('我自己发的评论')));
    expect(_texts(tester), contains('别人发的评论'));
  });

  testWidgets('支持回复评论与楼中楼，并携带正确的 reply 参数', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final api = _ReplyApi();
    final controller = AppController(api: api);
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

    expect(find.text('顶层评论'), findsOneWidget);
    await tester.tap(find.text('展开 1 条回复'));
    await tester.pumpAndSettle();
    expect(find.text('已有回复'), findsOneWidget);

    // 回复楼中楼：replyId 指向主楼、replyToReplyId 指向被回复的回复。
    await tester.tap(find.byKey(const ValueKey('comment_reply_r1')));
    await tester.pump();
    expect(find.byKey(const ValueKey('comment_reply_banner')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('comment_reply_banner')),
        matching: find.text('回复 @乙'),
      ),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField), '楼中楼回复');
    await tester.tap(find.byTooltip('发送评论'));
    await tester.pumpAndSettle();

    expect(api.receivedText, '楼中楼回复');
    expect(api.receivedReplyId, 'c1');
    expect(api.receivedReplyToReplyId, 'r1');
    expect(find.byKey(const ValueKey('comment_reply_banner')), findsNothing);
    expect(find.text('楼中楼回复'), findsOneWidget);
    expect(find.text('回复已发布'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // 回复顶层评论：replyId 指向该评论，replyToReplyId 为空。
    await tester.tap(find.byKey(const ValueKey('comment_reply_c1')));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('comment_reply_banner')),
        matching: find.text('回复 @甲'),
      ),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField), '顶层回复');
    await tester.tap(find.byTooltip('发送评论'));
    await tester.pumpAndSettle();

    expect(api.receivedText, '顶层回复');
    expect(api.receivedReplyId, 'c1');
    expect(api.receivedReplyToReplyId, isNull);

    // 取消回复后输入框恢复普通评论提示。
    await tester.tap(find.byKey(const ValueKey('comment_reply_c1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('comment_reply_cancel')));
    await tester.pump();
    expect(find.byKey(const ValueKey('comment_reply_banner')), findsNothing);
  });

  testWidgets('评论与回复点赞调用写接口，成功后更新计数，失败保留原状', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final api = _LikeApi();
    final controller = AppController(api: api);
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

    // 顶层评论 c1 初始为已点赞（user_digged），计数显示 2。
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('comment_like_c1')),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('comment_like_c1')));
    await tester.pumpAndSettle();
    expect(api.likeCalls.last, ('post-1', 'c1', false, false));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('comment_like_c1')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );

    // 回复 r1 使用 level=3 的点赞路径。
    await tester.tap(find.text('展开 1 条回复'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('comment_like_r1')));
    await tester.pumpAndSettle();
    expect(api.likeCalls.last, ('post-1', 'r1', true, true));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('comment_like_r1')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );

    // 接口失败时不翻转本地状态，并提示原因。
    api.failNext = true;
    await tester.tap(find.byKey(const ValueKey('comment_like_c1')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('comment_like_c1')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    expect(find.text('抖音限制了本次操作频率'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}

class _LikeApi extends DouyinWebApi {
  _LikeApi() : super(client: MockClient((_) async => http.Response('{}', 404)));

  final likeCalls = <(String, String, bool, bool)>[];
  bool failNext = false;

  @override
  Future<VideoPage> fetchFeed({int count = 12}) async =>
      const VideoPage(items: [], cursor: null, hasMore: false);

  @override
  Future<List<DouyinEmoji>> fetchEmojis({bool force = false}) async => const [];

  @override
  Future<CommentPage> fetchComments(VideoPost post, {String? cursor}) async =>
      const CommentPage(
        items: [
          PostComment(
            id: 'c1',
            text: '已点赞评论',
            author: VideoAuthor(id: 'u1', nickname: '甲', avatarUrl: ''),
            likeCount: 2,
            replyCount: 1,
            createdAt: null,
            liked: true,
          ),
        ],
        cursor: null,
        hasMore: false,
      );

  @override
  Future<CommentPage> fetchCommentReplies(
    PostComment comment, {
    VideoPost? post,
    String? cursor,
  }) async => CommentPage(
    items: const [
      PostComment(
        id: 'r1',
        text: '回复',
        author: VideoAuthor(id: 'u2', nickname: '乙', avatarUrl: ''),
        likeCount: 0,
        replyCount: 0,
        createdAt: null,
        parentId: 'c1',
      ),
    ],
    cursor: null,
    hasMore: false,
  );

  @override
  Future<void> likeComment(
    String awemeId,
    String commentId,
    bool like, {
    bool reply = false,
  }) async {
    if (failNext) {
      failNext = false;
      throw const DouyinApiException('RISK_LIMIT', '抖音限制了本次操作频率');
    }
    likeCalls.add((awemeId, commentId, like, reply));
  }
}

class _ReplyApi extends DouyinWebApi {
  _ReplyApi()
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  String? receivedText;
  String? receivedReplyId;
  String? receivedReplyToReplyId;

  @override
  Future<VideoPage> fetchFeed({int count = 12}) async =>
      const VideoPage(items: [], cursor: null, hasMore: false);

  @override
  Future<List<DouyinEmoji>> fetchEmojis({bool force = false}) async => const [];

  @override
  Future<CommentPage> fetchComments(VideoPost post, {String? cursor}) async =>
      const CommentPage(
        items: [
          PostComment(
            id: 'c1',
            text: '顶层评论',
            author: VideoAuthor(id: 'u1', nickname: '甲', avatarUrl: ''),
            likeCount: 2,
            replyCount: 1,
            createdAt: null,
          ),
        ],
        cursor: null,
        hasMore: false,
      );

  @override
  Future<CommentPage> fetchCommentReplies(
    PostComment comment, {
    VideoPost? post,
    String? cursor,
  }) async => CommentPage(
    items: [
      PostComment(
        id: 'r1',
        text: '已有回复',
        author: const VideoAuthor(id: 'u2', nickname: '乙', avatarUrl: ''),
        likeCount: 0,
        replyCount: 0,
        createdAt: null,
        parentId: comment.id,
      ),
    ],
    cursor: null,
    hasMore: false,
  );

  @override
  Future<PostComment?> publishComment(
    String awemeId,
    String text, {
    String? replyId,
    String? replyToReplyId,
  }) async {
    receivedText = text;
    receivedReplyId = replyId;
    receivedReplyToReplyId = replyToReplyId;
    return PostComment(
      id: 'new-reply-$text',
      text: text,
      author: const VideoAuthor(id: 'me', nickname: '我', avatarUrl: ''),
      likeCount: 0,
      replyCount: 0,
      createdAt: null,
    );
  }
}
