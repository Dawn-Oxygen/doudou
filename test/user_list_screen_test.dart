import 'dart:convert';

import 'package:doudou/screens/user_list_screen.dart';
import 'package:doudou/services/douyin_signature.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  testWidgets('关注列表加载并展示用户', (tester) async {
    final client = MockClient((request) async {
      if (request.url.host == 'ttwid.bytedance.com') {
        return http.Response('', 200, headers: {'set-cookie': 'ttwid=test'});
      }
      if (request.url.host == 'mcs.zijieapi.com') {
        return _json({'e': 0, 'web_id': 'webid-123'});
      }
      if (request.url.path == '/aweme/v1/web/user/following/list/') {
        return _json({
          'status_code': 0,
          'followings': [
            {
              'user': {
                'sec_uid': 'following-1',
                'nickname': '关注的人',
                'avatar_thumb': {'url_list': <String>[]},
              },
            },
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
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(
          home: UserListScreen(
            secUid: 'author-1',
            title: '关注列表',
            followers: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('关注列表'), findsOneWidget);
    expect(find.text('关注的人'), findsOneWidget);
  });
}
