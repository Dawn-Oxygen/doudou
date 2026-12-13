import 'dart:convert';

import 'package:doudou/screens/search_screen.dart';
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
      return _json({
        'status_code': 0,
        'data': [
          {'type': 1, 'aweme_info': _aweme()},
        ],
        'has_more': 0,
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
  testWidgets('未登录搜索时提示登录且不请求搜索接口', (tester) async {
    final requests = <Uri>[];
    final controller = await _controller(requests: requests);

    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();

    expect(find.textContaining('搜索“猫咪”需要登录'), findsOneWidget);
    expect(find.text('前往设置登录'), findsOneWidget);
    expect(find.text('排序 · 综合'), findsNothing);
    expect(
      requests.where(
        (url) =>
            url.path == '/aweme/v1/web/search/item/' ||
            url.path == '/aweme/v1/web/general/search/single/',
      ),
      isEmpty,
    );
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
    expect(
      searches.single.queryParameters['search_channel'],
      'aweme_video_web',
    );
  });

  testWidgets('空搜索页展示最近搜索记录', (tester) async {
    final controller = await _controller(
      extraPreferences: {
        'search_history': ['猫咪'],
      },
    );

    await tester.pumpWidget(_app(controller, initialQuery: ''));
    await tester.pumpAndSettle();

    expect(find.text('最近搜索'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, '猫咪'), findsOneWidget);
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
    expect(searches.last.queryParameters['sort_type'], '1');
    expect(searches.last.queryParameters['publish_time'], '0');
    expect(searches.last.queryParameters['is_filter_search'], '1');
    expect(find.text('排序 · 最多点赞'), findsOneWidget);

    await tester.tap(find.text('时间 · 不限'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, '一周内'));
    await tester.pumpAndSettle();

    searches = requests
        .where((url) => url.path == '/aweme/v1/web/general/search/single/')
        .toList();
    expect(searches.last.queryParameters['sort_type'], '1');
    expect(searches.last.queryParameters['publish_time'], '7');
    expect(find.text('时间 · 一周内'), findsOneWidget);

    await tester.tap(find.text('重置'));
    await tester.pumpAndSettle();

    searches = requests
        .where((url) => url.path == '/aweme/v1/web/general/search/single/')
        .toList();
    expect(searches.last.queryParameters['sort_type'], '0');
    expect(searches.last.queryParameters['publish_time'], '0');
    expect(searches.last.queryParameters['is_filter_search'], '0');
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
}
