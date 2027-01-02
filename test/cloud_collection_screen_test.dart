import 'dart:convert';

import 'package:doudou/screens/cloud_collection_screen.dart';
import 'package:doudou/services/douyin_signature.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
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

void main() {
  testWidgets('云端收藏夹支持重命名与删除', (tester) async {
    SharedPreferences.setMockInitialValues({
      'douyin_cookie': 'ttwid=user-ttwid; sessionid=user-session',
    });
    final captures = <http.Request>[];
    var folderName = '海边';
    var folderDeleted = false;
    final client = MockClient((request) async {
      captures.add(request);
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
      if (request.url.path == '/aweme/v1/web/collects/list/') {
        return _json({
          'status_code': 0,
          'has_more': 0,
          'cursor': 0,
          'collects_list': folderDeleted
              ? []
              : [
                  {
                    'collects_id_str': '3',
                    'collects_name': folderName,
                    'total_number': 2,
                    'status': 1,
                  },
                ],
        });
      }
      if (request.url.path == '/aweme/v1/web/collects/maintain/') {
        final action = request.url.queryParameters['action'];
        if (action == '0') {
          folderName =
              request.url.queryParameters['collects_name'] ?? folderName;
        } else if (action == '2') {
          folderDeleted = true;
        }
        return _json({'status_code': 0});
      }
      return http.Response('{}', 404);
    });
    final api = DouyinWebApi(
      client: client,
      signer: DouyinSigner(random: () => 0.5, clock: () => 1793923200000),
    )..allowUnsafeDirectWrites = true;
    final controller = AppController(api: api);
    addTearDown(controller.dispose);
    await controller.init();

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  key: const ValueKey('open_cloud_folders'),
                  onPressed: () => showCloudFoldersScreen(context),
                  child: const Text('打开收藏夹'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open_cloud_folders')));
    await tester.pumpAndSettle();
    expect(find.text('海边'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('cloud_folder_more_3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cloud_folder_rename_3')));
    await tester.pumpAndSettle();
    expect(find.text('重命名收藏夹'), findsOneWidget);
    // 目录里 status=1 表示私密，重命名弹窗应保持私密开关开启。
    final publicSwitch = tester.widget<Switch>(
      find.descendant(
        of: find.byKey(const ValueKey('cloud_folder_rename_public')),
        matching: find.byType(Switch),
      ),
    );
    expect(publicSwitch.value, isFalse);
    await tester.enterText(
      find.byKey(const ValueKey('cloud_folder_rename_name')),
      '山间',
    );
    await tester.tap(find.byKey(const ValueKey('cloud_folder_rename_confirm')));
    await tester.pumpAndSettle();

    final rename = captures.lastWhere(
      (request) =>
          request.url.path == '/aweme/v1/web/collects/maintain/' &&
          request.url.queryParameters['action'] == '0',
    );
    expect(rename.url.queryParameters['collects_id'], '3');
    expect(rename.url.queryParameters['collects_name'], '山间');
    expect(rename.url.queryParameters['secret'], '1');
    expect(find.text('山间'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('cloud_folder_more_3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cloud_folder_delete_3')));
    await tester.pumpAndSettle();
    expect(find.text('删除收藏夹'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('cloud_folder_delete_confirm')));
    await tester.pumpAndSettle();

    final deleted = captures.lastWhere(
      (request) =>
          request.url.path == '/aweme/v1/web/collects/maintain/' &&
          request.url.queryParameters['action'] == '2',
    );
    expect(deleted.url.queryParameters['collects_id'], '3');
    expect(deleted.url.queryParameters.containsKey('collects_name'), isFalse);
    expect(find.text('账号还没有云端收藏夹'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
