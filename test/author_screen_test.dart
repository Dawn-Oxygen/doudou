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
  _AuthorApi()
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  @override
  Future<VideoAuthor> fetchUserProfile(String secUid) async => _author;

  @override
  Future<VideoPage> fetchUserPosts(
    String secUid, {
    String? cursor,
    int count = 12,
  }) async => const VideoPage(items: [], cursor: null, hasMore: false);
}

class _AuthorIm extends DouyinImApi {
  _AuthorIm({required this.conversations})
    : super(
        DouyinWebApi(client: MockClient((_) async => http.Response('{}', 404))),
      );

  final List<ImConversation> conversations;

  @override
  Future<List<ImConversation>> loadConversations({int maxPages = 8}) async =>
      conversations;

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
}) async {
  SharedPreferences.setMockInitialValues({
    'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
  });
  final controller = AppController(
    api: _AuthorApi(),
    im: _AuthorIm(conversations: conversations),
  );
  addTearDown(controller.dispose);
  await controller.init();
  await tester.pumpWidget(
    AppScope(
      controller: controller,
      child: const MaterialApp(home: AuthorScreen(author: _author)),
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

  testWidgets('没有现成私信会话时给出明确提示', (tester) async {
    await _pumpAuthor(tester, conversations: const []);

    await tester.tap(find.byKey(const ValueKey('author_message')));
    await tester.pumpAndSettle();
    expect(find.byType(ImChatScreen), findsNothing);
    expect(find.textContaining('没有找到与 作者甲 的私信会话'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
