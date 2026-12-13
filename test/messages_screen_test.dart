import 'package:doudou/models/im_models.dart';
import 'package:doudou/screens/messages_screen.dart';
import 'package:doudou/services/douyin_im_api.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CountingIm extends DouyinImApi {
  _CountingIm()
    : super(
        DouyinWebApi(client: MockClient((_) async => http.Response('{}', 404))),
      );

  int loads = 0;

  @override
  Future<List<ImConversation>> loadConversations({int maxPages = 8}) async {
    loads++;
    return const [];
  }
}

void main() {
  testWidgets('切换到消息页会强制刷新私信会话', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final im = _CountingIm();
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
      im: im,
    );
    addTearDown(controller.dispose);
    await controller.init();

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(home: MessagesScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(im.loads, 0, reason: '未进入消息页时不应预加载会话');

    controller.setNavigationIndex(1);
    await tester.pumpAndSettle();
    expect(im.loads, 1);

    controller.setNavigationIndex(0);
    await tester.pumpAndSettle();
    controller.setNavigationIndex(1);
    await tester.pumpAndSettle();
    expect(im.loads, 2, reason: '再次进入消息页需要拉取最新会话');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
