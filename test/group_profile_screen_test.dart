import 'package:doudou/models/im_models.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/screens/author_screen.dart';
import 'package:doudou/screens/group_profile_screen.dart';
import 'package:doudou/services/douyin_im_api.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _GroupApi extends DouyinWebApi {
  _GroupApi()
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  static const _profiles = {
    'sec-1': VideoAuthor(
      id: 'sec-1',
      uid: '1',
      nickname: '成员甲',
      avatarUrl: 'https://example.com/1.png',
    ),
    'sec-2': VideoAuthor(
      id: 'sec-2',
      uid: '2',
      nickname: '成员乙',
      avatarUrl: 'https://example.com/2.png',
    ),
  };

  @override
  Future<VideoAuthor> fetchUserProfile(String secUid) async {
    final profile = _profiles[secUid];
    if (profile == null) {
      throw const DouyinApiException('NOT_FOUND', '没有获取到作者资料');
    }
    return profile;
  }

  @override
  Future<VideoPage> fetchUserPosts(
    String secUid, {
    String? cursor,
    int count = 12,
  }) async => const VideoPage(items: [], cursor: null, hasMore: false);
}

class _GroupIm extends DouyinImApi {
  _GroupIm(this.group, {this.failRefresh = false})
    : super(
        DouyinWebApi(client: MockClient((_) async => http.Response('{}', 404))),
      );

  final ImConversation group;
  bool failRefresh;
  int refreshCalls = 0;

  @override
  Future<ImConversation> refresh(ImConversation conversation) async {
    refreshCalls++;
    if (failRefresh) {
      throw const DouyinImException('NETWORK', '刷新失败');
    }
    return group;
  }

  @override
  Future<List<ImConversation>> loadConversations({int maxPages = 8}) async => [
    group,
  ];

  @override
  Future<ImMessagePage> loadMessages(
    ImConversation conversation, {
    BigInt? before,
    int limit = 30,
  }) async =>
      ImMessagePage(messages: const [], hasMore: false, next: BigInt.zero);
}

ImConversation _group({int participantsCount = 5}) => ImConversation(
  id: '0:2:9527',
  shortId: BigInt.from(9527),
  type: 2,
  name: '测试群',
  avatar: 'https://example.com/group.png',
  desc: '这是一个测试群简介',
  notice: '群公告：文明聊天',
  ownerUid: BigInt.one,
  secOwner: 'sec-1',
  participantsCount: participantsCount,
  participants: [
    ImParticipant(uid: BigInt.one, secUid: 'sec-1'),
    ImParticipant(uid: BigInt.two, secUid: 'sec-2'),
    ImParticipant(uid: BigInt.from(3)),
  ],
);

Future<AppController> _pumpGroup(
  WidgetTester tester,
  ImConversation group, {
  bool failRefresh = false,
}) async {
  SharedPreferences.setMockInitialValues({
    'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
  });
  await tester.binding.setSurfaceSize(const Size(800, 1600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final im = _GroupIm(group, failRefresh: failRefresh);
  final controller = AppController(api: _GroupApi(), im: im);
  addTearDown(controller.dispose);
  await controller.init();
  await tester.pumpWidget(
    AppScope(
      controller: controller,
      child: MaterialApp(
        theme: AppTheme.light(),
        home: GroupProfileScreen(conversation: group),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  testWidgets('群聊资料页展示群名、人数、公告简介与成员', (tester) async {
    await _pumpGroup(tester, _group());

    expect(find.text('群聊资料'), findsOneWidget);
    expect(find.byKey(const ValueKey('group_profile_name')), findsOneWidget);
    expect(find.text('测试群'), findsOneWidget);
    expect(find.text('5 位成员'), findsOneWidget);
    expect(find.text('群公告：文明聊天'), findsOneWidget);
    expect(find.text('这是一个测试群简介'), findsOneWidget);
    expect(find.text('成员甲'), findsOneWidget);
    expect(find.text('成员乙'), findsOneWidget);
    expect(find.text('抖音用户'), findsOneWidget);
    expect(find.text('群主'), findsOneWidget);
    expect(find.text('共 5 人'), findsOneWidget);
    expect(find.textContaining('仅显示最近活跃的 3 位成员'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点成员进入作者主页', (tester) async {
    await _pumpGroup(tester, _group());

    await tester.tap(find.byKey(const ValueKey('group_member_2')));
    await tester.pumpAndSettle();
    expect(find.byType(AuthorScreen), findsOneWidget);
    expect(find.text('成员乙'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('刷新群资料失败时继续展示缓存内容', (tester) async {
    await _pumpGroup(tester, _group(participantsCount: 3), failRefresh: true);

    expect(find.text('测试群'), findsOneWidget);
    expect(find.text('3 位成员'), findsOneWidget);
    expect(find.text('群公告：文明聊天'), findsOneWidget);
    expect(find.text('成员甲'), findsOneWidget);
    expect(find.textContaining('仅显示最近活跃'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
