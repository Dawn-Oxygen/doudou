import 'package:doudou/models/im_models.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/screens/author_screen.dart';
import 'package:doudou/screens/im_chat_screen.dart';
import 'package:doudou/services/douyin_im_api.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _author = VideoAuthor(
  id: 'sec-author',
  uid: '1001',
  nickname: '作者甲',
  avatarUrl: '',
  webUrl: 'https://www.douyin.com/user/sec-author',
);

class _AuthorApi extends DouyinWebApi {
  _AuthorApi({this.posts = const []})
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  final List<VideoPost> posts;

  @override
  Future<VideoAuthor> fetchUserProfile(String secUid) async => _author;

  @override
  Future<VideoPage> fetchUserPosts(
    String secUid, {
    String? cursor,
    int count = 12,
  }) async => VideoPage(items: posts, cursor: null, hasMore: false);
}

class _AuthorIm extends DouyinImApi {
  _AuthorIm({required this.conversations})
    : super(
        DouyinWebApi(client: MockClient((_) async => http.Response('{}', 404))),
      );

  final List<ImConversation> conversations;
  final List<BigInt> createdPeers = [];
  String? createError;

  @override
  Future<List<ImConversation>> loadConversations({int maxPages = 8}) async =>
      conversations;

  @override
  Future<ImConversation> createConversation({required BigInt peerUid}) async {
    createdPeers.add(peerUid);
    final message = createError;
    if (message != null) throw DouyinImException('CREATE', message);
    return ImConversation(
      id: '0:1:1:$peerUid',
      shortId: BigInt.from(77),
      type: 1,
      ticket: 'new-ticket',
      peerUid: peerUid,
    );
  }

  @override
  Future<ImConversation> refresh(ImConversation conversation) async =>
      conversation;

  @override
  Future<ImMessagePage> loadMessages(
    ImConversation conversation, {
    BigInt? before,
    int limit = 30,
  }) async =>
      ImMessagePage(messages: const [], hasMore: false, next: BigInt.zero);
}

Future<AppController> _pumpAuthor(
  WidgetTester tester, {
  required List<ImConversation> conversations,
  List<VideoPost> posts = const [],
  Future<int> Function(VideoPost post)? saveMedia,
}) async {
  SharedPreferences.setMockInitialValues({
    'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
  });
  final controller = AppController(
    api: _AuthorApi(posts: posts),
    im: _AuthorIm(conversations: conversations),
  );
  addTearDown(controller.dispose);
  await controller.init();
  await tester.pumpWidget(
    AppScope(
      controller: controller,
      child: MaterialApp(
        home: AuthorScreen(author: _author, saveMedia: saveMedia),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  testWidgets('作者主页私信入口打开已有的私信会话', (tester) async {
    await _pumpAuthor(
      tester,
      conversations: [
        ImConversation(
          id: '0:1:1:2',
          shortId: BigInt.from(99),
          type: 1,
          name: '作者甲',
          peerSecUid: 'sec-author',
        ),
      ],
    );

    final messageButton = find.byKey(const ValueKey('author_message'));
    expect(messageButton, findsOneWidget);
    await tester.tap(messageButton);
    await tester.pumpAndSettle();
    expect(find.byType(ImChatScreen), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有现成私信会话时主动创建并进入聊天', (tester) async {
    final controller = await _pumpAuthor(tester, conversations: const []);

    await tester.tap(find.byKey(const ValueKey('author_message')));
    await tester.pumpAndSettle();
    expect(find.byType(ImChatScreen), findsOneWidget);
    expect((controller.im as _AuthorIm).createdPeers, [BigInt.from(1001)]);
    expect(controller.conversations.map((item) => item.id), ['0:1:1:1001']);
    expect(controller.conversations.single.name, '作者甲');
    expect(tester.takeException(), isNull);
  });

  testWidgets('发起私信被抖音拒绝时提示原因', (tester) async {
    final controller = await _pumpAuthor(tester, conversations: const []);
    (controller.im as _AuthorIm).createError = '对方设置了私信权限，暂时无法发送私信';

    await tester.tap(find.byKey(const ValueKey('author_message')));
    await tester.pumpAndSettle();
    expect(find.byType(ImChatScreen), findsNothing);
    expect(find.text('对方设置了私信权限，暂时无法发送私信'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('批量保存先确认，再逐条保存并汇总结果', (tester) async {
    const post = VideoPost(
      id: 'batch-1',
      description: '图文作品',
      author: _author,
      coverUrl: '',
      videoUrl: '',
      webUrl: 'https://www.douyin.com/note/batch-1',
      likeCount: 0,
      commentCount: 0,
      shareCount: 0,
      collectCount: 0,
      duration: Duration.zero,
      kind: 'images',
      images: ['https://example.com/1.jpg'],
    );
    final saved = <String>[];
    await _pumpAuthor(
      tester,
      conversations: const [],
      posts: const [post],
      saveMedia: (post) async {
        saved.add(post.id);
        return 1;
      },
    );

    await tester.tap(find.byKey(const ValueKey('author_batch_download')));
    await tester.pumpAndSettle();
    expect(find.text('批量保存作品'), findsOneWidget);
    expect(find.textContaining('1 条作品'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('author_batch_confirm')));
    await tester.pumpAndSettle();
    expect(saved, ['batch-1']);
    expect(find.text('已保存 1 条作品到「抖抖」目录'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('批量保存失败时汇总失败条数', (tester) async {
    const bad = VideoPost(
      id: 'batch-fail',
      description: '会被磁盘错误打断的作品',
      author: _author,
      coverUrl: '',
      videoUrl: 'https://example.com/v.mp4',
      webUrl: 'https://www.douyin.com/video/batch-fail',
      likeCount: 0,
      commentCount: 0,
      shareCount: 0,
      collectCount: 0,
      duration: Duration(seconds: 1),
    );
    await _pumpAuthor(
      tester,
      conversations: const [],
      posts: const [bad],
      saveMedia: (post) async => throw StateError('磁盘已满'),
    );

    await tester.tap(find.byKey(const ValueKey('author_batch_download')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('author_batch_confirm')));
    await tester.pumpAndSettle();
    expect(find.text('已保存 0 条，1 条保存失败'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
