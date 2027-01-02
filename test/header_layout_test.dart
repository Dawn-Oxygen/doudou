import 'package:doudou/screens/home_screen.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('顶栏左侧为布局切换，搜索在右，分段按钮居中', (tester) async {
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
    final toggle = tester.getCenter(
      find.byKey(const ValueKey('home_layout_toggle')),
    );
    final search = tester.getCenter(find.byIcon(Icons.search_rounded));
    final segments = tester.getRect(find.byType(SegmentedButton<bool>));

    expect(toggle.dx, lessThan(80));
    expect(search.dx, greaterThan(screenWidth - 80));
    expect(segments.center.dx, closeTo(screenWidth / 2, 1));
    expect(find.byIcon(Icons.tune_rounded), findsNothing);
  });

  testWidgets('首页分段按钮使用 M3 轮廓、secondaryContainer 选中态与勾选图标', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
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

    final button = tester.widget<SegmentedButton<bool>>(
      find.byType(SegmentedButton<bool>),
    );
    final darkScheme = AppTheme.colorScheme(
      controller.themeSeedColor,
      Brightness.dark,
    );
    expect(button.showSelectedIcon, isTrue);
    expect(find.byIcon(Icons.check), findsOneWidget);
    final style = button.style!;
    final selectedStates = {WidgetState.selected};
    expect(
      style.backgroundColor?.resolve(selectedStates),
      darkScheme.secondaryContainer,
    );
    expect(
      style.foregroundColor?.resolve(selectedStates),
      darkScheme.onSecondaryContainer,
    );
    expect(style.backgroundColor?.resolve(const {}), AppTheme.transparent);
    final side = style.side?.resolve(const {});
    expect(side, isNotNull);
    expect(side!.width, 1);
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

  testWidgets('320 窄屏下顶栏按钮与分段按钮互不重叠', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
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

    final toggle = tester.getRect(find.byIcon(Icons.grid_view_rounded));
    final segments = tester.getRect(find.byType(SegmentedButton<bool>));
    final live = tester.getRect(find.byIcon(Icons.live_tv_rounded));
    final search = tester.getRect(find.byIcon(Icons.search_rounded));
    expect(toggle.left, greaterThanOrEqualTo(0));
    expect(segments.left, greaterThanOrEqualTo(toggle.right));
    expect(segments.right, lessThanOrEqualTo(live.left));
    expect(search.right, lessThanOrEqualTo(320));
  });
}
