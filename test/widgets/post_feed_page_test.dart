import 'dart:async';
import 'dart:convert';

import 'package:doudou/app_routes.dart';
import 'package:doudou/models/app_preferences.dart';
import 'package:doudou/models/remote_collection.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/screens/author_screen.dart';
import 'package:doudou/screens/search_screen.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/widgets/post_feed_page.dart';
import 'package:doudou/widgets/video_surface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _post = VideoPost(
  id: 'post-1',
  description: '沉浸模式只保留这段标题 #话题',
  author: VideoAuthor(id: 'author', nickname: '作者', avatarUrl: ''),
  coverUrl: '',
  videoUrl: '',
  webUrl: '',
  likeCount: 10,
  commentCount: 2,
  shareCount: 3,
  collectCount: 4,
  duration: Duration(seconds: 10),
  images: ['https://example.com/image.jpg'],
  hashtags: [VideoTag(id: 'tag-1', name: '话题')],
  location: '上海',
  musicTitle: '原声',
);

class _WriteApi extends DouyinWebApi {
  _WriteApi()
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  bool? lastLike;
  bool failLike = false;

  @override
  Future<void> warmUp() async {}

  @override
  Future<VideoPage> fetchFeed({int count = 12}) async =>
      const VideoPage(items: [], cursor: null, hasMore: false);

  @override
  Future<void> likePost(String awemeId, bool like) async {
    lastLike = like;
    if (failLike) {
      throw const DouyinApiException('HTTP_403', '抖音拒绝了本次点赞测试');
    }
  }
}

class _FolderApi extends DouyinWebApi {
  _FolderApi()
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  final moves = <(String, String)>[];
  var saves = 0;

  @override
  Future<VideoPage> fetchFeed({int count = 12}) async =>
      const VideoPage(items: [], cursor: null, hasMore: false);

  @override
  Future<RemoteCollectionPage> fetchCollectionFolders({
    String? cursor,
    int count = 20,
  }) async => const RemoteCollectionPage(
    items: [
      RemoteCollection(id: '1', name: '旅行', count: 2, coverUrl: ''),
      RemoteCollection(id: '3', name: '海边', count: 0, coverUrl: ''),
    ],
    cursor: '0',
    hasMore: false,
  );

  @override
  Future<void> collectPost(
    String awemeId,
    bool collect, {
    int awemeType = 0,
  }) async {
    if (collect) saves++;
  }

  @override
  Future<void> moveToCollectionFolder(
    String awemeId,
    RemoteCollection folder,
  ) async {
    moves.add((awemeId, folder.id));
  }
}

Future<AppController> _pump(
  WidgetTester tester, {
  required bool immersive,
}) async {
  SharedPreferences.setMockInitialValues({
    'app_preferences': jsonEncode(
      AppPreferences(immersiveMode: immersive).toJson(),
    ),
  });
  final controller = AppController(
    api: DouyinWebApi(
      client: MockClient((_) async => http.Response('{}', 404)),
    ),
  );
  await controller.init();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    AppScope(
      controller: controller,
      child: const MaterialApp(
        home: Scaffold(body: PostFeedPage(post: _post, active: true)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  testWidgets('沉浸模式只保留视频标题', (tester) async {
    await _pump(tester, immersive: true);

    expect(
      find.textContaining('沉浸模式只保留这段标题', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('@作者'), findsNothing);
    expect(find.text('上海'), findsNothing);
    expect(find.text('更多'), findsNothing);
    expect(find.byIcon(Icons.favorite_border_rounded), findsNothing);
    expect(find.byIcon(Icons.music_note_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关闭沉浸模式后恢复作者与操作栏', (tester) async {
    final controller = await _pump(tester, immersive: true);
    await controller.updatePreferences(
      controller.preferences.copyWith(immersiveMode: false),
    );
    await tester.pumpAndSettle();

    expect(find.text('@作者'), findsOneWidget);
    expect(find.text('更多'), findsOneWidget);
    expect(find.text('上海'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('打开作者主页或搜索页时暂停视频，返回后恢复', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
    );
    await controller.init();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: MaterialApp(
          navigatorObservers: [appRouteObserver],
          home: const Scaffold(body: PostFeedPage(post: _post, active: true)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<VideoSurface>(find.byType(VideoSurface)).active,
      isTrue,
    );

    // 点作者昵称进入作者主页。
    await tester.tap(find.text('@作者'));
    await tester.pumpAndSettle();
    expect(find.byType(AuthorScreen), findsOneWidget);
    expect(
      tester
          .widget<VideoSurface>(find.byType(VideoSurface, skipOffstage: false))
          .active,
      isFalse,
    );
    Navigator.of(tester.element(find.byType(AuthorScreen))).pop();
    await tester.pumpAndSettle();
    expect(
      tester.widget<VideoSurface>(find.byType(VideoSurface)).active,
      isTrue,
    );

    // 打开搜索页。
    unawaited(showSearchScreen(tester.element(find.byType(PostFeedPage))));
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);
    expect(
      tester
          .widget<VideoSurface>(find.byType(VideoSurface, skipOffstage: false))
          .active,
      isFalse,
    );
    Navigator.of(tester.element(find.byType(SearchScreen))).pop();
    await tester.pumpAndSettle();
    expect(
      tester.widget<VideoSurface>(find.byType(VideoSurface)).active,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('视频下方的作者、简介与原声使用白色文字', (tester) async {
    await _pump(tester, immersive: false);

    expect(tester.widget<Text>(find.text('@作者')).style?.color, Colors.white);
    expect(tester.widget<Text>(find.text('上海')).style?.color, Colors.white);
    expect(tester.widget<Text>(find.text('原声')).style?.color, Colors.white);

    final description = tester.widget<Text>(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            (widget.textSpan?.toPlainText().contains('沉浸模式') ?? false),
      ),
    );
    expect(description.style?.color, Colors.white);
    expect(tester.takeException(), isNull);
  });

  testWidgets('操作栏按服务端状态渲染，写失败提示原因且不产生本地收藏入口', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final api = _WriteApi();
    final controller = AppController(api: api);
    await controller.init();
    addTearDown(controller.dispose);
    const post = VideoPost(
      id: 'server-post',
      description: '服务端互动状态',
      author: VideoAuthor(
        id: 'author',
        uid: '12345',
        nickname: '作者',
        avatarUrl: '',
        followStatus: 1,
      ),
      coverUrl: '',
      videoUrl: '',
      webUrl: 'https://www.douyin.com/video/server-post',
      likeCount: 20,
      commentCount: 0,
      shareCount: 0,
      collectCount: 3,
      duration: Duration(seconds: 10),
      images: ['https://example.com/image.jpg'],
      liked: true,
      saved: true,
    );
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(
          home: Scaffold(body: PostFeedPage(post: post, active: false)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
    expect(find.text('20'), findsOneWidget, reason: '服务端计数已含点赞，不重复 +1');
    expect(find.byIcon(Icons.bookmark_rounded), findsOneWidget);
    expect(find.text('已收藏'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.favorite_rounded));
    await tester.pumpAndSettle();
    expect(api.lastLike, isFalse);
    expect(controller.isLiked(post), isFalse);
    expect(find.text('19'), findsOneWidget);

    api.failLike = true;
    await tester.tap(find.byIcon(Icons.favorite_border_rounded));
    await tester.pumpAndSettle();
    expect(api.lastLike, isTrue);
    expect(controller.isLiked(post), isFalse);
    expect(find.text('19'), findsOneWidget);
    expect(find.text('抖音拒绝了本次点赞测试'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    expect(find.text('收藏到收藏夹'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('图文作品的更多菜单提供保存图片入口', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
    );
    await controller.init();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(
          home: Scaffold(body: PostFeedPage(post: _post, active: false)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    expect(find.text('保存图片到本地'), findsOneWidget);
    expect(find.text('保存视频到本地'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('更多菜单可把作品收藏到抖音收藏夹', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final api = _FolderApi();
    final controller = AppController(api: api);
    await controller.init();
    addTearDown(controller.dispose);
    const post = VideoPost(
      id: 'folder-post',
      description: '要收藏到收藏夹的作品',
      author: VideoAuthor(id: 'author', nickname: '作者', avatarUrl: ''),
      coverUrl: '',
      videoUrl: '',
      webUrl: 'https://www.douyin.com/note/folder-post',
      likeCount: 0,
      commentCount: 0,
      shareCount: 0,
      collectCount: 0,
      duration: Duration.zero,
      kind: 'images',
      images: ['https://example.com/image.jpg'],
    );
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(
          home: Scaffold(body: PostFeedPage(post: post, active: false)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('post_more_collect_folder')),
    );
    await tester.tap(find.byKey(const ValueKey('post_more_collect_folder')));
    await tester.pumpAndSettle();

    expect(find.text('选择收藏夹'), findsOneWidget);
    expect(find.text('旅行'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('collect_folder_3')));
    await tester.pumpAndSettle();
    expect(api.saves, 1, reason: '未收藏时先调用收藏接口');
    expect(api.moves, [('folder-post', '3')]);
    expect(find.text('已收藏到「海边」'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
