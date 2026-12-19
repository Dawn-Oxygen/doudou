import 'dart:convert';

import 'package:doudou/models/im_models.dart';
import 'package:doudou/screens/im_chat_screen.dart';
import 'package:doudou/services/douyin_im_api.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/theme/app_theme.dart';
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

  @override
  Future<ImConversation> refresh(ImConversation conversation) async =>
      conversation;

  @override
  Future<BigInt> sendText(String text, ImConversation conversation) async {
    sent.add(text);
    return BigInt.from(999);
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

ImConversation _conversation() => ImConversation(
  id: '0:1:1:2',
  shortId: BigInt.from(99),
  type: 1,
  name: '测试会话',
  lastMessage: _message(13, '今天二'),
);

Future<void> _pumpChat(
  WidgetTester tester,
  AppController controller,
  ImConversation conversation,
) async {
  await tester.pumpWidget(
    AppScope(
      controller: controller,
      child: MaterialApp(
        theme: AppTheme.light(),
        home: ImChatScreen(conversation: conversation),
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
}
