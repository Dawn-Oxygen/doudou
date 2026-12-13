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
}
