import 'dart:convert';

import 'package:doudou/models/im_models.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/services/douyin_im_api.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

List<int> _varint(int value) {
  final out = <int>[];
  var current = value;
  do {
    var byte = current & 0x7F;
    current >>= 7;
    if (current != 0) byte |= 0x80;
    out.add(byte);
  } while (current != 0);
  return out;
}

List<int> _fieldInt(int field, int value) => [
  ..._varint(field << 3),
  ..._varint(value),
];

List<int> _fieldBytes(int field, List<int> data) => [
  ..._varint((field << 3) | 2),
  ..._varint(data.length),
  ...data,
];

List<int> _fieldString(int field, String value) =>
    _fieldBytes(field, utf8.encode(value));

Map<int, List<Object>> _decode(List<int> data) {
  final fields = <int, List<Object>>{};
  var offset = 0;
  int readVarint() {
    var result = 0;
    var shift = 0;
    while (true) {
      final byte = data[offset++];
      result |= (byte & 0x7F) << shift;
      if (byte & 0x80 == 0) return result;
      shift += 7;
    }
  }

  while (offset < data.length) {
    final key = readVarint();
    final field = key >> 3;
    final wire = key & 7;
    if (field <= 0) break;
    if (wire == 0) {
      fields.putIfAbsent(field, () => []).add(readVarint());
    } else if (wire == 2) {
      final length = readVarint();
      fields
          .putIfAbsent(field, () => [])
          .add(data.sublist(offset, offset + length));
      offset += length;
    } else {
      break;
    }
  }
  return fields;
}

List<int> _sendResponse(int serverId) => [
  ..._fieldInt(3, 0),
  ..._fieldBytes(6, _fieldBytes(100, _fieldInt(1, serverId))),
];

List<int> _conversationCore({
  required String id,
  required int shortId,
  required int type,
  required String ticket,
}) => [
  ..._fieldString(1, id),
  ..._fieldInt(2, shortId),
  ..._fieldInt(3, type),
  ..._fieldString(4, ticket),
];

List<int> _initResponse({required List<List<int>> cores}) {
  final inner = <int>[];
  for (final core in cores) {
    final entry = _fieldBytes(1, core);
    inner.addAll(_fieldBytes(1, entry));
  }
  return [..._fieldInt(3, 0), ..._fieldBytes(6, _fieldBytes(2043, inner))];
}

List<int> _sentMessagePayload(http.Request request) {
  final top = _decode(request.bodyBytes);
  final wrapper = _decode(top[8]!.first as List<int>);
  return wrapper[100]!.first as List<int>;
}

ImConversation _conversation({String ticket = 'ticket-1'}) => ImConversation(
  id: '0:1:111:222',
  shortId: BigInt.from(99),
  type: 1,
  ticket: ticket,
);

void main() {
  test('会话列表请求使用 get_message_by_init 路由', () async {
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      return http.Response('', 500);
    });
    final api = DouyinWebApi(client: client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=abc; ttwid=tt');
    final im = DouyinImApi(api, client: client);

    await expectLater(
      im.loadConversations(maxPages: 1),
      throwsA(isA<DouyinImException>()),
    );
    final request = captured.single;
    expect(request.method, 'POST');
    expect(request.url.host, 'imapi.douyin.com');
    expect(request.url.path, '/v1/message/get_message_by_init');
    expect(request.headers['Cookie'], contains('sessionid=abc'));
  });

  test('发送文字私信使用会话票据并解析服务端消息 ID', () async {
    late http.Request sent;
    final client = MockClient((request) async {
      sent = request;
      return http.Response.bytes(_sendResponse(987654321), 200);
    });
    final api = DouyinWebApi(client: client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=abc; ttwid=tt');
    final im = DouyinImApi(api, client: client);

    final id = await im.sendText('你好', _conversation());
    expect(id, BigInt.from(987654321));
    expect(sent.url.path, '/v1/message/send');

    final message = _decode(_sentMessagePayload(sent));
    expect(utf8.decode(message[1]!.first as List<int>), '0:1:111:222');
    expect(message[2]!.first, 1);
    expect(message[3]!.first, 99);
    expect(message[6]!.first, 7);
    expect(utf8.decode(message[7]!.first as List<int>), 'ticket-1');
    final content = jsonDecode(
      utf8.decode(message[4]!.first as List<int>),
    ) as Map<String, dynamic>;
    expect(content['aweType'], 700);
    expect(content['text'], '你好');
    final clientId = utf8.decode(message[8]!.first as List<int>);
    expect(clientId, isNotEmpty);
    final ext = <String, String>{};
    for (final raw in message[5] ?? const <Object>[]) {
      final pair = _decode(raw as List<int>);
      ext[utf8.decode(pair[1]!.first as List<int>)] = utf8.decode(
        pair[2]!.first as List<int>,
      );
    }
    expect(ext['s:client_message_id'], clientId);
    expect(ext['s:mentioned_users'], '');
    expect(ext.containsKey('s:stime'), isTrue);
  });

  test('票据缺失时从初始化接口补取后再发送', () async {
    final paths = <String>[];
    late http.Request sendRequest;
    final client = MockClient((request) async {
      paths.add(request.url.path);
      switch (request.url.path) {
        case '/v2/conversation/get_info_list':
          return http.Response('', 500);
        case '/v1/message/get_message_by_init':
          return http.Response.bytes(
            _initResponse(
              cores: [
                _conversationCore(
                  id: '0:1:111:222',
                  shortId: 99,
                  type: 1,
                  ticket: 'fresh-ticket',
                ),
              ],
            ),
            200,
          );
        case '/v1/message/send':
          sendRequest = request;
          return http.Response.bytes(_sendResponse(555), 200);
        default:
          return http.Response('', 404);
      }
    });
    final api = DouyinWebApi(client: client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=abc; ttwid=tt');
    final im = DouyinImApi(api, client: client);

    final id = await im.sendText('hi', _conversation(ticket: ''));
    expect(id, BigInt.from(555));
    expect(paths, [
      '/v2/conversation/get_info_list',
      '/v1/message/get_message_by_init',
      '/v1/message/send',
    ]);
    final message = _decode(_sentMessagePayload(sendRequest));
    expect(utf8.decode(message[7]!.first as List<int>), 'fresh-ticket');
  });

  test('回执缺少消息 ID 时回读聊天记录确认发送结果', () async {
    var clientId = '';
    final client = MockClient((request) async {
      switch (request.url.path) {
        case '/v1/message/send':
          clientId = utf8.decode(
            _decode(_sentMessagePayload(request))[8]!.first as List<int>,
          );
          return http.Response.bytes([..._fieldInt(3, 0)], 200);
        case '/v1/message/get_by_conversation':
          final message = [
            ..._fieldInt(3, 777),
            ..._fieldInt(6, 7),
            ..._fieldInt(7, 111),
            ..._fieldString(
              8,
              jsonEncode({'aweType': 700, 'type': 0, 'text': 'hi'}),
            ),
            ..._fieldBytes(9, [
              ..._fieldString(1, 's:client_message_id'),
              ..._fieldString(2, clientId),
            ]),
            ..._fieldInt(10, DateTime.now().millisecondsSinceEpoch),
          ];
          return http.Response.bytes([
            ..._fieldInt(3, 0),
            ..._fieldBytes(6, _fieldBytes(301, _fieldBytes(1, message))),
          ], 200);
        default:
          return http.Response('', 404);
      }
    });
    final api = DouyinWebApi(client: client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=abc; ttwid=tt');
    final im = DouyinImApi(api, client: client);

    final id = await im.sendText('hi', _conversation());
    expect(id, BigInt.from(777));
  });

  test('发送动态表情私信使用消息类型 5 与 aweType 507 内容', () async {
    late http.Request sent;
    final client = MockClient((request) async {
      sent = request;
      return http.Response.bytes(_sendResponse(246810), 200);
    });
    final api = DouyinWebApi(client: client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=abc; ttwid=tt');
    final im = DouyinImApi(api, client: client);
    const emoji = DouyinDynamicEmoji(
      displayName: '续火花',
      staticUrl: 'https://example.com/xuhuohua.png',
      staticType: 'png',
      animateUrl: 'https://example.com/xuhuohua.webp',
      animateType: 'webp',
      width: 100,
      height: 100,
      resourceType: 4,
      version: 2,
      bizType: 1,
      lightInteraction: '续火花',
    );

    final id = await im.sendDynamicEmoji(emoji, _conversation());
    expect(id, BigInt.from(246810));
    final message = _decode(_sentMessagePayload(sent));
    expect(message[6]!.first, 5);
    expect(utf8.decode(message[7]!.first as List<int>), 'ticket-1');
    final content = jsonDecode(
      utf8.decode(message[4]!.first as List<int>),
    ) as Map<String, dynamic>;
    expect(content['aweType'], 507);
    expect(content['display_name'], '续火花');
    expect(content['width'], 100);
    expect(content['height'], 100);
    expect(content['image_type'], 'webp');
    expect(content['resource_type'], 4);
    expect(content['version'], 2);
    expect(content['biz_type'], 1);
    expect(content['extra'], {'light_interaction': '续火花'});
    final url = content['url'] as Map<String, dynamic>;
    expect(url['uri'], 'https://example.com/xuhuohua.webp');
    expect(url['url_list'], [
      'https://example.com/xuhuohua.png',
      'https://example.com/xuhuohua.webp',
    ]);
    final clientId = utf8.decode(message[8]!.first as List<int>);
    expect(clientId, isNotEmpty);
    final ext = <String, String>{};
    for (final raw in message[5] ?? const <Object>[]) {
      final pair = _decode(raw as List<int>);
      ext[utf8.decode(pair[1]!.first as List<int>)] = utf8.decode(
        pair[2]!.first as List<int>,
      );
    }
    expect(ext['s:client_message_id'], clientId);
    expect(ext['s:mentioned_users'], '');
  });

  test('上报会话已读走 v3/conversation/mark_read（cmd 2002，body 字段 604）', () async {
    final captured = <http.Request>[];
    final web = DouyinWebApi(
      client: MockClient((_) async => http.Response('{}', 404)),
    );
    web.setUserCookie('ttwid=user-ttwid; sessionid=user-session');
    final im = DouyinImApi(
      web,
      client: MockClient((request) async {
        captured.add(request);
        // mark_read 不解析应答体，空响应也算成功。
        return http.Response.bytes(const [], 200);
      }),
    );
    final conversation = ImConversation(
      id: '0:1:1:2',
      shortId: BigInt.from(99),
      type: 1,
      lastMessage: ImMessage(
        serverId: BigInt.one,
        type: 7,
        sender: BigInt.one,
        createdMs: 1,
        content: '',
        index: BigInt.from(321),
      ),
    );
    await im.markConversationRead(conversation);
    final request = captured.single;
    expect(request.url.path, '/v3/conversation/mark_read');
    final top = _decode(request.bodyBytes);
    expect(top[1]!.single, 2002);
    final wrapper = _decode(top[8]!.single as List<int>);
    final body = _decode(wrapper[604]!.single as List<int>);
    expect(utf8.decode(body[1]!.single as List<int>), '0:1:1:2');
    expect(body[2]!.single, 99);
    expect(body[3]!.single, 1);
    expect(body[4]!.single, 321);
    expect(body[5]!.single, 0);
  });

  test('会话列表解析群资料字段与群成员首页', () async {
    final conversationBytes = [
      ..._fieldString(1, '0:2:9527'),
      ..._fieldInt(2, 9527),
      ..._fieldInt(3, 2),
      ..._fieldString(4, 'group-ticket'),
      ..._fieldBytes(6, [
        ..._fieldBytes(1, [..._fieldInt(1, 1), ..._fieldString(5, 'sec-1')]),
        ..._fieldBytes(1, [..._fieldInt(1, 2), ..._fieldString(5, 'sec-2')]),
      ]),
      ..._fieldInt(7, 5),
      ..._fieldInt(8, 1),
      ..._fieldBytes(50, [
        ..._fieldString(5, '测试群'),
        ..._fieldString(6, '群简介'),
        ..._fieldString(7, 'icon-url'),
        ..._fieldString(9, '群公告'),
        ..._fieldBytes(11, [
          ..._fieldString(1, 'a:ab_avatar'),
          ..._fieldString(2, 'ab-avatar-url'),
        ]),
        ..._fieldInt(12, 1),
        ..._fieldString(13, 'sec-1'),
      ]),
    ];
    final web = DouyinWebApi(
      client: MockClient((_) async => http.Response('{}', 404)),
    )..setUserCookie('ttwid=user-ttwid; sessionid=user-session');
    final im = DouyinImApi(
      web,
      client: MockClient((request) async {
        if (request.url.path == '/v1/message/get_message_by_init') {
          return http.Response.bytes(
            _initResponse(cores: [conversationBytes]),
            200,
          );
        }
        return http.Response('{}', 404);
      }),
    );
    final list = await im.loadConversations();
    expect(list, hasLength(1));
    final group = list.single;
    expect(group.id, '0:2:9527');
    expect(group.name, '测试群');
    expect(group.desc, '群简介');
    expect(group.notice, '群公告');
    expect(group.ownerUid, BigInt.one);
    expect(group.secOwner, 'sec-1');
    expect(group.participantsCount, 5);
    expect(group.memberCount, 5);
    expect(group.displayAvatar, 'ab-avatar-url');
    expect(group.participants.map((p) => p.secUid), ['sec-1', 'sec-2']);
  });

  test('主动发起私信走 609 创建会话并解析回执', () async {
    final captured = <http.Request>[];
    final web = DouyinWebApi(
      client: MockClient((_) async => http.Response('{}', 404)),
    )..setUserCookie('ttwid=user-ttwid; sessionid=user-session');
    final im = DouyinImApi(
      web,
      client: MockClient((request) async {
        captured.add(request);
        if (request.url.path == '/v2/conversation/create') {
          return http.Response.bytes([
            ..._fieldInt(3, 0),
            ..._fieldBytes(6, [
              ..._fieldBytes(609, [
                ..._fieldBytes(1, [
                  ..._fieldString(1, '0:1:111:222'),
                  ..._fieldInt(2, 77),
                  ..._fieldInt(3, 1),
                  ..._fieldString(4, 'new-ticket'),
                ]),
              ]),
            ]),
          ], 200);
        }
        // 会话详情刷新失败时应退回创建回执里的会话信息。
        return http.Response.bytes(const [], 200);
      }),
    );
    im.selfUid = BigInt.from(111);
    final created = await im.createConversation(peerUid: BigInt.from(222));

    final request = captured.first;
    expect(request.url.path, '/v2/conversation/create');
    final top = _decode(request.bodyBytes);
    final wrapper = _decode(top[8]!.first as List<int>);
    final body = _decode(wrapper[609]!.first as List<int>);
    expect(body[1]!.single, 1);
    expect(body[2], [111, 222]);
    expect(body[3]!.single, 1);
    expect((body[4]!.single as List<int>).isNotEmpty, isTrue);

    expect(created.id, '0:1:111:222');
    expect(created.shortId, BigInt.from(77));
    expect(created.type, 1);
    expect(created.ticket, 'new-ticket');
    expect(created.peerUid, BigInt.from(222));
  });

  test('发起私信被权限拦截时抛出抖音给出的原因', () async {
    final web = DouyinWebApi(
      client: MockClient((_) async => http.Response('{}', 404)),
    )..setUserCookie('ttwid=user-ttwid; sessionid=user-session');
    final im = DouyinImApi(
      web,
      client: MockClient((request) async {
        return http.Response.bytes([
          ..._fieldInt(3, 0),
          ..._fieldBytes(6, [
            ..._fieldBytes(609, [
              ..._fieldInt(2, 10),
              ..._fieldString(3, '对方设置了私信权限，暂时无法发送私信'),
            ]),
          ]),
        ], 200);
      }),
    );
    im.selfUid = BigInt.from(111);
    await expectLater(
      im.createConversation(peerUid: BigInt.from(222)),
      throwsA(
        isA<DouyinImException>()
            .having((e) => e.code, 'code', 'CREATE_10')
            .having((e) => e.message, 'message', '对方设置了私信权限，暂时无法发送私信'),
      ),
    );
  });

  test('会话置顶与免打扰走 set_setting_info 命令', () async {
    final captured = <http.Request>[];
    final web = DouyinWebApi(
      client: MockClient((_) async => http.Response('{}', 404)),
    );
    web.setUserCookie('ttwid=user-ttwid; sessionid=user-session');
    final im = DouyinImApi(
      web,
      client: MockClient((request) async {
        captured.add(request);
        return http.Response.bytes(const [], 200);
      }),
    );
    await im.setConversationSetting(
      ImConversation(id: '0:1:1:2', shortId: BigInt.from(99), type: 1),
      pinned: true,
      muted: false,
    );
    final request = captured.single;
    expect(request.url.path, '/v1/conversation/set_setting_info');
    final top = _decode(request.bodyBytes);
    expect(top[1]!.single, 921);
    final wrapper = _decode(top[8]!.single as List<int>);
    final body = _decode(wrapper[921]!.single as List<int>);
    expect(utf8.decode(body[1]!.single as List<int>), '0:1:1:2');
    expect(body[2]!.single, 99);
    expect(body[3]!.single, 1);
    expect(body[4]!.single, 1);
    expect(body[5]!.single, 0);
  });

  test('上报会话已读：没有会话 ID 或消息序号时静默跳过', () async {
    final captured = <http.Request>[];
    final web = DouyinWebApi(
      client: MockClient((_) async => http.Response('{}', 404)),
    );
    web.setUserCookie('ttwid=user-ttwid; sessionid=user-session');
    final im = DouyinImApi(
      web,
      client: MockClient((request) async {
        captured.add(request);
        return http.Response.bytes(const [], 200);
      }),
    );
    await im.markConversationRead(
      ImConversation(id: '', shortId: BigInt.one, type: 1),
    );
    await im.markConversationRead(
      ImConversation(id: 'c', shortId: BigInt.one, type: 1),
    );
    expect(captured, isEmpty);
  });

  test('转发作品：视频发 msgType 8 的 aweType 800 卡片，图文发 msgType 77', () async {
    final sent = <http.Request>[];
    final client = MockClient((request) async {
      sent.add(request);
      return http.Response.bytes(_sendResponse(13579), 200);
    });
    final api = DouyinWebApi(client: client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=abc; ttwid=tt');
    final im = DouyinImApi(api, client: client);

    const video = VideoPost(
      id: '7300000000000000001',
      description: '海边日落',
      author: VideoAuthor(
        id: 'sec-author',
        uid: '9988',
        nickname: '阿海',
        avatarUrl: '',
      ),
      coverUrl: 'https://p3.douyinpic.com/obj/abc~tplv-1:5.jpg?x=1',
      videoUrl: 'https://example.com/v.mp4',
      webUrl: 'https://www.douyin.com/video/7300000000000000001',
      likeCount: 0,
      commentCount: 0,
      shareCount: 0,
      collectCount: 0,
      duration: Duration(seconds: 10),
    );
    final videoId = await im.sendAwemeShare(video, _conversation());
    expect(videoId, BigInt.from(13579));
    final videoMsg = _decode(_sentMessagePayload(sent.first));
    expect(videoMsg[6]!.first, 8);
    final videoCard = jsonDecode(
      utf8.decode(videoMsg[4]!.first as List<int>),
    ) as Map<String, dynamic>;
    expect(videoCard['aweType'], 800);
    expect(videoCard['awemeType'], 0);
    expect(videoCard['itemId'], '7300000000000000001');
    expect(videoCard['content_title'], '海边日落');
    expect(videoCard['uid'], '9988');
    expect(videoCard['secUID'], 'sec-author');
    expect(videoCard['content_name'], '阿海');
    expect(videoCard['share_id'], startsWith('9988_'));
    expect(videoCard['share_id'], endsWith('_7300000000000000001'));
    final cover = videoCard['cover_url'] as Map<String, dynamic>;
    expect(cover['url_list'], [video.coverUrl]);
    expect(cover['uri'], 'abc');
    expect(videoCard['content_thumb'], cover);
    expect(videoCard.containsKey('image_count'), isFalse);

    const album = VideoPost(
      id: '7300000000000000002',
      description: '图文记录',
      author: VideoAuthor(
        id: 'sec-author',
        uid: '9988',
        nickname: '阿海',
        avatarUrl: '',
      ),
      coverUrl: 'https://p3.douyinpic.com/cover.jpg',
      videoUrl: '',
      webUrl: 'https://www.douyin.com/note/7300000000000000002',
      likeCount: 0,
      commentCount: 0,
      shareCount: 0,
      collectCount: 0,
      duration: Duration.zero,
      kind: 'images',
      images: ['https://example.com/1.jpg', 'https://example.com/2.jpg'],
    );
    await im.sendAwemeShare(album, _conversation());
    final albumMsg = _decode(_sentMessagePayload(sent.last));
    expect(albumMsg[6]!.first, 77);
    final albumCard = jsonDecode(
      utf8.decode(albumMsg[4]!.first as List<int>),
    ) as Map<String, dynamic>;
    expect(albumCard['aweType'], 0);
    expect(albumCard['awemeType'], 68);
    expect(albumCard['image_count'], 2);
    expect(albumCard['image_index'], 0);
    expect(albumCard['cover_url_v2'], albumCard['cover_url']);

    // share_id 随当前时间戳生成；同一条作品生成的结构保持一致。
    final built = DouyinImApi.buildShareCard(
      video,
      now: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    );
    expect(built['share_id'], '9988_1700000000000_7300000000000000001');
  });

  test('发送收藏表情与 GIF：msgType 5、aweType 501，url 使用原始地址', () async {
    final sent = <http.Request>[];
    final client = MockClient((request) async {
      sent.add(request);
      return http.Response.bytes(_sendResponse(24680), 200);
    });
    final api = DouyinWebApi(client: client);
    addTearDown(api.close);
    api.setUserCookie('sessionid=abc; ttwid=tt');
    final im = DouyinImApi(api, client: client);

    const fav = DouyinSticker(
      name: '开心',
      kind: DouyinStickerKind.favorite,
      id: 778899,
      packageId: 55,
      animateType: 'webp',
      resourceType: 2,
      width: 120,
      height: 120,
      staticUri: 'static/fav',
      staticUrls: ['https://example.com/fav.webp'],
    );
    expect(await im.sendSticker(fav, _conversation()), BigInt.from(24680));
    final favMsg = _decode(_sentMessagePayload(sent.first));
    expect(favMsg[6]!.first, 5);
    final favContent = jsonDecode(
      utf8.decode(favMsg[4]!.first as List<int>),
    ) as Map<String, dynamic>;
    expect(favContent['aweType'], 501);
    expect(favContent['display_name'], '开心');
    expect(favContent['image_id'], 778899);
    expect(favContent['package_id'], 55);
    expect(favContent['image_type'], 'webp');
    expect(favContent['resource_type'], 2);
    final favUrl = favContent['url'] as Map<String, dynamic>;
    expect(favUrl['uri'], 'static/fav');
    expect(favUrl['url_list'], ['https://example.com/fav.webp']);

    const gif = DouyinSticker(
      name: '猫猫',
      kind: DouyinStickerKind.gif,
      gifId: 13572468,
      animateType: 'gif',
      resourceType: 2,
      width: 200,
      height: 200,
      animatedUri: 'gif/cat',
      animatedUrls: ['https://example.com/cat.gif'],
    );
    await im.sendSticker(gif, _conversation());
    final gifMsg = _decode(_sentMessagePayload(sent.last));
    expect(gifMsg[6]!.first, 5);
    final gifContent = jsonDecode(
      utf8.decode(gifMsg[4]!.first as List<int>),
    ) as Map<String, dynamic>;
    expect(gifContent['aweType'], 501);
    expect(gifContent['image_id'], 13572468);
    final gifUrl = gifContent['url'] as Map<String, dynamic>;
    expect(gifUrl['uri'], 'gif/cat');
    expect(gifUrl['url_list'], ['https://example.com/cat.gif']);
  });
}
