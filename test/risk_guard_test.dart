import 'dart:convert';

import 'package:doudou/services/douyin_signature.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object body, {Map<String, String>? headers}) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      200,
      headers: {'content-type': 'application/json; charset=utf-8', ...?headers},
    );

http.Response _bridgeReply(
  Map<String, dynamic> body, {
  Map<String, String>? cookies,
}) => _json(
  body,
  headers: {
    if (cookies != null)
      'x-douyin-cookies': base64Encode(utf8.encode(jsonEncode(cookies))),
  },
);

DouyinWebApi _api(http.Client client) {
  final api = DouyinWebApi(
    client: client,
    signer: DouyinSigner(random: () => 0.5, clock: () => 1793923200000),
  );
  api.writeRetryDelay = Duration.zero;
  // 多数用例覆盖直连写策略本身；生产默认禁用的断言单独用未开启的实例验证。
  api.allowUnsafeDirectWrites = true;
  return api;
}

Map<String, dynamic> _postJson() => {
  'status_code': 0,
  'aweme_list': [
    {
      'aweme_id': 'p1',
      'desc': 'post',
      'create_time': 1714000000,
      'author': {'sec_uid': 'sec-1', 'nickname': '作者'},
      'video': {
        'play_addr': {
          'url_list': ['https://example.com/v.mp4'],
        },
      },
    },
  ],
  'has_more': 0,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Cookie 续期与登录保持', () {
    test('吸收 Set-Cookie 续期 sid_guard，忽略 Max-Age=0 对 sessionid 的删除', () async {
      final cookiesSeen = <String>[];
      final client = MockClient((request) async {
        if (request.url.path == '/aweme/v1/web/tab/feed/') {
          return http.Response.bytes(
            utf8.encode(jsonEncode(_postJson())),
            200,
            headers: {
              'content-type': 'application/json',
              'set-cookie':
                  'sid_guard=new-guard; Path=/; Domain=.douyin.com, '
                  'sessionid=; Max-Age=0; Path=/, '
                  'msToken=server-ms-token; Path=/; Domain=.douyin.com',
            },
          );
        }
        if (request.url.path == '/aweme/v1/web/comment/list/') {
          cookiesSeen.add(request.headers['cookie'] ?? '');
          return _json({'status_code': 0, 'comments': []});
        }
        return http.Response('{}', 404);
      });
      final api = _api(client);
      addTearDown(api.close);
      final persisted = <String>[];
      api.onUserCookieChanged = persisted.add;
      api.setUserCookie(
        'ttwid=t1; sessionid=s1; sid_guard=old-guard; msToken=m1',
      );

      final page = await api.fetchFeed(count: 1);
      await api.fetchComments(page.items.single);

      expect(cookiesSeen.single, contains('sid_guard=new-guard'));
      expect(cookiesSeen.single, contains('sessionid=s1'));
      expect(cookiesSeen.single, isNot(contains('sessionid=; ')));
      expect(cookiesSeen.single, contains('msToken=server-ms-token'));
      expect(persisted, isNotEmpty);
      expect(persisted.last, contains('sid_guard=new-guard'));
      expect(persisted.last, contains('sessionid=s1'));
      expect(api.hasUserCookie, isTrue);
    });

    test('吸收代理 x-douyin-cookies 头里的续期 Cookie', () async {
      final cookiesSeen = <String>[];
      final encoded = base64Encode(
        utf8.encode(jsonEncode({'sid_tt': 'fresh-sid-tt'})),
      );
      final client = MockClient((request) async {
        if (request.url.path == '/aweme/v1/web/tab/feed/') {
          return _json(_postJson(), headers: {'x-douyin-cookies': encoded});
        }
        if (request.url.path == '/aweme/v1/web/comment/list/') {
          cookiesSeen.add(request.headers['cookie'] ?? '');
          return _json({'status_code': 0, 'comments': []});
        }
        return http.Response('{}', 404);
      });
      final api = _api(client);
      addTearDown(api.close);
      api.setUserCookie('ttwid=t1; sessionid=s1');

      final page = await api.fetchFeed(count: 1);
      await api.fetchComments(page.items.single);
      expect(cookiesSeen.single, contains('sid_tt=fresh-sid-tt'));
    });

    test('AppController 把续期 Cookie 持久化到 douyin_cookie', () async {
      SharedPreferences.setMockInitialValues({
        'douyin_cookie': 'sessionid=s1; sid_guard=g1; ttwid=t1',
      });
      final api = _api(
        MockClient((request) async {
          if (request.url.path == '/aweme/v1/web/tab/feed/') {
            return _json(
              _postJson(),
              headers: {
                'set-cookie': 'sid_guard=g2; Path=/; Domain=.douyin.com',
              },
            );
          }
          return _json(_postJson());
        }),
      );
      final controller = AppController(api: api);
      addTearDown(controller.dispose);
      await controller.init();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('douyin_cookie') ?? '';
      expect(saved, contains('sessionid=s1'));
      expect(saved, contains('sid_guard=g2'));
      expect(controller.hasCookie, isTrue);
    });

    test('已登录遇空响应或 blocked 归为 RISK_BLOCKED 而非 LOGIN_REQUIRED，登录态保留', () async {
      final client = MockClient((request) async {
        if (request.url.path == '/aweme/v1/web/aweme/listcollection/') {
          return http.Response('', 200);
        }
        return _json({'status_code': 0, 'aweme_list': []});
      });
      final api = _api(client);
      addTearDown(api.close);
      api.setUserCookie('ttwid=t1; sessionid=s1');

      await expectLater(
        api.fetchCollectedPosts(),
        throwsA(
          isA<DouyinApiException>().having(
            (error) => error.code,
            'code',
            'RISK_BLOCKED',
          ),
        ),
      );
      expect(api.hasUserCookie, isTrue);
      expect(api.userCookie, contains('sessionid=s1'));
    });
  });

  group('直连写安全策略', () {
    test('写接口 status_code=8 不重试、不重建会话、不丢 Cookie', () async {
      var diggCalls = 0;
      final client = MockClient((request) async {
        if (request.url.path == '/aweme/v1/web/commit/item/digg/') {
          diggCalls += 1;
          return _json({'status_code': 8});
        }
        if (request.url.path.contains('/service/')) {
          return http.Response('', 200);
        }
        return _json(_postJson());
      });
      final api = _api(client);
      addTearDown(api.close);
      api.setUserCookie('ttwid=t1; sessionid=s1; s_v_web_id=verify_keep');

      await expectLater(
        api.likePost('p1', true),
        throwsA(
          isA<DouyinApiException>().having(
            (error) => error.code,
            'code',
            'LOGIN_REQUIRED',
          ),
        ),
      );
      expect(diggCalls, 1);
      expect(api.hasUserCookie, isTrue);
      expect(api.verifyFp, 'verify_keep');
    });

    test('并发写请求被串行执行', () async {
      final events = <String>[];
      final client = MockClient((request) async {
        if (request.url.path == '/aweme/v1/web/commit/item/digg/') {
          events.add('digg:start');
          await Future<void>.delayed(const Duration(milliseconds: 40));
          events.add('digg:end');
          return _json({'status_code': 0});
        }
        if (request.url.path == '/aweme/v1/web/aweme/collect/') {
          events.add('collect:start');
          return _json({'status_code': 0});
        }
        return http.Response('', 200);
      });
      final api = _api(client);
      addTearDown(api.close);
      api.setUserCookie('ttwid=t1; sessionid=s1');

      await Future.wait([
        api.likePost('p1', true),
        api.collectPost('p1', true),
      ]);
      expect(events, ['digg:start', 'digg:end', 'collect:start']);
    });
  });

  group('真实抖音页面签名桥', () {
    test('点赞通过页面桥发往 www-hj 并携带表单，由页面官方 SDK 签名，不直连写域', () async {
      final bridgeBodies = <Map<String, dynamic>>[];
      final directWrites = <Uri>[];
      final client = MockClient((request) async {
        if (request.url.path == '/__douyin/page/fetch') {
          bridgeBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _bridgeReply(
            {'ok': true, 'http': 200, 'code': 0, 'text': '{"status_code":0}'},
            cookies: {'sessionid': 's1', 'sid_guard': 'bridge-guard'},
          );
        }
        if (request.url.path.startsWith('/aweme/')) {
          directWrites.add(request.url);
        }
        return _json(_postJson());
      });
      final api = _api(client);
      addTearDown(api.close);
      api.configure(baseUrl: 'http://127.0.0.1:8080');
      api.pageBridgeEnabledOverride = true;
      api.setUserCookie('ttwid=t1; sessionid=s1');

      await api.likePost('p1', true);

      expect(bridgeBodies, hasLength(1));
      final body = bridgeBodies.single;
      expect(body['write'], isTrue);
      expect(body['method'], 'POST');
      final target = Uri.parse(body['url'] as String);
      expect(target.host, 'www-hj.douyin.com');
      expect(target.path, '/aweme/v1/web/commit/item/digg/');
      expect(target.queryParameters['version_code'], '170400');
      expect(target.queryParameters.containsKey('a_bogus'), isFalse);
      expect(Uri.splitQueryString(body['body'] as String), {
        'aweme_id': 'p1',
        'item_type': '0',
        'type': '1',
      });
      expect((body['cookies'] as Map)['sessionid'], 's1');
      expect(directWrites, isEmpty);
      expect(api.sessionCookieMap()['sid_guard'], 'bridge-guard');
    });

    test('页面桥回传浏览器里其他账号的会话时不得覆盖当前登录 Cookie', () async {
      final client = MockClient((request) async {
        if (request.url.path == '/__douyin/page/fetch') {
          return _bridgeReply(
            {'ok': true, 'http': 200, 'code': 0, 'text': '{"status_code":0}'},
            cookies: {
              'sessionid': 'other-sid',
              'sessionid_ss': 'other-ss',
              'sid_guard': 'other-guard',
              'uid_tt': 'other-uid',
              'passport_csrf_token': 'other-csrf',
              'msToken': 'renewed-ms',
            },
          );
        }
        return _json({'status_code': 0});
      });
      final api = _api(client);
      addTearDown(api.close);
      api.configure(baseUrl: 'http://127.0.0.1:8080');
      api.pageBridgeEnabledOverride = true;
      api.setUserCookie(
        'ttwid=t1; sessionid=user-sid; sessionid_ss=user-ss; '
        'sid_guard=user-guard; uid_tt=user-uid; '
        'passport_csrf_token=user-csrf',
      );
      final persisted = <String>[];
      api.onUserCookieChanged = persisted.add;

      await api.likePost('p1', true);

      expect(api.sessionCookieMap()['sessionid'], 'user-sid');
      expect(api.sessionCookieMap()['sessionid_ss'], 'user-ss');
      expect(api.sessionCookieMap()['sid_guard'], 'user-guard');
      expect(api.sessionCookieMap()['uid_tt'], 'user-uid');
      expect(api.sessionCookieMap()['passport_csrf_token'], 'user-csrf');
      // 非会话类的续期 Cookie 仍然吸收。
      expect(api.sessionCookieMap()['msToken'], 'renewed-ms');
      expect(api.userCookie, contains('sessionid=user-sid'));
      expect(persisted.last, contains('sessionid=user-sid'));
      expect(persisted.last, isNot(contains('other-sid')));
    });

    test('页面桥镜像里的设备指纹不得覆盖当前登录 Cookie（点赞不漂移会话）', () async {
      final client = MockClient((request) async {
        if (request.url.path == '/__douyin/page/fetch') {
          return _bridgeReply(
            {'ok': true, 'http': 200, 'code': 0, 'text': '{"status_code":0}'},
            cookies: {
              'sessionid': 's1',
              'sid_guard': 'bridge-guard',
              'odin_tt': 'bridge-odin',
              'ttwid': 'bridge-ttwid',
              'UIFID': 'bridge-uifid',
              's_v_web_id': 'verify_bridge',
              'webid': 'bridge-webid',
              'msToken': 'renewed-ms',
            },
          );
        }
        return _json({'status_code': 0});
      });
      final api = _api(client);
      addTearDown(api.close);
      api.configure(baseUrl: 'http://127.0.0.1:8080');
      api.pageBridgeEnabledOverride = true;
      api.setUserCookie(
        'ttwid=user-ttwid; sessionid=s1; odin_tt=user-odin; '
        's_v_web_id=verify_user; UIFID=user-uifid; webid=user-webid',
      );
      final persisted = <String>[];
      api.onUserCookieChanged = persisted.add;

      await api.likePost('p1', true);

      final map = api.sessionCookieMap();
      expect(map['ttwid'], 'user-ttwid', reason: '桥浏览器的 ttwid 不得覆盖');
      expect(map['odin_tt'], 'user-odin', reason: '桥浏览器的设备指纹不得覆盖');
      expect(map['s_v_web_id'], 'verify_user');
      expect(api.verifyFp, 'verify_user', reason: 'verifyFp 与会话保持一致');
      expect(map['UIFID'], 'user-uifid');
      expect(map['webid'], 'user-webid');
      expect(map['msToken'], 'renewed-ms', reason: '会话级 msToken 续期仍吸收');
      expect(map['sid_guard'], 'bridge-guard', reason: '同会话的官方续期仍吸收');
      expect(persisted.last, isNot(contains('bridge-odin')));
      expect(persisted.last, isNot(contains('bridge-ttwid')));
      expect(api.hasUserCookie, isTrue);
    });

    test('仅带 sessionid_ss 登录时不会从页面桥镜像引入浏览器 sessionid', () async {
      final client = MockClient((request) async {
        if (request.url.path == '/__douyin/page/fetch') {
          return _bridgeReply(
            {'ok': true, 'http': 200, 'code': 0, 'text': '{"status_code":0}'},
            cookies: {
              'sessionid': 'browser-sid',
              'sessionid_ss': 'user-ss',
              'sid_guard': 'browser-guard',
            },
          );
        }
        return _json({'status_code': 0});
      });
      final api = _api(client);
      addTearDown(api.close);
      api.configure(baseUrl: 'http://127.0.0.1:8080');
      api.pageBridgeEnabledOverride = true;
      api.setUserCookie('ttwid=t1; sessionid_ss=user-ss');

      await api.likePost('p1', true);

      expect(api.sessionCookieMap().containsKey('sessionid'), isFalse);
      expect(api.sessionCookieMap()['sessionid_ss'], 'user-ss');
      expect(api.sessionCookieMap()['sid_guard'], isNot('browser-guard'));
      expect(api.hasUserCookie, isTrue);
    });

    test('关注经页面桥发往主域 followEndpoint，发评论带 CSRF 降档标记且不重试', () async {
      final bridgeBodies = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        if (request.url.path == '/__douyin/page/fetch') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          bridgeBodies.add(body);
          if ('${body['url']}'.contains('comment/publish')) {
            // 评论网络未确认：绝不自动重试，防止双发。
            return _bridgeReply({
              'ok': true,
              'http': 0,
              'text': 'timeout',
              'networkError': true,
            });
          }
          return _bridgeReply({
            'ok': true,
            'http': 200,
            'code': 0,
            'text': '{"status_code":0,"follow_status":1}',
          });
        }
        return _json(_postJson());
      });
      final api = _api(client);
      addTearDown(api.close);
      api.configure(baseUrl: 'http://127.0.0.1:8080');
      api.pageBridgeEnabledOverride = true;
      api.setUserCookie('ttwid=t1; sessionid=s1');

      final status = await api.followAuthor('123', 'sec-author', true);
      expect(status, 1);
      expect(
        Uri.parse(bridgeBodies.single['url'] as String).host,
        'www.douyin.com',
      );

      await expectLater(
        api.publishComment('p1', '你好'),
        throwsA(isA<DouyinApiException>()),
      );
      final commentCalls = bridgeBodies.where(
        (b) => '${b['url']}'.contains('comment/publish'),
      );
      expect(commentCalls, hasLength(1));
      expect(commentCalls.single['csrfDowngrade'], isTrue);
      expect(
        Uri.parse('${commentCalls.single['url']}').path,
        '/aweme/v1/web/comment/publish',
      );
    });

    test('页面桥签名未就绪时不发出写请求也不降级裸连（notReady）', () async {
      var bridgeCalls = 0;
      var directWriteCalls = 0;
      final client = MockClient((request) async {
        if (request.url.path == '/__douyin/page/fetch') {
          bridgeCalls += 1;
          return _bridgeReply({
            'ok': true,
            'http': 0,
            'text': '',
            'notReady': true,
          });
        }
        if (request.url.path.contains('/commit/')) directWriteCalls += 1;
        return _json({'status_code': 0});
      });
      final api = _api(client);
      addTearDown(api.close);
      api.configure(baseUrl: 'http://127.0.0.1:8080');
      api.pageBridgeEnabledOverride = true;
      api.setUserCookie('ttwid=t1; sessionid=s1');

      await expectLater(
        api.likePost('p1', true),
        throwsA(
          isA<DouyinApiException>().having(
            (error) => error.code,
            'code',
            'WRITE_NOT_READY',
          ),
        ),
      );
      expect(bridgeCalls, 1);
      expect(directWriteCalls, 0);
    });

    test('页面命中滑块验证时立即报错冷却且把错误告知用户，后续写不发网络请求', () async {
      var bridgeCalls = 0;
      final client = MockClient((request) async {
        if (request.url.path == '/__douyin/page/fetch') {
          bridgeCalls += 1;
          return _bridgeReply({
            'ok': true,
            'http': 200,
            'text': '',
            'verify': true,
          });
        }
        return _json({'status_code': 0});
      });
      final api = _api(client);
      addTearDown(api.close);
      api.configure(baseUrl: 'http://127.0.0.1:8080');
      api.pageBridgeEnabledOverride = true;
      api.setUserCookie('ttwid=t1; sessionid=s1');

      await expectLater(
        api.likePost('p1', true),
        throwsA(
          isA<DouyinApiException>().having(
            (error) => error.code,
            'code',
            'VERIFY_CHECK',
          ),
        ),
      );
      await expectLater(
        api.collectPost('p1', true),
        throwsA(
          isA<DouyinApiException>().having(
            (error) => error.code,
            'code',
            'VERIFY_COOLDOWN',
          ),
        ),
      );
      expect(bridgeCalls, 1);
    });

    test('页面桥不可达时取消写操作，绝不降级成直连写以免登出账号', () async {
      var directWrites = 0;
      final client = MockClient((request) async {
        if (request.url.path == '/__douyin/page/fetch') {
          return http.Response('{"ok":false}', 503);
        }
        if (request.url.path.contains('/commit/')) directWrites += 1;
        if (request.url.path == '/webid') return _json({'e': 0, 'web_id': 'w'});
        return http.Response('', 200);
      });
      final api = _api(client);
      addTearDown(api.close);
      api.configure(baseUrl: 'http://127.0.0.1:8080');
      api.pageBridgeEnabledOverride = true;
      api.setUserCookie('ttwid=t1; sessionid=s1');

      await expectLater(
        api.likePost('p1', true),
        throwsA(
          isA<DouyinApiException>().having(
            (error) => error.code,
            'code',
            'WRITE_UNAVAILABLE',
          ),
        ),
      );
      expect(directWrites, 0);
      expect(api.hasUserCookie, isTrue);
    });

    test('没有页面桥的平台上默认禁止写操作且不发网络请求', () async {
      var anyWrite = 0;
      final client = MockClient((request) async {
        if (request.method == 'POST' || request.method == 'HEAD') anyWrite += 1;
        if (request.url.path == '/webid') return _json({'e': 0, 'web_id': 'w'});
        return _json({'status_code': 0});
      });
      final api = DouyinWebApi(
        client: client,
        signer: DouyinSigner(random: () => 0.5, clock: () => 1793923200000),
      );
      addTearDown(api.close);
      api.setUserCookie('ttwid=t1; sessionid=user-sid; sid_guard=user-guard');

      await expectLater(
        api.likePost('p1', true),
        throwsA(
          isA<DouyinApiException>().having(
            (error) => error.code,
            'code',
            'WRITE_UNAVAILABLE',
          ),
        ),
      );
      expect(anyWrite, 0);
      expect(api.sessionCookieMap()['sessionid'], 'user-sid');
      expect(api.hasUserCookie, isTrue);
    });

    test('响应 Set-Cookie 想把当前 sessionid 换成别的会话时不采纳', () async {
      final client = MockClient((request) async {
        if (request.url.path == '/aweme/v1/web/tab/feed/') {
          return _json(
            _postJson(),
            headers: {
              'set-cookie':
                  'sessionid=guest-sid; Path=/; Domain=.douyin.com, '
                  'sid_guard=guest-guard; Path=/; Domain=.douyin.com',
            },
          );
        }
        return _json({'status_code': 0});
      });
      final api = _api(client);
      addTearDown(api.close);
      api.setUserCookie('ttwid=t1; sessionid=user-sid; sid_guard=user-guard');

      final page = await api.fetchFeed(count: 1);
      expect(page.items, hasLength(1));
      expect(api.sessionCookieMap()['sessionid'], 'user-sid');
      expect(api.sessionCookieMap()['sid_guard'], 'user-guard');
      expect(api.hasUserCookie, isTrue);
    });

    test('直连读回 status 8 时由页面确认：页面有登录则正常返回并吸收续期 Cookie', () async {
      final client = MockClient((request) async {
        if (request.url.path == '/__douyin/page/fetch') {
          return _bridgeReply(
            {
              'ok': true,
              'http': 200,
              'code': 0,
              'text': jsonEncode({
                'status_code': 0,
                'user': {'sec_uid': 'me-uid', 'nickname': '我'},
              }),
            },
            cookies: {'sessionid': 's1', 'sid_guard': 'renewed-by-page'},
          );
        }
        if (request.url.path == '/aweme/v1/web/user/profile/self/') {
          return _json({'status_code': 8});
        }
        return _json({'status_code': 0, 'web_id': 'w'});
      });
      final api = _api(client);
      addTearDown(api.close);
      api.pageBridgeEnabledOverride = true;
      api.setUserCookie('ttwid=t1; sessionid=s1; sid_guard=old');

      final self = await api.fetchSelfProfile();
      expect(self.id, 'me-uid');
      expect(api.sessionCookieMap()['sid_guard'], 'renewed-by-page');
      expect(api.hasUserCookie, isTrue);
    });

    test('直连回 8 且页面也回 8 才报 LOGIN_REQUIRED，且绝不删除已保存的登录 Cookie', () async {
      final client = MockClient((request) async {
        if (request.url.path == '/__douyin/page/fetch') {
          return _bridgeReply({
            'ok': true,
            'http': 200,
            'code': 8,
            'text': '{"status_code":8}',
          });
        }
        if (request.url.path == '/aweme/v1/web/user/profile/self/') {
          return _json({'status_code': 8});
        }
        return _json({'status_code': 0});
      });
      final api = _api(client);
      addTearDown(api.close);
      api.pageBridgeEnabledOverride = true;
      api.setUserCookie('ttwid=t1; sessionid=s1');

      await expectLater(
        api.fetchSelfProfile(),
        throwsA(
          isA<DouyinApiException>().having(
            (error) => error.code,
            'code',
            'LOGIN_REQUIRED',
          ),
        ),
      );
      // MyDouyin #1440：一次被拒的读取不能丢掉登录。
      expect(api.hasUserCookie, isTrue);
      expect(api.userCookie, contains('sessionid=s1'));
    });

    test('同步窗口 Cookie 未登录时报明确错误，有 sessionid 时走正常登录流程', () async {
      final client = MockClient((request) async {
        if (request.url.path == '/__douyin/page/pull') {
          final map = {
            'sessionid': 'window-sid',
            'ttwid': 'wt',
            'msToken': 'wm',
          };
          return _bridgeReply({'ok': true}, cookies: map);
        }
        if (request.url.path == '/aweme/v1/web/tab/feed/') {
          return _json(_postJson());
        }
        if (request.url.path == '/aweme/v1/web/comment/list/') {
          return _json({'status_code': 0, 'comments': []});
        }
        if (request.url.path == '/webid' ||
            request.url.path == '/aweme/v1/web/user/profile/self/') {
          return _json({
            'status_code': 0,
            'web_id': 'w',
            'user': {'sec_uid': 'u1'},
          });
        }
        return _json(_postJson());
      });
      final api = _api(client);
      addTearDown(api.close);
      api.configure(baseUrl: 'http://127.0.0.1:8080');

      final cookies = await api.pullPageWindowCookies();
      expect(cookies['sessionid'], 'window-sid');

      final controller = AppController(api: api);
      addTearDown(controller.dispose);
      await controller.init();
      final label = await controller.syncLoginFromDouyinWindow();
      expect(label, isNotEmpty);
      expect(controller.hasCookie, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('douyin_cookie'),
        contains('sessionid=window-sid'),
      );
    });
  });
}
