import 'dart:convert';

import 'package:doudou/screens/hot_board_screen.dart';
import 'package:doudou/services/douyin_signature.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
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

Map<String, dynamic> _aweme(String id, String desc) => {
  'aweme_id': id,
  'desc': desc,
  'author': {'sec_uid': 'author-$id', 'nickname': '热点作者'},
  'video': {
    'play_addr': {
      'url_list': ['https://example.com/$id.mp4'],
    },
  },
  'statistics': {'digg_count': 8},
};

Future<AppController> _controller({List<Uri>? requests}) async {
  SharedPreferences.setMockInitialValues({});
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
    if (request.url.path == '/aweme/v1/web/hot/search/list/') {
      return _json({
        'status_code': 0,
        'data': {
          'active_time': '2026-11-21 18:32:08',
          'trending_desc': '实时上升热点',
          'word_list': [
            {
              'word': '热门测试一',
              'hot_value': 1234567,
              'position': 1,
              'video_count': 3,
              'word_cover': {
                'url_list': ['https://example.com/hot-one.jpg'],
              },
            },
            {
              'word': '热门测试二',
              'hot_value': 920000,
              'position': 2,
              'discuss_video_count': 1,
            },
            {'word': '热门测试三', 'hot_value': 15000, 'position': 3},
          ],
          'trending_list': [
            {'word': '上升测试', 'video_count': 2},
            {'word': '上升测试二', 'discuss_video_count': 1},
          ],
        },
      });
    }
    if (request.url.path == '/aweme/v1/web/hot/search/video/list/') {
      return _json({
        'status_code': 0,
        'aweme_list': [_aweme('7372484719360687409', '热点相关视频')],
        'cursor': 1,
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

Widget _app(AppController controller) {
  return AppScope(
    controller: controller,
    child: const MaterialApp(home: HotBoardScreen()),
  );
}

void main() {
  testWidgets('完整热榜展示全部词条，并可进入热点详情', (tester) async {
    final requests = <Uri>[];
    final controller = await _controller(requests: requests);

    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();

    expect(find.text('抖音热榜'), findsNWidgets(2));
    expect(find.text('实时热榜 · 更新于 18:32'), findsOneWidget);
    expect(find.text('3 条'), findsOneWidget);
    expect(find.text('热门测试一'), findsOneWidget);
    expect(find.text('热门测试二'), findsOneWidget);
    expect(find.text('热门测试三'), findsOneWidget);
    expect(find.text('123万 热度 · 3 个视频'), findsOneWidget);
    expect(find.text('92万 热度 · 1 个视频'), findsOneWidget);
    expect(find.text('1.5万 热度'), findsOneWidget);

    final listRequests = requests
        .where((url) => url.path == '/aweme/v1/web/hot/search/list/')
        .toList();
    expect(listRequests, hasLength(1));

    await tester.tap(find.text('热门测试二'));
    await tester.pumpAndSettle();

    expect(find.text('热点详情'), findsOneWidget);
    expect(find.text('热点相关视频'), findsOneWidget);
    expect(find.byType(PostGridCard), findsOneWidget);
    expect(find.text('1 条'), findsOneWidget);
    expect(find.textContaining('需要登录'), findsNothing);

    final hotRequests = requests
        .where((url) => url.path == '/aweme/v1/web/hot/search/video/list/')
        .toList();
    expect(hotRequests.single.queryParameters['hotword'], '热门测试二');
    expect(hotRequests.single.queryParameters['offset'], '0');
    expect(find.text('实时热榜 · 更新于 18:32'), findsOneWidget);
    expect(find.text('实时热榜 · 第 2 / 3 条'), findsOneWidget);

    await tester.tap(find.text('下一条'));
    await tester.pumpAndSettle();

    expect(find.text('热门测试三'), findsOneWidget);
    expect(find.text('实时热榜 · 第 3 / 3 条'), findsOneWidget);
    final nextRequests = requests
        .where((url) => url.path == '/aweme/v1/web/hot/search/video/list/')
        .toList();
    expect(nextRequests.last.queryParameters['hotword'], '热门测试三');
  });

  testWidgets('上升热点榜单可切换并进入热点详情', (tester) async {
    final requests = <Uri>[];
    final controller = await _controller(requests: requests);

    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();

    expect(find.text('热榜 3'), findsOneWidget);
    expect(find.text('上升热点 2'), findsOneWidget);

    await tester.tap(find.text('上升热点 2'));
    await tester.pumpAndSettle();

    expect(find.text('实时上升热点 · 更新于 18:32'), findsOneWidget);
    expect(find.text('2 条'), findsOneWidget);
    expect(find.text('上升测试'), findsOneWidget);
    expect(find.text('上升测试二'), findsOneWidget);
    expect(find.text('热门测试一'), findsNothing);

    await tester.tap(find.text('上升测试'));
    await tester.pumpAndSettle();

    expect(find.text('热点详情'), findsOneWidget);
    expect(find.text('实时上升热点 · 更新于 18:32'), findsOneWidget);
    expect(find.text('实时上升热点 · 第 1 / 2 条'), findsOneWidget);
    final hotRequests = requests
        .where((url) => url.path == '/aweme/v1/web/hot/search/video/list/')
        .toList();
    expect(hotRequests.single.queryParameters['hotword'], '上升测试');

    await tester.tap(find.text('下一条'));
    await tester.pumpAndSettle();

    expect(find.text('上升测试二'), findsOneWidget);
    expect(find.text('实时上升热点 · 第 2 / 2 条'), findsOneWidget);
    final nextRequests = requests
        .where((url) => url.path == '/aweme/v1/web/hot/search/video/list/')
        .toList();
    expect(nextRequests.last.queryParameters['hotword'], '上升测试二');
  });
}
