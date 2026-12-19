import 'dart:convert';

import 'package:doudou/screens/hotspot_screen.dart';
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
    if (request.url.path == '/aweme/v1/web/hot/search/video/list/') {
      return _json({
        'status_code': 0,
        'aweme_list': [
          _aweme('7372484719360687401', '热点视频一'),
          _aweme('7372484719360687402', '热点视频二'),
        ],
        'cursor': 12,
        'has_more': 0,
      });
    }
    if (request.url.path == '/aweme/v1/web/general/search/single/') {
      return _json({
        'status_code': 0,
        'data': [
          {'aweme_info': _aweme('7372484719360687403', '搜索结果视频')},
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

Widget _app(AppController controller) {
  return AppScope(
    controller: controller,
    child: MaterialApp(
      home: HotspotScreen(
        item: const {
          'rank': 2,
          'word': '测试热点',
          'hot_value': 1234567,
          'view_count': 90000,
          'discuss_video_count': 8,
        },
        word: '测试热点',
      ),
    ),
  );
}

void main() {
  testWidgets('热点详情展示热度数据与公开视频，并可进入相关搜索', (tester) async {
    final requests = <Uri>[];
    final controller = await _controller(requests: requests);

    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();

    expect(find.text('测试热点'), findsOneWidget);
    expect(find.text('123万 热度'), findsOneWidget);
    expect(find.text('9万 次浏览'), findsOneWidget);
    expect(find.text('8 个相关视频'), findsOneWidget);
    expect(find.byType(PostGridCard), findsNWidgets(2));
    expect(find.text('2 条'), findsOneWidget);
    final hotRequests = requests
        .where((url) => url.path == '/aweme/v1/web/hot/search/video/list/')
        .toList();
    expect(hotRequests.single.queryParameters['hotword'], '测试热点');

    await tester.tap(find.byTooltip('搜索相关内容'));
    await tester.pumpAndSettle();
    expect(find.textContaining('需要登录'), findsNothing);
    expect(find.text('搜索结果视频'), findsOneWidget);
    expect(find.text('1 条'), findsOneWidget);
  });

  testWidgets('可在榜单内连续切换上一条与下一条', (tester) async {
    final requests = <Uri>[];
    final controller = await _controller(requests: requests);
    final board = [
      {
        'word': '测试热点',
        'hot_value': 1234567,
        'active_time': '2026-11-21 18:32:08',
      },
      {'word': '下一条热点', 'hot_value': 900000},
      {'word': '最后一条热点', 'hot_value': 100},
    ];

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: MaterialApp(
          home: HotspotScreen(
            item: board.first,
            word: '测试热点',
            board: board,
            boardTitle: '实时热榜',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('实时热榜 · 更新于 18:32'), findsOneWidget);
    expect(find.text('实时热榜 · 第 1 / 3 条'), findsOneWidget);
    expect(find.text('测试热点'), findsOneWidget);

    await tester.tap(find.text('下一条'));
    await tester.pumpAndSettle();

    expect(find.text('下一条热点'), findsOneWidget);
    expect(find.text('实时热榜 · 第 2 / 3 条'), findsOneWidget);
    var hotRequests = requests
        .where((url) => url.path == '/aweme/v1/web/hot/search/video/list/')
        .toList();
    expect(hotRequests.last.queryParameters['hotword'], '下一条热点');

    await tester.tap(find.text('下一条'));
    await tester.pumpAndSettle();

    expect(find.text('最后一条热点'), findsOneWidget);
    expect(find.text('实时热榜 · 第 3 / 3 条'), findsOneWidget);
    hotRequests = requests
        .where((url) => url.path == '/aweme/v1/web/hot/search/video/list/')
        .toList();
    expect(hotRequests.last.queryParameters['hotword'], '最后一条热点');
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '下一条'))
          .onPressed,
      isNull,
    );

    await tester.tap(find.text('上一条'));
    await tester.pumpAndSettle();

    expect(find.text('下一条热点'), findsOneWidget);
    expect(find.text('实时热榜 · 第 2 / 3 条'), findsOneWidget);
  });
}
