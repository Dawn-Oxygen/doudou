import 'dart:convert';
import 'dart:typed_data';

import 'package:doudou/models/im_models.dart';
import 'package:doudou/screens/author_screen.dart';
import 'package:doudou/screens/group_profile_screen.dart';
import 'package:doudou/screens/im_chat_screen.dart';
import 'package:doudou/services/douyin_im_api.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/services/im_media_picker.dart';
import 'package:doudou/services/video_cover_generator.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/theme/app_theme.dart';
import 'package:doudou/widgets/im_emoji_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

ImMessage _message(int index, String text) => ImMessage(
  serverId: BigInt.from(index),
  type: 7,
  sender: BigInt.one,
  createdMs: DateTime(2026, 12, 12, 12).millisecondsSinceEpoch,
  content: jsonEncode({'aweType': 700, 'type': 0, 'text': text}),
  index: BigInt.from(index),
);

class _ChatIm extends DouyinImApi {
  _ChatIm({required this.latestFirst})
    : super(
        DouyinWebApi(client: MockClient((_) async => http.Response('{}', 404))),
      );

  final bool latestFirst;
  final calls = <BigInt>[];
  final sent = <String>[];
  final sentDynamic = <DouyinDynamicEmoji>[];
  final sentStickers = <DouyinSticker>[];
  final sentImages = <Map<String, Object?>>[];
  final sentVideos = <Map<String, Object?>>[];
  String? mediaError;

  @override
  Future<ImConversation> refresh(ImConversation conversation) async =>
      conversation;

  @override
  Future<BigInt> sendImage(
    ImConversation conversation,
    Uint8List bytes, {
    String fileName = 'image.jpg',
  }) async {
    sentImages.add({'bytes': bytes, 'name': fileName});
    final error = mediaError;
    if (error != null) throw DouyinImException('UPLOAD', error);
    return BigInt.from(2001);
  }

  @override
  Future<BigInt> sendVideo(
    ImConversation conversation,
    Uint8List videoBytes, {
    required Uint8List coverBytes,
    String fileName = 'video.mp4',
    String coverName = 'cover.jpg',
  }) async {
    sentVideos.add({
      'bytes': videoBytes,
      'cover': coverBytes,
      'name': fileName,
      'coverName': coverName,
    });
    final error = mediaError;
    if (error != null) throw DouyinImException('UPLOAD', error);
    return BigInt.from(2002);
  }

  @override
  Future<BigInt> sendText(String text, ImConversation conversation) async {
    sent.add(text);
    return BigInt.from(999);
  }

  @override
  Future<BigInt> sendDynamicEmoji(
    DouyinDynamicEmoji emoji,
    ImConversation conversation,
  ) async {
    sentDynamic.add(emoji);
    return BigInt.from(1001);
  }

  @override
  Future<BigInt> sendSticker(
    DouyinSticker sticker,
    ImConversation conversation,
  ) async {
    sentStickers.add(sticker);
    return BigInt.from(1002);
  }

  @override
  Future<ImMessagePage> loadMessages(
    ImConversation conversation, {
    BigInt? before,
    int limit = 30,
  }) async {
    final cursor = before ?? BigInt.zero;
    calls.add(cursor);
    if (latestFirst || cursor > BigInt.zero) {
      return ImMessagePage(
        messages: [_message(12, '今天一'), _message(13, '今天二')],
        hasMore: false,
        next: BigInt.zero,
      );
    }
    return ImMessagePage(
      messages: [_message(10, '三天前'), _message(11, '前天')],
      hasMore: false,
      next: BigInt.zero,
    );
  }
}

ImConversation _conversation({
  String peerSecUid = '',
  int type = 1,
  String name = '测试会话',
  List<ImParticipant> participants = const [],
}) => ImConversation(
  id: type == 1 ? '0:1:1:2' : '0:2:1',
  shortId: BigInt.from(99),
  type: type,
  name: name,
  participants: participants,
  peerSecUid: peerSecUid,
  lastMessage: _message(13, '今天二'),
);

Future<void> _pumpChat(
  WidgetTester tester,
  AppController controller,
  ImConversation conversation, {
  ImMediaPicker? mediaPicker,
  ImVideoCoverGenerator? videoCoverGenerator,
}) async {
  await tester.pumpWidget(
    AppScope(
      controller: controller,
      child: MaterialApp(
        theme: AppTheme.light(),
        home: ImChatScreen(
          conversation: conversation,
          mediaPicker: mediaPicker,
          videoCoverGenerator: videoCoverGenerator,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('打开会话时补拉最新一页，避免停在几天前', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final im = _ChatIm(latestFirst: false);
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: im,
    );
    addTearDown(controller.dispose);
    await controller.init();

    await _pumpChat(tester, controller, _conversation());

    expect(find.text('今天二'), findsOneWidget);
    expect(find.text('今天一'), findsOneWidget);
    expect(im.calls, contains(BigInt.zero));
    expect(
      im.calls,
      contains(BigInt.from(14)),
      reason: '首屏没覆盖会话最后一条消息时，应以它为锚点补拉最新一页',
    );
    // 倒序列表里最新一条应位于更下方。
    expect(
      tester.getCenter(find.text('今天二')).dy,
      greaterThan(tester.getCenter(find.text('今天一')).dy),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('聊天页发送文字私信后显示在会话里', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final im = _ChatIm(latestFirst: true);
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: im,
    );
    addTearDown(controller.dispose);
    await controller.init();

    await _pumpChat(tester, controller, _conversation());
    await tester.enterText(find.byType(TextField), '你好呀');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();

    expect(im.sent, ['你好呀']);
    expect(find.text('你好呀'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('聊天页动态表情以表情消息发送并显示为图片', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final client = MockClient((request) async {
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {'set-cookie': 'ttwid=test-ttwid'},
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return http.Response(
          '{"e":0,"web_id":"webid-123"}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/aweme/v1/web/emoji/list/') {
        return http.Response(
          jsonEncode({
            'status_code': 0,
            'emoji_list': [
              {
                'display_name': '[微笑]',
                'emoji_url': {
                  'url_list': ['https://example.com/smile.png'],
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (request.url.path == '/aweme/v1/web/im/strategy/config') {
        return http.Response(
          jsonEncode({
            'status_code': 0,
            'interactive_resource_config': {
              '互动表情': {
                'interactive_resources': [
                  {
                    'display_name': '续火花',
                    'static_url': 'https://example.com/xuhuohua.png',
                    'static_type': 'png',
                    'width': 100,
                    'height': 100,
                    'resource_type': 4,
                    'version': 2,
                    'biz_type': 1,
                    'extra': {'light_interaction': '续火花'},
                  },
                ],
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 404);
    });
    final im = _ChatIm(latestFirst: true);
    final controller = AppController(
      api: DouyinWebApi(client: client),
      im: im,
    );
    addTearDown(controller.dispose);
    await controller.init();

    await _pumpChat(tester, controller, _conversation());
    await tester.tap(find.byTooltip('表情'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('续火花'), findsOneWidget);
    await tester.tap(find.byTooltip('续火花'));
    await tester.pumpAndSettle();

    expect(im.sentDynamic.map((emoji) => emoji.displayName), ['续火花']);
    // 新设计发送后保留表情面板，续火花同时出现在面板与消息气泡里。
    expect(find.text('续火花'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.image is NetworkImage &&
            (widget.image as NetworkImage).url ==
                'https://example.com/xuhuohua.png',
      ),
      findsNWidgets(2),
    );
    expect(find.byType(ImEmojiPanel), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('首屏已包含最新消息时不再多发请求', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final im = _ChatIm(latestFirst: true);
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: im,
    );
    addTearDown(controller.dispose);
    await controller.init();

    await _pumpChat(tester, controller, _conversation());

    expect(find.text('今天二'), findsOneWidget);
    expect(im.calls, [BigInt.zero]);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('单聊点击顶栏进入对方主页，群聊进入群聊资料页', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final captured = <http.Request>[];
    final client = MockClient((request) async {
      captured.add(request);
      if (request.url.host == 'mcs.zijieapi.com') {
        return http.Response(
          '{"e":0,"web_id":"webid-123"}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/aweme/v1/web/user/profile/other/') {
        return http.Response(
          jsonEncode({
            'status_code': 0,
            'user': {
              'sec_uid': request.url.queryParameters['sec_user_id'],
              'nickname': '对方昵称',
              'uid': '123456',
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (request.url.path == '/aweme/v1/web/aweme/post/') {
        return http.Response(
          jsonEncode({'status_code': 0, 'aweme_list': [], 'has_more': 0}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 404);
    });
    final im = _ChatIm(latestFirst: true);
    final controller = AppController(
      api: DouyinWebApi(client: client),
      im: im,
    );
    addTearDown(controller.dispose);
    await controller.init();

    await _pumpChat(tester, controller, _conversation(peerSecUid: 'peer-sec'));
    expect(find.byTooltip('查看对方主页'), findsOneWidget);

    await tester.tap(find.byTooltip('查看对方主页'));
    await tester.pumpAndSettle();

    expect(find.byType(AuthorScreen), findsOneWidget);
    expect(find.text('对方昵称'), findsWidgets);
    expect(
      captured.where(
        (request) =>
            request.url.path == '/aweme/v1/web/user/profile/other/' &&
            request.url.queryParameters['sec_user_id'] == 'peer-sec',
      ),
      isNotEmpty,
    );
    expect(
      captured.where(
        (request) =>
            request.url.path == '/aweme/v1/web/aweme/post/' &&
            request.url.queryParameters['sec_user_id'] == 'peer-sec',
      ),
      isNotEmpty,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    final group = _conversation(
      type: 2,
      participants: [
        ImParticipant(uid: BigInt.one),
        ImParticipant(uid: BigInt.two),
        ImParticipant(uid: BigInt.from(3)),
      ],
    );
    await _pumpChat(tester, controller, group);
    expect(find.byTooltip('查看对方主页'), findsNothing);
    expect(find.byTooltip('查看群聊资料'), findsOneWidget);
    await tester.tap(find.byTooltip('查看群聊资料'));
    await tester.pumpAndSettle();
    expect(find.byType(GroupProfileScreen), findsOneWidget);
    expect(find.text('群聊资料'), findsOneWidget);
    expect(find.text('测试会话'), findsWidgets);
    expect(find.byType(AuthorScreen), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('聊天更多菜单可切换消息免打扰与置顶并持久化', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final im = _ChatIm(latestFirst: true);
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: im,
    );
    addTearDown(controller.dispose);
    await controller.init();

    await _pumpChat(tester, controller, _conversation());
    await tester.tap(find.byKey(const ValueKey('im_chat_more')));
    await tester.pumpAndSettle();

    expect(find.text('消息免打扰'), findsOneWidget);
    expect(find.text('置顶聊天'), findsOneWidget);
    expect(find.text('举报'), findsOneWidget);
    Switch switchOf(String key) => tester.widget<Switch>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(Switch),
      ),
    );
    expect(switchOf('im_menu_mute').value, isFalse);
    expect(switchOf('im_menu_pin').value, isFalse);

    await tester.tap(find.byKey(const ValueKey('im_menu_mute')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('im_menu_pin')));
    await tester.pumpAndSettle();
    expect(switchOf('im_menu_mute').value, isTrue);
    expect(switchOf('im_menu_pin').value, isTrue);

    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('im_muted_overrides')!), {
      '0:1:1:2': true,
    });
    expect(jsonDecode(prefs.getString('im_pinned_overrides')!), {
      '0:1:1:2': true,
    });

    await tester.tap(find.byKey(const ValueKey('im_menu_report')));
    await tester.pumpAndSettle();
    expect(find.text('举报该会话'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.text('举报该会话'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('私信表情面板支持互动、表情、收藏与 GIF 四个分组', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final requested = <String>[];
    final client = MockClient((request) async {
      requested.add(request.url.path);
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response(
          '',
          200,
          headers: {'set-cookie': 'ttwid=test-ttwid'},
        );
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return http.Response(
          '{"e":0,"web_id":"webid-123"}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/aweme/v1/web/emoji/list/') {
        return http.Response(
          jsonEncode({
            'status_code': 0,
            'emoji_list': [
              {
                'display_name': '[微笑]',
                'emoji_url': {
                  'url_list': ['https://example.com/smile.png'],
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (request.url.path == '/aweme/v1/web/im/strategy/config') {
        return http.Response(
          jsonEncode({
            'status_code': 0,
            'interactive_resource_config': {
              '互动表情': {
                'interactive_resources': [
                  {
                    'display_name': '续火花',
                    'static_url': 'https://example.com/xuhuohua.png',
                    'static_type': 'png',
                    'width': 100,
                    'height': 100,
                    'resource_type': 4,
                    'version': 2,
                    'biz_type': 1,
                    'extra': {'light_interaction': '续火花'},
                  },
                ],
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (request.url.path == '/aweme/v1/web/im/resource/list/aggregation/') {
        return http.Response(
          jsonEncode({
            'status_code': 0,
            'custom_sticker_page_list': {
              'resources': [
                {
                  'stickers': [
                    {
                      'display_name': '开心',
                      'id': 778899,
                      'animate_type': 'webp',
                      'width': 120,
                      'height': 120,
                      'resource_type': 2,
                      'static_url': {
                        'uri': 'static/fav',
                        'url_list': ['https://example.com/fav.webp'],
                      },
                    },
                  ],
                },
              ],
              'is_completed': true,
              'next_cursor': 0,
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (request.url.path == '/aweme/v1/web/im/resources/emoticon/trending') {
        return http.Response(
          jsonEncode({
            'status_code': 0,
            'emoticon_data': {
              'stickers': [
                {
                  'display_name': '猫猫',
                  'single_hey_can_id': 13572468,
                  'animate_type': 'gif',
                  'width': 200,
                  'height': 200,
                  'resource_type': 2,
                  'animate_url': {
                    'uri': 'gif/cat',
                    'url_list': ['https://example.com/cat.gif'],
                  },
                },
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 404);
    });
    final im = _ChatIm(latestFirst: true);
    final controller = AppController(
      api: DouyinWebApi(client: client),
      im: im,
    );
    addTearDown(controller.dispose);
    await controller.init();

    await _pumpChat(tester, controller, _conversation());
    await tester.tap(find.byTooltip('表情'));
    await tester.pumpAndSettle();

    expect(find.byType(ImEmojiPanel), findsOneWidget);
    expect(
      find.byKey(const ValueKey('im_emoji_tab_interactive')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('im_emoji_tab_emoji')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('im_emoji_tab_favorites')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('im_emoji_tab_gif')), findsOneWidget);
    expect(find.byTooltip('续火花'), findsOneWidget);

    // 收藏表情：切到收藏分组后按需拉取，点按发送表情消息。
    await tester.tap(find.byKey(const ValueKey('im_emoji_tab_favorites')));
    await tester.pumpAndSettle();
    expect(requested, contains('/aweme/v1/web/im/resource/list/aggregation/'));
    expect(find.byKey(const ValueKey('im_sticker_favorite_0')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('im_sticker_favorite_0')));
    await tester.pumpAndSettle();
    expect(im.sentStickers.map((sticker) => sticker.name), ['开心']);
    final fav = im.sentStickers.first;
    expect(fav.toMessageContent()['aweType'], 501);
    expect(fav.toMessageContent()['image_id'], 778899);

    // GIF 分组：同样按需加载并发送。
    await tester.tap(find.byKey(const ValueKey('im_emoji_tab_gif')));
    await tester.pumpAndSettle();
    expect(requested, contains('/aweme/v1/web/im/resources/emoticon/trending'));
    expect(find.byKey(const ValueKey('im_sticker_gif_0')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('im_sticker_gif_0')));
    await tester.pumpAndSettle();
    expect(im.sentStickers.map((sticker) => sticker.name), ['开心', '猫猫']);
    final gif = im.sentStickers.last;
    expect(gif.toMessageContent()['image_id'], 13572468);

    // 普通表情分组：点按插入输入框。
    await tester.tap(find.byKey(const ValueKey('im_emoji_tab_emoji')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('[微笑]'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '[微笑]',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('聊天页可发送图片私信并展示本地预览', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final im = _ChatIm(latestFirst: true);
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: im,
    );
    addTearDown(controller.dispose);
    await controller.init();
    final imageBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
      '+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );

    await _pumpChat(
      tester,
      controller,
      _conversation(),
      mediaPicker: (kind) async => ImMediaKind.image == kind
          ? PickedImMedia(name: 'photo.png', bytes: imageBytes)
          : null,
    );

    await tester.tap(find.byKey(const ValueKey('im_media_button')));
    await tester.pumpAndSettle();
    expect(find.text('发送图片'), findsOneWidget);
    expect(find.text('发送视频'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('im_media_pick_image')));
    await tester.pumpAndSettle();

    expect(im.sentImages, hasLength(1));
    expect(im.sentImages.single['name'], 'photo.png');
    expect(im.sentImages.single['bytes'], imageBytes);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Image && widget.image is MemoryImage,
      ),
      findsOneWidget,
    );
    expect(find.text('[图片]'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('发送视频自动抽取封面并本地展示封面', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final im = _ChatIm(latestFirst: true);
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: im,
    );
    addTearDown(controller.dispose);
    await controller.init();
    final imageBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
      '+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );
    final videoBytes = Uint8List.fromList([0, 1, 2, 3, 4]);
    final requestedKinds = <ImMediaKind>[];
    Uint8List? coveredVideo;
    String? coveredName;

    await _pumpChat(
      tester,
      controller,
      _conversation(),
      mediaPicker: (kind) async {
        requestedKinds.add(kind);
        if (kind == ImMediaKind.video) {
          return PickedImMedia(name: 'clip.mp4', bytes: videoBytes);
        }
        return PickedImMedia(name: 'manual-cover.png', bytes: imageBytes);
      },
      videoCoverGenerator: (bytes, name) async {
        coveredVideo = bytes;
        coveredName = name;
        return imageBytes;
      },
    );

    await tester.tap(find.byKey(const ValueKey('im_media_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('im_media_pick_video')));
    await tester.pumpAndSettle();

    // 自动抽帧成功时不再弹窗要求手选封面。
    expect(find.text('选择视频封面'), findsNothing);
    expect(requestedKinds, [ImMediaKind.video]);
    expect(coveredVideo, videoBytes);
    expect(coveredName, 'clip.mp4');
    expect(im.sentVideos, hasLength(1));
    expect(im.sentVideos.single['bytes'], videoBytes);
    expect(im.sentVideos.single['cover'], imageBytes);
    expect(im.sentVideos.single['name'], 'clip.mp4');
    expect(im.sentVideos.single['coverName'], 'cover.jpg');
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Image && widget.image is MemoryImage,
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('自动抽取封面失败时回退手动选择封面', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final im = _ChatIm(latestFirst: true);
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: im,
    );
    addTearDown(controller.dispose);
    await controller.init();
    final imageBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
      '+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );
    final videoBytes = Uint8List.fromList([0, 1, 2, 3, 4]);
    final requestedKinds = <ImMediaKind>[];

    await _pumpChat(
      tester,
      controller,
      _conversation(),
      mediaPicker: (kind) async {
        requestedKinds.add(kind);
        if (kind == ImMediaKind.video) {
          return PickedImMedia(name: 'clip.mp4', bytes: videoBytes);
        }
        return PickedImMedia(name: 'manual-cover.png', bytes: imageBytes);
      },
      videoCoverGenerator: (_, _) async => null,
    );

    await tester.tap(find.byKey(const ValueKey('im_media_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('im_media_pick_video')));
    await tester.pumpAndSettle();
    expect(find.text('选择视频封面'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('im_video_cover_confirm')));
    await tester.pumpAndSettle();

    expect(requestedKinds, [ImMediaKind.video, ImMediaKind.image]);
    expect(im.sentVideos, hasLength(1));
    expect(im.sentVideos.single['cover'], imageBytes);
    expect(im.sentVideos.single['coverName'], 'manual-cover.png');
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Image && widget.image is MemoryImage,
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('媒体上传失败时移除占位消息并提示原因', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final im = _ChatIm(latestFirst: true)..mediaError = '上传失败：请检查网络后重试';
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: im,
    );
    addTearDown(controller.dispose);
    await controller.init();
    final imageBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
      '+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );

    await _pumpChat(
      tester,
      controller,
      _conversation(),
      mediaPicker: (_) async =>
          PickedImMedia(name: 'photo.png', bytes: imageBytes),
    );
    await tester.tap(find.byKey(const ValueKey('im_media_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('im_media_pick_image')));
    await tester.pumpAndSettle();

    expect(find.text('上传失败：请检查网络后重试'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Image && widget.image is MemoryImage,
      ),
      findsNothing,
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
