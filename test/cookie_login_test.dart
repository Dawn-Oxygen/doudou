import 'dart:convert';

import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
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
  'aweme_id': 'cookie-login-post',
  'desc': '登录后的推荐',
  'create_time': 1714000000,
  'author': {
    'sec_uid': 'author-cookie',
    'nickname': '作者',
    'avatar_thumb': {
      'url_list': ['https://example.com/avatar.jpg'],
    },
  },
  'video': {
    'play_addr': {
      'url_list': ['https://example.com/video.mp4'],
    },
    'cover': {
      'url_list': ['https://example.com/cover.jpg'],
    },
    'duration': 8000,
  },
  'statistics': {'digg_count': 1, 'comment_count': 2},
};

AppController _controller() => AppController(
  api: DouyinWebApi(
    client: MockClient((request) async {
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
      if (request.url.path == '/aweme/v1/web/tab/feed/') {
        return _json({
          'status_code': 0,
          'aweme_list': [_aweme()],
          'has_more': 0,
        });
      }
      return http.Response('{}', 404);
    }),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('cURL 形式的内容会被自动解析为 Cookie 并持久化', () async {
    final controller = _controller();
    addTearDown(controller.dispose);
    await controller.init();

    const raw =
        "curl 'https://www.douyin.com/aweme/v1/web/tab/feed/' \\\n"
        "  -H 'accept: */*' \\\n"
        "  -H 'cookie: sessionid=abc123; ttwid=tt; odin_tt=odin' \\\n"
        "  -H 'user-agent: Chrome'";
    await controller.loginWithCookie(raw);

    expect(controller.hasCookie, isTrue);
    final preferences = await SharedPreferences.getInstance();
    expect(
      preferences.getString('douyin_cookie'),
      'sessionid=abc123; ttwid=tt; odin_tt=odin',
    );
  });

  test('无法识别的文本不会写入登录态', () async {
    final controller = _controller();
    addTearDown(controller.dispose);
    await controller.init();

    await expectLater(
      controller.loginWithCookie('这里没有任何 Cookie 内容'),
      throwsA(isA<DouyinApiException>()),
    );
    expect(controller.hasCookie, isFalse);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('douyin_cookie'), isNull);
  });
}
