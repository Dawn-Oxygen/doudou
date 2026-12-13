import 'dart:convert';

import 'package:doudou/screens/topic_screen.dart';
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

Map<String, dynamic> _topic() => {
  'status_code': 0,
  'ch_info': {
    'cid': '1583473777833997',
    'cha_name': '茶啊二中',
    'desc': '《茶啊二中第四季》暖心归来，这里有老师恨铁不成钢的怒骂，也有同学间的支持与帮助。',
    'view_count': 8289256244,
    'user_count': 198677,
  },
};

Map<String, dynamic> _aweme() => {
  'aweme_id': '7372484719360687401',
  'desc': '话题作品',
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
  List<Uri>? requests,
}) async {
  SharedPreferences.setMockInitialValues({
    if (loggedIn) 'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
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
    if (request.url.path == '/aweme/v1/web/challenge/detail/') {
      return _json(_topic());
    }
    if (request.url.path == '/aweme/v1/web/challenge/aweme/') {
      return _json({
        'status_code': 0,
        'aweme_list': [_aweme()],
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
    child: const MaterialApp(
      home: TopicScreen(topicId: '1583473777833997', fallbackName: '茶啊二中'),
    ),
  );
}

void main() {
  testWidgets('话题页匿名展示资料与热度，并提示作品列表需要登录', (tester) async {
    final requests = <Uri>[];
    final controller = await _controller(requests: requests);

    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();

    expect(find.text('# 茶啊二中'), findsOneWidget);
    expect(find.text('抖音话题 · 公开资料'), findsOneWidget);
    expect(find.textContaining('暖心归来'), findsOneWidget);
    expect(find.text('82.9亿 次播放'), findsOneWidget);
    expect(find.text('20万 人参与'), findsOneWidget);
    expect(find.text('前往设置登录'), findsOneWidget);
    expect(
      requests.where((url) => url.path == '/aweme/v1/web/challenge/aweme/'),
      isEmpty,
    );
  });

  testWidgets('登录后话题页展示作品网格', (tester) async {
    final requests = <Uri>[];
    final controller = await _controller(loggedIn: true, requests: requests);

    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();

    expect(find.byType(PostGridCard), findsOneWidget);
    expect(find.text('1 条'), findsOneWidget);
    final topicVideos = requests
        .where((url) => url.path == '/aweme/v1/web/challenge/aweme/')
        .toList();
    expect(topicVideos.single.queryParameters['ch_id'], '1583473777833997');
  });
}
