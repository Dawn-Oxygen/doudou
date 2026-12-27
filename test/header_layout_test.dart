import 'package:doudou/screens/home_screen.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('顶栏按钮分布在两侧，分段按钮居中', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((_) async => http.Response('{}', 404)),
      ),
    );
    await controller.init();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pump();

    final screenWidth = tester.getSize(find.byType(HomeScreen)).width;
    final settings = tester.getCenter(find.byIcon(Icons.tune_rounded));
    final search = tester.getCenter(find.byIcon(Icons.search_rounded));
    final segments = tester.getRect(find.byType(SegmentedButton<bool>));

    expect(settings.dx, lessThan(80));
    expect(search.dx, greaterThan(screenWidth - 80));
    expect(segments.center.dx, closeTo(screenWidth / 2, 1));
  });

  testWidgets('双击「推荐」重新拉取推荐流', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var feedCalls = 0;
    final controller = AppController(
      api: DouyinWebApi(
        client: MockClient((request) async {
          if (request.url.host == 'ttwid.bytedance.com') {
            return http.Response(
              '',
              200,
              headers: {'set-cookie': 'ttwid=test-ttwid; Path=/'},
            );
          }
          if (request.url.host == 'mcs.zijieapi.com') {
            return http.Response('{"e":0,"web_id":"webid-123"}', 200);
          }
          if (request.url.path == '/aweme/v1/web/tab/feed/') feedCalls += 1;
          return http.Response('{}', 404);
        }),
      ),
    );
    await controller.init();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final before = feedCalls;
    final recommend = find.text('推荐');
    expect(recommend, findsOneWidget);
    await tester.tap(recommend);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(recommend);
    await tester.pumpAndSettle();

    expect(feedCalls, greaterThan(before));
  });
}
