import 'dart:convert';

import 'package:doudou/screens/hot_board_screen.dart';
import 'package:doudou/screens/search_screen.dart';
import 'package:doudou/screens/topic_screen.dart';
import 'package:doudou/services/douyin_signature.dart';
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

Map<String, dynamic> _aweme() => {
  'aweme_id': '7372484719360687401',
  'desc': '搜索结果作品',
  'author': {'sec_uid': 'author-1', 'nickname': '创作者'},
  'video': {
    'play_addr': {
      'url_list': ['https://example.com/video.mp4'],
    },
  },
  'statistics': {'digg_count': 8},
};

Future<AppController> _controller({
  bool loggedIn = false,
  bool verifyCheck = false,
  Map<String, Object> extraPreferences = const {},
  List<Uri>? requests,
}) async {
  SharedPreferences.setMockInitialValues({
    if (loggedIn) 'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    ...extraPreferences,
  });
  final client = MockClient((request) async {
    requests?.add(request.url);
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
    if (request.url.path == '/aweme/v1/web/general/search/single/') {
      if (verifyCheck) {
        return _json({
          'status_code': 0,
          'data': [],
          'search_nil_info': {'search_nil_type': 'verify_check'},
        });
      }
      return _json({
        'status_code': 0,
        'data': [
          {'type': 1, 'aweme_info': _aweme()},
        ],
        'has_more': 0,
      });
    }
    if (request.url.path == '/aweme/v1/web/search/item/') {
      if (verifyCheck) {
        return _json({
          'status_code': 0,
          'data': [],
          'search_nil_info': {'search_nil_type': 'verify_check'},
        });
      }
      return _json({
        'status_code': 0,
        'data': [
          {'type': 1, 'aweme_info': _aweme()},
        ],
        'has_more': 0,
      });
    }
    if (request.url.path == '/aweme/v1/web/hot/search/list/') {
      return _json({
        'status_code': 0,
        'data': {
          'active_time': '1767177120',
          'word_list': [
            {'word': '测试热榜词', 'hot_value': 123456, 'position': 1},
          ],
        },
      });
    }
    if (request.url.path == '/aweme/v1/web/discover/search/') {
      return _json({
        'status_code': 0,
        'has_more': 0,
        'cursor': 0,
        'user_list': [
          {
            'user_info': {
              'sec_uid': 'user-1',
              'nickname': '搜索用户',
              'signature': '用户简介',
              'follower_count': 1234,
              'avatar_thumb': {
                'url_list': ['https://example.com/user.jpg'],
              },
            },
          },
        ],
      });
    }
    if (request.url.path == '/aweme/v1/web/challenge/search/') {
      return _json({
        'status_code': 0,
        'has_more': 1,
        'cursor': 10,
        'challenge_list': [
          {
            'challenge_info': {
              'cid': '1562727459956738',
              'cha_name': '猫咪日常',
              'desc': '记录猫咪生活',
              'view_count': 345600,
              'user_count': 12000,
            },
          },
          {
            'challenge_info': {'cid': '1562727459956738', 'cha_name': '重复话题'},
          },
          {
            'challenge_info': {'cha_name': '缺少标识'},
          },
        ],
      });
    }
    if (request.url.path == '/aweme/v1/web/challenge/detail/') {
      return _json({
        'status_code': 0,
        'ch_info': {
          'cid': '1562727459956738',
          'cha_name': '猫咪日常',
          'desc': '记录猫咪生活',
          'view_count': 345600,
          'user_count': 12000,
        },
      });
    }
    if (request.url.path == '/aweme/v1/web/challenge/aweme/') {
      return _json({
        'status_code': 0,
        'aweme_list': [_aweme()],
        'has_more': 0,
      });
    }
    if (request.url.path == '/aweme/v1/web/live/search/') {
      return _json({
        'status_code': 0,
        'has_more': 0,
        'cursor': 0,
        'data': [
          {
            'type': 1,
            'lives': {
              'rawdata': jsonEncode({
                'id_str': 'live-1',
                'title': '唱歌直播',
                'owner': {'nickname': '主播'},
                'stats': {'user_count': 1200},
                'stream_url': {
                  'hls_pull_url_map': {'HD1': 'https://example.com/live.m3u8'},
                },
              }),
            },
          },
        ],
      });
    }
    return http.Response('{}', 404);
  });
  final controller = AppController(
    api: DouyinWebApi(
      client: client,
      signer: DouyinSigner(random: () => 0.5, clock: () => 1793923200000),
    ),
  );
  await controller.init();
  addTearDown(controller.dispose);
  return controller;
}

Widget _app(AppController controller, {String initialQuery = '猫咪'}) {
  return AppScope(
    controller: controller,
    child: MaterialApp(
      theme: AppTheme.light(),
      home: SearchScreen(initialQuery: initialQuery),
    ),
  );
}

void main() {
  testWidgets('未登录时展示登录引导且不请求搜索接口', (tester) async {
    final requests = <Uri>[];
    final controller = await _controller(requests: requests);

    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();

    expect(find.textContaining('搜索“猫咪”需要登录'), findsOneWidget);
    expect(find.text('前往设置登录'), findsOneWidget);
    expect(find.byType(PostGridCard), findsNothing);
    final searches = requests
        .where((url) => url.path == '/aweme/v1/web/general/search/single/')
        .toList();
    expect(searches, isEmpty);
  });

  testWidgets('登录后搜索页展示远程作品与数量', (tester) async {
    final requests = <Uri>[];
    final controller = await _controller(loggedIn: true, requests: requests);

    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();

    expect(find.byType(PostGridCard), findsOneWidget);
    expect(find.text('1 条'), findsOneWidget);
    final searches = requests
        .where((url) => url.path == '/aweme/v1/web/general/search/single/')
        .toList();
    expect(searches.single.queryParameters['keyword'], '猫咪');
    expect(searches.single.queryParameters['search_channel'], 'aweme_general');
  });

  testWidgets('空搜索页展示最近搜索记录并支持删除单条', (tester) async {
    final controller = await _controller(
      extraPreferences: {
        'search_history': ['猫咪', '狗狗'],
      },
    );

    await tester.pumpWidget(_app(controller, initialQuery: ''));
    await tester.pumpAndSettle();

    expect(find.text('最近搜索'), findsOneWidget);
    expect(find.widgetWithText(InputChip, '猫咪'), findsOneWidget);
    expect(find.widgetWithText(InputChip, '狗狗'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('search_history_猫咪')),
        matching: find.byTooltip('删除这条搜索记录'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, '猫咪'), findsNothing);
    expect(find.widgetWithText(InputChip, '狗狗'), findsOneWidget);
    expect(controller.searchHistory, ['狗狗']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('search_history'), ['狗狗']);
  });

  testWidgets('筛选排序与发布时间会带参重新请求', (tester) async {
    final requests = <Uri>[];
    final controller = await _controller(loggedIn: true, requests: requests);

    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();

    expect(find.text('排序 · 综合'), findsOneWidget);
    expect(find.text('时间 · 不限'), findsOneWidget);
    expect(find.text('重置'), findsNothing);

    await tester.tap(find.text('排序 · 综合'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, '最多点赞'));
    await tester.pumpAndSettle();

    var searches = requests
        .where((url) => url.path == '/aweme/v1/web/general/search/single/')
        .toList();
    expect(searches.last.queryParameters['is_filter_search'], '1');
    expect(
      searches.last.queryParameters['filter_selected'],
      '{"sort_type":"1","publish_time":"0"}',
    );
    expect(find.text('排序 · 最多点赞'), findsOneWidget);

    await tester.tap(find.text('时间 · 不限'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, '一周内'));
    await tester.pumpAndSettle();

    searches = requests
        .where((url) => url.path == '/aweme/v1/web/general/search/single/')
        .toList();
    expect(
      searches.last.queryParameters['filter_selected'],
      '{"sort_type":"1","publish_time":"7"}',
    );
    expect(find.text('时间 · 一周内'), findsOneWidget);

    final beforeReset = searches.length;
    await tester.tap(find.text('重置'));
    await tester.pumpAndSettle();

    searches = requests
        .where((url) => url.path == '/aweme/v1/web/general/search/single/')
        .toList();
    // 恢复到初始筛选条件时直接复用 10 分钟内的搜索结果，不再多打一次风控接口。
    expect(searches, hasLength(beforeReset));
    expect(find.text('排序 · 综合'), findsOneWidget);
    expect(find.text('时间 · 不限'), findsOneWidget);
  });

  testWidgets('搜索触发安全验证时展示恢复入口', (tester) async {
    final controller = await _controller(loggedIn: true, verifyCheck: true);

    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();

    expect(find.textContaining('人机验证'), findsOneWidget);
    expect(find.text('去抖音网页验证'), findsOneWidget);
    expect(find.text('重新登录'), findsOneWidget);
    expect(find.text('浏览热榜'), findsOneWidget);
    expect(find.byType(PostGridCard), findsNothing);
  });

  testWidgets('视频、用户与直播分类走各自的搜索接口', (tester) async {
    final requests = <Uri>[];
    final controller = await _controller(loggedIn: true, requests: requests);

    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();

    expect(find.byType(TabBar), findsOneWidget);
    expect(find.byType(Tab), findsNWidgets(SearchChannel.values.length));
    expect(tester.widget<TabBar>(find.byType(TabBar)).controller?.index, 0);
    await tester.tap(find.byKey(const ValueKey('search_channel_video')));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    final video = requests.lastWhere(
      (url) => url.path == '/aweme/v1/web/search/item/',
    );
    expect(video.queryParameters['search_channel'], 'aweme_video_web');
    expect(find.byType(PostGridCard), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('search_channel_user')));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    final user = requests.lastWhere(
      (url) => url.path == '/aweme/v1/web/discover/search/',
    );
    expect(user.queryParameters['search_channel'], 'aweme_user_web');
    expect(find.text('搜索用户'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('search_channel_live')));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    final live = requests.lastWhere(
      (url) => url.path == '/aweme/v1/web/live/search/',
    );
    expect(live.queryParameters['search_channel'], 'aweme_live');
    expect(find.text('唱歌直播'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('search_channel_topic')));
    await tester.pumpAndSettle();
    final topic = requests.lastWhere(
      (url) => url.path == '/aweme/v1/web/challenge/search/',
    );
    expect(topic.queryParameters['keyword'], '猫咪');
    expect(topic.queryParameters['search_source'], 'normal_search');
    expect(find.text('#猫咪日常'), findsOneWidget);
    expect(find.text('#重复话题'), findsNothing);

    await tester.tap(find.text('#猫咪日常'));
    await tester.pumpAndSettle();
    expect(find.byType(TopicScreen), findsOneWidget);
  });

  testWidgets('窄屏与放大字号下分类 Tab 栏不溢出', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final controller = await _controller(loggedIn: true);

    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();

    expect(find.byType(TabBar), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('search_channel_video')));
    await tester.pumpAndSettle();
    final tabBar = tester.widget<TabBar>(find.byType(TabBar));
    expect(tabBar.controller?.index, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('空搜索页加载热榜并提供完整热榜入口', (tester) async {
    final controller = await _controller();

    await tester.pumpWidget(_app(controller, initialQuery: ''));
    await tester.pumpAndSettle();

    expect(find.text('抖音热榜'), findsOneWidget);
    expect(find.text('测试热榜词'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search_hot_board')));
    await tester.pumpAndSettle();
    expect(find.byType(HotBoardScreen), findsOneWidget);
    expect(find.text('实时热榜'), findsWidgets);
  });
}
