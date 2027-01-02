import 'dart:collection';
import 'dart:convert';

import 'package:doudou/models/live_room.dart';
import 'package:doudou/services/douyin_signature.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/services/douyin_webview_bridge.dart';
import 'package:doudou/services/mobile_page_bridge.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeMobileBridge implements DouyinMobilePageBridge {
  final Queue<Map<String, dynamic>> replies = Queue();
  final List<Map<String, dynamic>> sent = [];
  final List<Map<String, dynamic>> liveComments = [];
  Map<String, dynamic>? liveReply;
  final List<Map<String, dynamic>> liveLikes = [];
  Map<String, dynamic>? liveLikeReply;
  bool presentResult = true;
  int presentCalls = 0;
  bool disposed = false;

  @override
  bool get isSupported => true;

  @override
  final ValueNotifier<bool> hostInModal = ValueNotifier(false);

  @override
  void Function(Map<String, String> cookies)? onCookiesExported;

  @override
  Future<Map<String, dynamic>> send({
    required String url,
    required String method,
    required bool write,
    String body = '',
    bool csrfDowngrade = false,
    String? verifyUrl,
    Map<String, String> cookies = const {},
  }) async {
    sent.add({'url': url, 'method': method, 'body': body, 'cookies': cookies});
    if (replies.isEmpty) {
      return {
        'http': 200,
        'code': 0,
        'text': jsonEncode({'status_code': 0}),
      };
    }
    return replies.removeFirst();
  }

  @override
  Future<Map<String, dynamic>> sendLiveComment({
    required String webRid,
    required String roomId,
    required String content,
    Map<String, String> cookies = const {},
  }) async {
    liveComments.add({
      'webRid': webRid,
      'roomId': roomId,
      'content': content,
      'cookies': cookies,
    });
    return liveReply ??
        {
          'ok': true,
          'message': {'id': 'live-1', 'nickname': '我', 'content': content},
        };
  }

  @override
  Future<Map<String, dynamic>> sendLiveLike({
    required String webRid,
    required String roomId,
    int count = 1,
    Map<String, String> cookies = const {},
  }) async {
    liveLikes.add({
      'webRid': webRid,
      'roomId': roomId,
      'count': count,
      'cookies': cookies,
    });
    return liveLikeReply ?? {'ok': true};
  }

  @override
  Future<Map<String, dynamic>> sendLiveGift({
    required String webRid,
    required String roomId,
    required String giftId,
    int giftCount = 1,
    Map<String, String> cookies = const {},
  }) async {
    liveLikes.add({
      'webRid': webRid,
      'roomId': roomId,
      'giftId': giftId,
      'giftCount': giftCount,
      'cookies': cookies,
    });
    return liveLikeReply ?? {'ok': true};
  }

  @override
  Future<bool> presentPage({
    String url = 'https://www.douyin.com/user/self',
    Map<String, String>? cookies,
    String title = '抖音网页登录 / 验证',
  }) async {
    presentCalls++;
    return presentResult;
  }

  @override
  Widget buildWebViewWidget() => const SizedBox.shrink();

  @override
  void dispose() {
    disposed = true;
    hostInModal.dispose();
  }
}

Map<String, dynamic> _pageJson(Object body) {
  return {'http': 200, 'code': 0, 'text': jsonEncode(body)};
}

http.Response _jsonResponse(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json'},
);

DouyinWebApi _apiWithDirectGuard(MockClient client) {
  return DouyinWebApi(
    client: client,
    signer: DouyinSigner(random: () => 0.5, clock: () => 1793923200000),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('内置 WebView 页面桥执行点赞，不发出直连写请求', () async {
    var directWrites = 0;
    final api = _apiWithDirectGuard(
      MockClient((request) async {
        if (request.url.path == '/aweme/v1/web/commit/item/digg/') {
          directWrites++;
        }
        if (request.url.path == '/webid' ||
            request.url.host == 'mcs.zijieapi.com') {
          return _jsonResponse({'e': 0, 'web_id': 'w1'});
        }
        return _jsonResponse({'status_code': 0});
      }),
    );
    addTearDown(api.close);
    final bridge = _FakeMobileBridge();
    api.mobilePageBridge = bridge;
    api.setUserCookie('ttwid=t1; sessionid=user-session');

    await api.likePost('7372484719360687401', true);

    expect(directWrites, 0);
    expect(bridge.sent, hasLength(1));
    final target = Uri.parse('${bridge.sent.single['url']}');
    expect(target.host, 'www-hj.douyin.com');
    expect(target.path, '/aweme/v1/web/commit/item/digg/');
    expect(Uri.splitQueryString('${bridge.sent.single['body']}'), {
      'aweme_id': '7372484719360687401',
      'item_type': '0',
      'type': '1',
    });
    expect((bridge.sent.single['cookies'] as Map)['sessionid'], 'user-session');
    expect(api.hasUserCookie, isTrue);
  });

  test('内置网页遇到滑块先让用户验证再重试一次', () async {
    final api = DouyinWebApi(
      client: MockClient((request) async => _jsonResponse({'web_id': 'w'})),
      signer: DouyinSigner(random: () => 0.5, clock: () => 1793923200000),
    );
    addTearDown(api.close);
    final bridge = _FakeMobileBridge()
      ..replies.add({'verify': true, 'http': 200})
      ..replies.add(_pageJson({'status_code': 0}));
    api.mobilePageBridge = bridge;
    api.setUserCookie('ttwid=t1; sessionid=user-session');

    await api.likePost('p1', true);
    expect(bridge.presentCalls, 1);
    expect(bridge.sent, hasLength(2));
    expect(api.hasUserCookie, isTrue);
  });

  test('用户未完成滑块时不进入写冷却，可立即重试', () async {
    final api = DouyinWebApi(
      client: MockClient((request) async => _jsonResponse({'web_id': 'w'})),
      signer: DouyinSigner(random: () => 0.5, clock: () => 1793923200000),
    );
    addTearDown(api.close);
    final bridge = _FakeMobileBridge()
      ..replies.add({'verify': true, 'http': 200})
      ..replies.add(_pageJson({'status_code': 0}))
      ..presentResult = false;
    api.mobilePageBridge = bridge;
    api.setUserCookie('ttwid=t1; sessionid=user-session');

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
    expect(api.writeCooldownUntil, isNull);

    bridge.presentResult = true;
    await api.likePost('p1', true);
    expect(bridge.presentCalls, 1, reason: '第二次没有弹验证直接成功');
  });

  test('内置网页 status 8 给出内置登录指引且不丢 Cookie', () async {
    final api = DouyinWebApi(
      client: MockClient((request) async => _jsonResponse({'web_id': 'w'})),
      signer: DouyinSigner(random: () => 0.5, clock: () => 1793923200000),
    );
    addTearDown(api.close);
    final bridge = _FakeMobileBridge()
      ..replies.add({'http': 200, 'code': 8, 'text': '{"status_code":8}'});
    api.mobilePageBridge = bridge;
    api.setUserCookie('ttwid=t1; sessionid=user-session');

    await expectLater(
      api.likePost('p1', true),
      throwsA(
        isA<DouyinApiException>()
            .having((e) => e.code, 'code', 'LOGIN_REQUIRED')
            .having((e) => e.message, 'message', contains('抖音网页登录与验证')),
      ),
    );
    expect(api.hasUserCookie, isTrue);
    expect(api.sessionCookieMap()['sessionid'], 'user-session');
  });

  test('AppController 在内置网页登录后同步并保存新的会话', () async {
    final client = MockClient(
      (request) async => _jsonResponse({'web_id': 'w'}),
    );
    final api = _apiWithDirectGuard(client);
    final bridge = _FakeMobileBridge();
    api.mobilePageBridge = bridge;
    final controller = AppController(api: api);
    addTearDown(controller.dispose);
    await controller.init();

    expect(controller.inAppPageBridge, same(bridge));
    bridge.onCookiesExported?.call({
      'sessionid': 'webview-session-new',
      'ttwid': 'web-ttwid',
    });
    await Future<void>.delayed(Duration.zero);

    expect(controller.hasCookie, isTrue);
    expect(controller.api.hasUserCookie, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('douyin_cookie'),
      contains('sessionid=webview-session-new'),
    );

    final completed = await controller.openInAppWebLogin();
    expect(completed, isTrue);
    expect(bridge.presentCalls, 1);
  });

  test('JS 任务脚本正确转义参数且通道消息可解析', () {
    final script = buildInAppPageTaskJs(
      requestId: 7,
      targetUrl: 'https://www-hj.douyin.com/path?a=1&b="x"',
      method: 'POST',
      body: 'aweme_id=123&text="hello"',
      csrfDowngrade: true,
    );
    expect(script, contains('window["DoudouPageBridge"]'));
    expect(script, contains('csrfDowngrade'));
    expect(script, contains('credentials'));

    final parsed = decodeChannelMessage(
      '{"id":7,"data":{"http":200,"code":0}}',
    );
    expect(parsed['id'], 7);
    expect((parsed['data'] as Map)['http'], 200);
  });

  test('内置 WebView 桥直播发言走房间页同源签名，不发页面服务请求', () async {
    var httpCalls = 0;
    final api = DouyinWebApi(
      client: MockClient((request) async {
        httpCalls++;
        return _jsonResponse({'status_code': 0});
      }),
      signer: DouyinSigner(random: () => 0.5, clock: () => 1793923200000),
    );
    addTearDown(api.close);
    final bridge = _FakeMobileBridge();
    api.mobilePageBridge = bridge;
    api.setUserCookie('ttwid=t1; sessionid=user-session');

    final sent = await api.sendLiveComment(
      const LiveRoom(
        id: '7000000000000000001',
        title: '直播间',
        webRid: '615189692839',
      ),
      ' 主播好 ',
    );

    expect(httpCalls, 0);
    expect(bridge.liveComments, hasLength(1));
    final call = bridge.liveComments.single;
    expect(call['webRid'], '615189692839');
    expect(call['roomId'], '7000000000000000001');
    expect(call['content'], '主播好');
    expect((call['cookies'] as Map)['sessionid'], 'user-session');
    expect(sent.id, 'live-1');
    expect(sent.content, '主播好');
  });

  test('内置 WebView 桥直播失败时透出抖音给出的原因', () async {
    final api = DouyinWebApi(
      client: MockClient((_) async => throw StateError('should not request')),
      signer: DouyinSigner(random: () => 0.5, clock: () => 1793923200000),
    );
    addTearDown(api.close);
    final bridge = _FakeMobileBridge()
      ..liveReply = {
        'ok': false,
        'code': 'LIVE_COMMENT_MUTED',
        'message': '你在这个直播间被禁言了',
      };
    api.mobilePageBridge = bridge;
    api.setUserCookie('ttwid=t1; sessionid=user-session');

    await expectLater(
      api.sendLiveComment(
        const LiveRoom(id: '7000000000000000001', title: '直播间', webRid: '615'),
        '你好',
      ),
      throwsA(
        isA<DouyinApiException>()
            .having((e) => e.code, 'code', 'LIVE_COMMENT_MUTED')
            .having((e) => e.message, 'message', '你在这个直播间被禁言了'),
      ),
    );
  });

  test('直播发言脚本正确转义参数并检查房间页路径与接口', () {
    final script = buildInAppLiveCommentJs(
      requestId: 9,
      webRid: '615189692839',
      roomId: '7001',
      content: '主播好"\n</script>',
    );
    expect(script, contains('window["DoudouPageBridge"]'));
    expect(script, contains('https://live.douyin.com'));
    expect(script, contains("'/webcast/room/chat/'"));
    expect(script, contains('withCredentials = true'));
    expect(script, contains('615189692839'));
    expect(script, contains('7001'));
    expect(script, contains(r'主播好\"\n</script>'));
  });

  test('直播发言回传解析对齐页面桥语义', () {
    final ok = parseInAppLiveCommentReply({
      'http': 200,
      'body': jsonEncode({
        'status_code': 0,
        'data': {
          'msg_id_str': '888',
          'content': '主播好呀',
          'user': {'nickname': '我自己'},
        },
      }),
    }, '主播好');
    expect(ok['ok'], isTrue);
    expect(ok['message'], {'id': '888', 'nickname': '我自己', 'content': '主播好呀'});

    final ready = parseInAppLiveCommentReply({
      'error': '直播间页面还没准备好，请稍后再试',
    }, '你好');
    expect(ready['code'], 'LIVE_PAGE_NOT_READY');

    final timeout = parseInAppLiveCommentReply({'http': 0, 'body': ''}, '你好');
    expect(timeout['code'], 'LIVE_COMMENT_UNCONFIRMED');

    final prompt = parseInAppLiveCommentReply({
      'http': 200,
      'body': jsonEncode({
        'status_code': 70001,
        'data': {'prompts': '评论太快了，歇一会再试'},
      }),
    }, '你好');
    expect(prompt['code'], 'LIVE_COMMENT_70001');
    expect(prompt['message'], '评论太快了，歇一会再试');

    final muted = parseInAppLiveCommentReply({
      'http': 200,
      'body': jsonEncode({'status_code': 50001}),
    }, '你好');
    expect(muted['code'], 'LIVE_COMMENT_MUTED');

    final needLogin = parseInAppLiveCommentReply({
      'http': 200,
      'body': jsonEncode({'status_code': 8}),
    }, '你好');
    expect(needLogin['ok'], isFalse);
    expect(needLogin['message'], contains('抖音网页登录与验证'));

    final badBody = parseInAppLiveCommentReply({
      'http': 200,
      'body': '<html>not json</html>',
    }, '你好');
    expect(badBody['code'], 'LIVE_COMMENT_UNCONFIRMED');
  });

  test('内置 WebView 桥点赞直播间走房间页签名，不发页面服务请求', () async {
    var httpCalls = 0;
    final api = DouyinWebApi(
      client: MockClient((request) async {
        httpCalls++;
        return _jsonResponse({'status_code': 0});
      }),
      signer: DouyinSigner(random: () => 0.5, clock: () => 1793923200000),
    );
    addTearDown(api.close);
    final bridge = _FakeMobileBridge();
    api.mobilePageBridge = bridge;
    api.setUserCookie('ttwid=t1; sessionid=user-session');

    await api.likeLiveRoom(
      const LiveRoom(
        id: '7000000000000000001',
        title: '直播间',
        webRid: '615189692839',
      ),
      count: 3,
    );

    expect(httpCalls, 0);
    expect(bridge.liveLikes, hasLength(1));
    final call = bridge.liveLikes.single;
    expect(call['webRid'], '615189692839');
    expect(call['roomId'], '7000000000000000001');
    expect(call['count'], 3);
    expect((call['cookies'] as Map)['sessionid'], 'user-session');
  });

  test('内置 WebView 桥点赞失败时透出抖音给出的原因', () async {
    final api = DouyinWebApi(
      client: MockClient((_) async => throw StateError('should not request')),
      signer: DouyinSigner(random: () => 0.5, clock: () => 1793923200000),
    );
    addTearDown(api.close);
    final bridge = _FakeMobileBridge()
      ..liveLikeReply = {
        'ok': false,
        'code': 'LIVE_LIKE_70001',
        'message': '操作太频繁，请稍后再试',
      };
    api.mobilePageBridge = bridge;
    api.setUserCookie('ttwid=t1; sessionid=user-session');

    await expectLater(
      api.likeLiveRoom(
        const LiveRoom(id: '7000000000000000001', title: '直播间', webRid: '615'),
      ),
      throwsA(
        isA<DouyinApiException>()
            .having((e) => e.code, 'code', 'LIVE_LIKE_70001')
            .having((e) => e.message, 'message', '操作太频繁，请稍后再试'),
      ),
    );
  });

  test('直播间点赞脚本携带表单参数、CSRF 头与房间信息', () {
    final script = buildInAppLiveLikeJs(
      requestId: 5,
      webRid: '615189692839',
      roomId: '7001',
      count: 3,
    );
    expect(script, contains('window["DoudouPageBridge"]'));
    expect(script, contains("'/webcast/room/like/'"));
    expect(script, contains("'x-secsdk-csrf-request'"));
    expect(script, contains("'x-ware-csrf-token'"));
    expect(script, contains("'x-secsdk-csrf-token'"));
    expect(script, contains("application/x-www-form-urlencoded"));
    expect(script, contains('615189692839'));
    expect(script, contains('7001'));
    expect(script, contains('String(likeCount)'));
  });

  test('直播间点赞回传解析与页面桥一致', () {
    final ok = parseInAppLiveLikeReply({
      'http': 200,
      'body': jsonEncode({'status_code': 0}),
    });
    expect(ok['ok'], isTrue);

    final ready = parseInAppLiveLikeReply({'error': '直播间页面还没准备好，请稍后再试'});
    expect(ready['code'], 'LIVE_PAGE_NOT_READY');

    final timeout = parseInAppLiveLikeReply({'http': 0, 'body': ''});
    expect(timeout['code'], 'LIVE_LIKE_UNCONFIRMED');

    final prompt = parseInAppLiveLikeReply({
      'http': 200,
      'body': jsonEncode({
        'status_code': 70001,
        'data': {'toast': '操作太频繁，请稍后再试'},
      }),
    });
    expect(prompt['code'], 'LIVE_LIKE_70001');
    expect(prompt['message'], '操作太频繁，请稍后再试');

    final generic = parseInAppLiveLikeReply({
      'http': 200,
      'body': jsonEncode({'status_code': 8}),
    });
    expect(generic['ok'], isFalse);
    expect(generic['code'], 'LIVE_LIKE_8');
    expect(generic['message'], contains('抖音未接受点赞（8）'));

    final badBody = parseInAppLiveLikeReply({
      'http': 200,
      'body': '<html>not json</html>',
    });
    expect(badBody['code'], 'LIVE_LIKE_UNCONFIRMED');
  });

  test('直播间送礼脚本携带礼物参数、CSRF 头与房间信息', () {
    final script = buildInAppLiveGiftJs(
      requestId: 7,
      webRid: '615189692839',
      roomId: '7001',
      giftId: '3',
      giftCount: 10,
    );
    expect(script, contains('window["DoudouPageBridge"]'));
    expect(script, contains("'/webcast/room/send_gift/'"));
    expect(script, contains("'x-secsdk-csrf-request'"));
    expect(script, contains('615189692839'));
    expect(script, contains('7001'));
    expect(script, contains('gift_id: giftID'));
    expect(script, contains('gift_count: String(giftCnt)'));
    expect(script, contains("gift_action: '1'"));
  });

  test('直播间送礼回传解析与页面桥一致', () {
    final ok = parseInAppLiveGiftReply({
      'http': 200,
      'body': jsonEncode({'status_code': 0}),
    });
    expect(ok['ok'], isTrue);

    final ready = parseInAppLiveGiftReply({'error': '直播间页面还没准备好，请稍后再试'});
    expect(ready['code'], 'LIVE_PAGE_NOT_READY');

    final timeout = parseInAppLiveGiftReply({'http': 0, 'body': ''});
    expect(timeout['code'], 'LIVE_GIFT_UNCONFIRMED');

    final prompt = parseInAppLiveGiftReply({
      'http': 200,
      'body': jsonEncode({
        'status_code': 70027,
        'data': {'toast': '抖币不足，请充值后重试'},
      }),
    });
    expect(prompt['code'], 'LIVE_GIFT_70027');
    expect(prompt['message'], '抖币不足，请充值后重试');

    final generic = parseInAppLiveGiftReply({
      'http': 200,
      'body': jsonEncode({'status_code': 8}),
    });
    expect(generic['ok'], isFalse);
    expect(generic['code'], 'LIVE_GIFT_8');
    expect(generic['message'], contains('抖音未接受送礼（8）'));
  });

  test('送礼走移动页面桥并携带礼物与房间信息', () async {
    final bridge = _FakeMobileBridge();
    final client = MockClient((request) async {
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
        return _jsonResponse({'e': 0, 'web_id': 'webid-123'});
      }
      return _jsonResponse({'status_code': 0, 'aweme_list': []});
    });
    final api = _apiWithDirectGuard(client);
    addTearDown(api.close);
    api.mobilePageBridge = bridge;
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    await api.sendLiveGift(
      const LiveRoom(id: '7001', title: '直播间', webRid: '615'),
      const LiveGift(
        id: '3',
        name: '玫瑰',
        diamondCount: 1,
        iconUrl: '',
      ),
      count: 10,
    );
    expect(bridge.liveLikes.single['webRid'], '615');
    expect(bridge.liveLikes.single['roomId'], '7001');
    expect(bridge.liveLikes.single['giftId'], '3');
    expect(bridge.liveLikes.single['giftCount'], 10);
    expect((bridge.liveLikes.single['cookies'] as Map)['sessionid'],
        'user-session');
  });

  test('礼物列表解析 gift_list 并忽略无效条目', () async {
    final client = MockClient((request) async {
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
        return _jsonResponse({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.host == 'live.douyin.com' &&
          request.url.path == '/webcast/gift/list/') {
        return _jsonResponse({
          'status_code': 0,
          'data': {
            'gift_list': [
              {
                'id': 3,
                'name': '玫瑰',
                'diamond_count': 1,
                'gift_icon': {
                  'url_list': ['https://example.com/gift3.png'],
                },
              },
              // 无 id 的条目应被忽略。
              {'name': '无效礼物'},
            ],
          },
        });
      }
      return http.Response('{}', 404);
    });
    final api = _apiWithDirectGuard(client);
    addTearDown(api.close);
    api.setUserCookie('ttwid=user-ttwid; sessionid=user-session');

    final gifts = await api.fetchLiveGifts(
      const LiveRoom(id: '7001', title: '直播间', webRid: '615'),
    );
    expect(gifts, hasLength(1));
    expect(gifts.single.id, '3');
    expect(gifts.single.name, '玫瑰');
    expect(gifts.single.diamondCount, 1);
    expect(gifts.single.iconUrl, 'https://example.com/gift3.png');
  });
}
