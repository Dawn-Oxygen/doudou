import 'dart:convert';

import 'package:doudou/models/video_post.dart';
import 'package:doudou/screens/profile_screen.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/theme/app_theme.dart';
import 'package:doudou/widgets/post_grid.dart';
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

Map<String, dynamic> _remoteAweme() => {
  'aweme_id': '7372484719360687401',
  'desc': '账号作品',
  'author': {'sec_uid': 'self-sec-uid', 'nickname': '抖抖主理人'},
  'video': {
    'play_addr': {
      'url_list': ['https://example.com/video.mp4'],
    },
  },
  'statistics': {'digg_count': 5},
};

VideoPost _post(String id) => VideoPost(
  id: id,
  description: '作品 $id',
  author: VideoAuthor(id: 'author-$id', nickname: '作者', avatarUrl: ''),
  coverUrl: '',
  videoUrl: '',
  webUrl: 'https://www.douyin.com/video/$id',
  likeCount: 1,
  commentCount: 0,
  shareCount: 0,
  collectCount: 0,
  duration: const Duration(seconds: 10),
);

Future<AppController> _pumpProfile(
  WidgetTester tester, {
  double textScale = 1,
  Map<String, Object> initialValues = const {},
}) async {
  SharedPreferences.setMockInitialValues(initialValues);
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
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const ProfileScreen(),
      ),
    ),
  );
  await tester.pump();
  return controller;
}

void main() {
  group('$ProfileScreen responsive layout', () {
    final states = <String, (Size, double)>{
      'narrow': (const Size(320, 568), 1),
      'large text': (const Size(320, 568), 2),
      'desktop': (const Size(1440, 900), 1),
    };
    for (final state in states.entries) {
      testWidgets('${state.key} supports pinned tabs and server-only tabs', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = state.value.$1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await _pumpProfile(tester, textScale: state.value.$2);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(NestedScrollView), const Offset(0, -900));
        await tester.pumpAndSettle();
        final header = tester.widget<SliverPersistentHeader>(
          find.byType(SliverPersistentHeader),
        );
        expect(header.pinned, isTrue);
        final savedTab = find.widgetWithText(Tab, '收藏');
        await tester.ensureVisible(savedTab);
        await tester.tap(savedTab);
        await tester.pumpAndSettle();
        expect(find.text('登录后查看你在抖音收藏的作品'), findsOneWidget);
        expect(find.byTooltip('管理收藏夹'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('个人页展示观看历史并支持清空', (tester) async {
    final controller = await _pumpProfile(tester);
    await controller.recordHistory(_post('history-1'));
    await tester.pump();

    expect(find.widgetWithText(Tab, '历史'), findsOneWidget);
    await tester.tap(find.widgetWithText(Tab, '历史'));
    await tester.pumpAndSettle();
    expect(find.text('最近观看 1 条'), findsOneWidget);
    expect(find.textContaining('作品 history-1'), findsOneWidget);

    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '清空'));
    await tester.pumpAndSettle();

    expect(controller.historyPosts, isEmpty);
    expect(find.text('看过的作品会自动记录在这里'), findsOneWidget);
  });

  testWidgets('未登录个人页只展示登录入口', (tester) async {
    await _pumpProfile(tester);

    expect(find.text('登录抖音'), findsOneWidget);
    expect(find.text('抖音访客'), findsNothing);
    expect(find.text('抖抖号：doudou_guest'), findsNothing);
    expect(find.text('编辑资料'), findsNothing);
    expect(find.text('编辑本地资料'), findsNothing);
  });

  testWidgets('已登录但账号资料读取受限时不展示访客资料或编辑入口', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((request) async {
          if (request.url.path == '/aweme/v1/web/user/profile/self/') {
            return _json({'status_code': 8, 'status_msg': '访问频繁'});
          }
          return http.Response('{}', 404);
        }),
      ),
    );
    await controller.init();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const ProfileScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('抖音访客'), findsNothing);
    expect(find.text('抖抖号：doudou_guest'), findsNothing);
    expect(find.text('编辑资料'), findsNothing);
    expect(find.text('编辑本地资料'), findsNothing);
    expect(find.text('账号资料暂未同步'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('账号资料暂未同步'), findsOneWidget);
    expect(find.text('编辑资料'), findsNothing);
  });

  testWidgets('登录后个人页展示抖音账号资料与关注粉丝数', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((request) async {
          if (request.url.host == 'mcs.zijieapi.com') {
            return _json({'e': 0, 'web_id': 'webid-123'});
          }
          if (request.url.path == '/aweme/v1/web/user/profile/self/') {
            return _json({
              'status_code': 0,
              'user': {
                'sec_uid': 'self-sec-uid',
                'nickname': '抖抖主理人',
                'unique_id': 'doudou_owner',
                'signature': '记录值得停留的瞬间',
                'custom_verify': '官方认证',
                'following_count': 36,
                'follower_count': 12800,
                'total_favorited': 99000,
                'avatar_thumb': {
                  'url_list': [''],
                },
              },
            });
          }
          if (request.url.path == '/aweme/v1/web/aweme/post/') {
            return _json({
              'status_code': 0,
              'aweme_list': [_remoteAweme()],
              'has_more': 0,
            });
          }
          return http.Response('{}', 404);
        }),
      ),
    );
    await controller.init();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(home: ProfileScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('抖抖主理人'), findsWidgets);
    expect(find.text('抖音号：doudou_owner'), findsOneWidget);
    expect(find.text('记录值得停留的瞬间'), findsOneWidget);
    expect(find.text('36'), findsOneWidget);
    expect(find.text('1.3万'), findsOneWidget);
    expect(find.text('9.9万'), findsOneWidget);
    expect(find.text('编辑资料'), findsNothing);
    expect(find.text('抖音主页'), findsNothing);
    expect(find.text('导入作品'), findsNothing);
    expect(find.byIcon(Icons.sync_rounded), findsOneWidget);

    // 作品标签只展示账号自己发布的远端作品，不再展示本地推荐流。
    expect(find.text('推荐流与导入作品会显示在这里'), findsNothing);
    expect(find.byType(PostGridCard), findsOneWidget);
    expect(find.text('1 条'), findsOneWidget);
    expect(find.textContaining('账号作品'), findsOneWidget);
  });

  testWidgets('未登录喜欢与收藏 Tab 忽略并清除本机记录', (tester) async {
    await _pumpProfile(
      tester,
      initialValues: {
        'liked_posts': <String>[_post('local-like').id],
        'liked_snapshots': jsonEncode([_post('local-like').toJson()]),
        'saved_posts': <String>[_post('local-save').id],
        'saved_snapshots': jsonEncode([_post('local-save').toJson()]),
        'following_authors': <String>['local-author'],
      },
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('liked_posts'), isFalse);
    expect(prefs.containsKey('saved_posts'), isFalse);
    expect(prefs.containsKey('following_authors'), isFalse);

    await tester.tap(find.widgetWithText(Tab, '喜欢'));
    await tester.pumpAndSettle();
    expect(find.text('登录后查看你在抖音喜欢的作品'), findsOneWidget);
    expect(find.textContaining('local-like'), findsNothing);

    await tester.tap(find.widgetWithText(Tab, '收藏'));
    await tester.pumpAndSettle();
    expect(find.text('登录后查看你在抖音收藏的作品'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, '抖音收藏夹'), findsNothing);
    expect(find.textContaining('本机收藏'), findsNothing);
    expect(find.textContaining('local-save'), findsNothing);
  });

  testWidgets('已登录收藏 Tab 展示抖音远端收藏与云端收藏夹入口', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((request) async {
          if (request.url.host == 'mcs.zijieapi.com') {
            return _json({'e': 0, 'web_id': 'webid-123'});
          }
          if (request.url.path == '/aweme/v1/web/user/profile/self/') {
            return _json({
              'status_code': 0,
              'user': {'sec_uid': 'self-sec-uid', 'nickname': '抖抖主理人'},
            });
          }
          if (request.url.path == '/aweme/v1/web/aweme/listcollection/') {
            return _json({
              'status_code': 0,
              'aweme_list': [
                {..._remoteAweme(), 'collect_stat': 1},
              ],
              'cursor': '0',
              'has_more': 0,
            });
          }
          if (request.url.path == '/aweme/v1/web/collects/list/') {
            return _json({
              'status_code': 0,
              'collects': <Object>[],
              'cursor': '0',
              'has_more': 0,
            });
          }
          return http.Response('{}', 404);
        }),
      ),
    );
    await controller.init();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(home: ProfileScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, '收藏'));
    await tester.pumpAndSettle();

    expect(find.byType(PostGridCard), findsOneWidget);
    expect(find.text('本机收藏 0'), findsNothing);
    expect(find.byTooltip('管理收藏夹'), findsNothing);
    expect(find.widgetWithText(ActionChip, '抖音收藏夹'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('历史 Tab 的云端历史入口在未登录时打开设置', (tester) async {
    await _pumpProfile(tester);

    await tester.tap(find.widgetWithText(Tab, '历史'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('查看云端历史'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看云端历史'));
    await tester.pumpAndSettle();

    expect(find.text('设置'), findsOneWidget);
  });
}
