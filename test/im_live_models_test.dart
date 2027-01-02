import 'dart:convert';
import 'dart:typed_data';

import 'package:doudou/models/im_models.dart';
import 'package:doudou/models/live_room.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/services/live_chat_api.dart';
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

List<int> _fieldBytes(int field, List<int> data) => [
  ..._varint((field << 3) | 2),
  ..._varint(data.length),
  ...data,
];

List<int> _fieldInt(int field, int value) => [
  ..._varint(field << 3),
  ..._varint(value),
];

Uint8List _chatPayload() {
  final user = _fieldBytes(3, utf8.encode('测试观众'));
  final content = [
    ..._fieldBytes(2, user),
    ..._fieldBytes(3, utf8.encode('主播好')),
  ];
  final wrapper = [
    ..._fieldBytes(1, utf8.encode('WebcastChatMessage')),
    ..._fieldBytes(2, content),
    ..._fieldInt(3, 123456),
  ];
  return Uint8List.fromList([
    ..._fieldBytes(1, wrapper),
    ..._fieldBytes(2, utf8.encode('cursor-1')),
    ..._fieldInt(3, 1500),
    ..._fieldBytes(5, utf8.encode('ext-1')),
  ]);
}

void main() {
  group('LiveRoom', () {
    test('解析直播流地址并按 HLS 优先排序', () {
      final room = LiveRoom.fromJson({
        'id_str': '7000000000000000001',
        'title': '测试直播间',
        'cover': {
          'url_list': ['https://example.com/cover.webp'],
        },
        'owner': {
          'nickname': '主播',
          'web_rid': '123456',
          'id_str': '123456789',
          'sec_uid': 'MS4wLjABAAAAowner',
          'follow_status': 1,
          'avatar_thumb': {
            'url_list': ['https://example.com/avatar.webp'],
          },
        },
        'stats': {'like_count': 4200},
        'user_count': 518,
        'stream_url': {
          'hls_pull_url_map': {
            'HD1': 'https://example.com/hd1.m3u8',
            'SD1': 'https://example.com/sd1.m3u8',
          },
          'flv_pull_url': {'HD1': 'https://example.com/hd1.flv'},
        },
      });

      expect(room.id, '7000000000000000001');
      expect(room.nickname, '主播');
      expect(room.viewers, 518);
      expect(room.cover, 'https://example.com/cover.webp');
      expect(room.avatar, 'https://example.com/avatar.webp');
      expect(room.ownerUid, '123456789');
      expect(room.ownerSecUid, 'MS4wLjABAAAAowner');
      expect(room.followStatus, 1);
      expect(room.likeCount, 4200);
      expect(room.isUsable, isTrue);
      expect(room.streamUrls().first, 'https://example.com/hd1.m3u8');
      expect(room.streamUrls().contains('https://example.com/hd1.flv'), isTrue);
      expect(
        room.streamUrls(quality: 'SD1').first,
        'https://example.com/sd1.m3u8',
      );
      expect(
        room.streamUrls(preferFlv: true).first,
        'https://example.com/hd1.flv',
      );
    });

    test('缺少播放地址的直播间不可用', () {
      final room = LiveRoom.fromJson({'id_str': '1', 'title': '空直播间'});
      expect(room.isUsable, isFalse);
      expect(room.streamUrls(), isEmpty);
    });
  });

  group('ImMessage', () {
    ImMessage message({
      required int type,
      required Map<String, Object?> content,
      Map<String, String> ext = const {},
    }) {
      return ImMessage(
        serverId: BigInt.parse('7300000000000000001'),
        type: type,
        sender: BigInt.parse('9007199254740993'),
        createdMs: 1796471657000,
        content: jsonEncode(content),
        ext: ext,
      );
    }

    test('文字消息解析为文本气泡', () {
      final item = message(
        type: 7,
        content: {'aweType': 700, 'type': 0, 'text': '你好'},
      );
      expect(item.body, isA<ImTextBody>());
      expect((item.body as ImTextBody).text, '你好');
      expect(item.preview, '你好');
      expect(item.isSystem, isFalse);
      expect(item.id, '7300000000000000001');
    });

    test('系统消息与表情消息', () {
      final system = message(type: 1, content: {'text': '对方已开启好友验证'});
      expect(system.body, isA<ImSystemBody>());
      expect(system.isSystem, isTrue);
      expect(system.preview, '对方已开启好友验证');

      final sticker = message(
        type: 7,
        content: {
          'aweType': 507,
          'url': {
            'url_list': ['https://example.com/sticker.webp'],
          },
          'width': 120,
          'height': 120,
        },
      );
      expect(sticker.body, isA<ImStickerBody>());
      expect((sticker.body as ImStickerBody).url, contains('sticker.webp'));
      expect(sticker.preview, '[表情]');
    });

    test('不可见消息会被过滤', () {
      final hidden = message(
        type: 7,
        content: {'aweType': 700, 'text': '仅部分人可见'},
        ext: {'s:invisible': '9007199254740993'},
      );
      expect(hidden.visibleTo(BigInt.parse('9007199254740993')), isFalse);
      expect(hidden.visibleTo(BigInt.parse('123')), isTrue);
    });

    test('未知类型的特殊表情仍按图片渲染', () {
      final special = message(
        type: 7,
        content: {
          'aweType': 999,
          'url': {
            'url_list': ['https://example.com/xuhuohua.webp'],
          },
          'width': 90,
          'height': 90,
        },
      );
      expect(special.body, isA<ImStickerBody>());
      expect((special.body as ImStickerBody).url, contains('xuhuohua.webp'));
    });

    test('动态表情内容直接解析为表情图片', () {
      const emoji = DouyinDynamicEmoji(
        displayName: '续火花',
        staticUrl: 'https://example.com/xuhuohua.png',
        staticType: 'png',
        width: 100,
        height: 100,
        resourceType: 4,
        version: 2,
        bizType: 1,
        lightInteraction: '续火花',
      );
      final item = message(type: 5, content: emoji.toMessageContent());
      expect(item.body, isA<ImStickerBody>());
      final sticker = item.body as ImStickerBody;
      expect(sticker.url, 'https://example.com/xuhuohua.png');
      expect(sticker.width, 100);
      expect(sticker.height, 100);
      expect(item.preview, '[表情]');
    });

    test('消息按会话内序号倒序合并并去重', () {
      ImMessage item(int index, {int? serverId, int createdMs = 0}) =>
          ImMessage(
            serverId: BigInt.from(serverId ?? index),
            type: 7,
            sender: BigInt.one,
            createdMs: createdMs,
            content: jsonEncode({'aweType': 700, 'text': 'm$index'}),
            index: BigInt.from(index),
          );

      final merged = mergeMessagesNewestFirst([
        item(11),
        item(13),
        item(12),
        item(13),
      ]);
      expect(merged.map((message) => message.index.toInt()), [13, 12, 11]);

      final byTime = mergeMessagesNewestFirst([
        item(0, serverId: 1, createdMs: 1000),
        item(0, serverId: 2, createdMs: 3000),
        item(0, serverId: 3, createdMs: 2000),
      ]);
      expect(byTime.map((message) => message.createdMs), [3000, 2000, 1000]);
    });
  });

  group('直播聊天解析', () {
    test('从 protobuf 响应中提取聊天消息与游标', () {
      final batch = DouyinLiveChat.parse(_chatPayload());
      expect(batch.messages, hasLength(1));
      expect(batch.messages.single.nickname, '测试观众');
      expect(batch.messages.single.content, '主播好');
      expect(batch.messages.single.id, '123456');
      expect(batch.cursor, 'cursor-1');
      expect(batch.internalExt, 'ext-1');
      expect(batch.nextPoll, 1500);
    });

    test('轮询客户端会拉取并推送聊天消息', () async {
      final client = MockClient((request) async {
        if (request.url.host == 'ttwid.bytedance.com') {
          return http.Response(
            '',
            200,
            headers: {'set-cookie': 'ttwid=test-ttwid; Path=/'},
          );
        }
        if (request.url.host == 'mcs.zijieapi.com') {
          return http.Response.bytes(
            utf8.encode(jsonEncode({'e': 0, 'web_id': 'webid-123'})),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/webcast/im/fetch/') {
          return http.Response.bytes(
            _chatPayload(),
            200,
            headers: {'content-type': 'application/protobuffer'},
          );
        }
        return http.Response('{}', 404);
      });
      final api = DouyinWebApi(client: client);
      final chat = DouyinLiveChat(api, client: client);
      addTearDown(() {
        chat.close();
        api.close();
      });
      final message = await chat
          .start(const LiveRoom(id: '7700000000000000001', title: '测试直播'))
          .first
          .timeout(const Duration(seconds: 5));
      expect(message.nickname, '测试观众');
      expect(message.content, '主播好');
    });

    test('忽略非聊天消息', () {
      final wrapper = [
        ..._fieldBytes(1, utf8.encode('WebcastLikeMessage')),
        ..._fieldInt(3, 1),
      ];
      final payload = Uint8List.fromList(_fieldBytes(1, wrapper));
      final batch = DouyinLiveChat.parse(payload);
      expect(batch.messages, isEmpty);
    });
  });

  group('ImConversation', () {
    test('未读数与折叠规则', () {
      final conversation = ImConversation(
        id: '0:1:1:2',
        shortId: BigInt.parse('7000000000000000002'),
        type: 1,
        badge: 12,
        readBadge: 5,
      );
      expect(conversation.unread, 7);
      expect(conversation.isGroup, isFalse);

      final folded = ImConversation(
        id: '0:1:1:3',
        shortId: BigInt.one,
        type: 1,
        settingExt: {'a:s_is_folded': '1'},
      );
      expect(folded.isFolded, isTrue);
      expect(folded.hiddenInMainList, isTrue);
      expect(conversation.isFolded, isFalse);
    });

    test('单聊从参与者补全对端 sec_uid 供头像使用', () {
      final conversation = ImConversation(
        id: '0:1:111:222',
        shortId: BigInt.one,
        type: 1,
        participants: [
          ImParticipant(uid: BigInt.from(111), secUid: 'sec-self'),
          ImParticipant(uid: BigInt.from(222), secUid: 'sec-peer'),
        ],
      );
      final resolved = conversation.withResolvedPeer(BigInt.from(111));
      expect(resolved.peerUid, BigInt.from(222));
      expect(resolved.peerSecUid, 'sec-peer');
    });

    test('参与者缺失时用最后一条对方消息的 sec_sender 兜底', () {
      final conversation = ImConversation(
        id: '0:1:111:222',
        shortId: BigInt.one,
        type: 1,
        lastMessage: ImMessage(
          serverId: BigInt.one,
          type: 7,
          sender: BigInt.from(222),
          createdMs: 1,
          content: '{}',
          secSender: 'sec-peer',
        ),
      );
      final resolved = conversation.withResolvedPeer(BigInt.from(111));
      expect(resolved.peerUid, BigInt.from(222));
      expect(resolved.peerSecUid, 'sec-peer');
    });

    test('群聊不解析对端资料', () {
      final group = ImConversation(
        id: '0:2:1:2',
        shortId: BigInt.one,
        type: 2,
        avatar: 'https://example.com/group.jpg',
      );
      final resolved = group.withResolvedPeer(BigInt.from(1));
      expect(resolved.peerSecUid, isEmpty);
      expect(resolved.avatar, 'https://example.com/group.jpg');
    });

    test('好友备注优先于昵称显示，并在补全对端后保留', () {
      final conversation = ImConversation(
        id: '0:1:111:222',
        shortId: BigInt.one,
        type: 1,
        remark: '陈俊光',
        participants: [
          ImParticipant(uid: BigInt.from(111), secUid: 'sec-self'),
          ImParticipant(uid: BigInt.from(222), secUid: 'sec-peer'),
        ],
      );
      expect(conversation.displayName, '陈俊光');

      final resolved = conversation.withResolvedPeer(BigInt.from(111));
      expect(resolved.remark, '陈俊光');
      expect(resolved.displayName, '陈俊光');
    });
  });

  group('ImUserInfo', () {
    test('解析联系人昵称、备注与头像', () {
      final user = ImUserInfo.tryParse({
        'uid': 106887083436,
        'sec_uid': 'sec-1',
        'nickname': '圣无灵',
        'remark_name': '陈俊光',
        'avatar_thumb': {
          'url_list': ['https://example.com/remark.jpg'],
        },
        'follow_status': 2,
      });
      expect(user, isNotNull);
      expect(user!.uid, '106887083436');
      expect(user.nickname, '圣无灵');
      expect(user.remarkName, '陈俊光');
      expect(user.displayName, '陈俊光');
      expect(user.avatar, 'https://example.com/remark.jpg');
      expect(user.followStatus, 2);
    });

    test('没有备注时回退昵称，缺少身份字段时丢弃', () {
      final user = ImUserInfo.tryParse({
        'uid': '2',
        'sec_uid': 'sec-2',
        'nickname': '没有备注',
      });
      expect(user?.remarkName, isEmpty);
      expect(user?.displayName, '没有备注');
      expect(ImUserInfo.tryParse({'nickname': '缺少身份'}), isNull);
    });
  });

  group('DouyinNotice', () {
    test('解析触发用户 sec_uid 与昵称', () {
      final notice = DouyinNotice.fromJson({
        'nid_str': 'n1',
        'type': 41,
        'create_time': 1000,
        'aweme_id': 'aweme-9',
        'digg': {
          'from_user': [
            {
              'uid': 123,
              'sec_uid': 'sec-a',
              'nickname': '小明',
              'avatar_thumb': {
                'url_list': ['https://example.com/a.jpg'],
              },
            },
          ],
          'merge_count': 1,
        },
      });
      expect(notice.secUid, 'sec-a');
      expect(notice.userId, '123');
      expect(notice.actorName, '小明');
      expect(notice.title, '小明 赞了你的评论');
      expect(notice.avatar, 'https://example.com/a.jpg');
      expect(notice.awemeId, 'aweme-9');

      // 没有顶层 aweme_id 时从嵌套的 aweme 对象兜底解析。
      final nested = DouyinNotice.fromJson({
        'nid_str': 'n2',
        'type': 31,
        'comment': {
          'comment': {'text': '评论内容'},
          'aweme': {'aweme_id': 'aweme-nested', 'desc': '作品'},
        },
      });
      expect(nested.awemeId, 'aweme-nested');
    });

    test('@我 通知从 at 块的 schema_url / aweme 字段解析作品 ID', () {
      final fromSchema = DouyinNotice.fromJson({
        'nid_str': 'n3',
        'type': 45,
        'at': {
          'user_info': {'uid': '1', 'nickname': '乐柚'},
          'content': '@我 来看这个',
          'schema_url': 'aweme://aweme/detail/7372484719360687401?cid=7380000000000000001',
        },
      });
      expect(fromSchema.opensComments, isTrue);
      expect(fromSchema.awemeId, '7372484719360687401');

      final fromAweme = DouyinNotice.fromJson({
        'nid_str': 'n4',
        'type': 45,
        'at': {
          'user_info': {'uid': '1', 'nickname': '乐柚'},
          'content': '@我',
          'aweme': {'aweme_id': '7372484719360687402'},
        },
      });
      expect(fromAweme.awemeId, '7372484719360687402');

      final fromWebUrl = DouyinNotice.fromJson({
        'nid_str': 'n5',
        'type': 45,
        'at': {
          'user_info': {'uid': '1', 'nickname': '乐柚'},
          'content': '@我',
          'work_url': 'https://www.douyin.com/video/7372484719360687403',
        },
      });
      expect(fromWebUrl.awemeId, '7372484719360687403');
    });
  });
}
