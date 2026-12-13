import 'package:doudou/models/video_post.dart';
import 'package:doudou/screens/collection_screen.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoPost _post(String id) => VideoPost(
  id: id,
  description: '作品 $id',
  author: VideoAuthor(id: 'author-$id', nickname: '作者', avatarUrl: ''),
  coverUrl: '',
  videoUrl: '',
  webUrl: 'https://www.douyin.com/video/$id',
  likeCount: 0,
  commentCount: 0,
  shareCount: 0,
  collectCount: 0,
  duration: Duration.zero,
);

AppController _controller() => AppController(
  api: DouyinWebApi(client: MockClient((_) async => http.Response('{}', 404))),
);

Future<void> _openFolder(
  WidgetTester tester,
  AppController controller,
  String name,
) async {
  await tester.pumpWidget(
    AppScope(
      controller: controller,
      child: const MaterialApp(home: CollectionScreen()),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(name));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('长按作品可从收藏夹移除', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = _controller();
    addTearDown(controller.dispose);
    final folder = await controller.createFolder('旅行');
    await controller.saveToFolder(folder.id, _post('p1'));

    await _openFolder(tester, controller, '旅行');

    expect(find.text('作品 p1'), findsOneWidget);
    expect(find.text('长按作品可移动或移除'), findsOneWidget);

    await tester.longPress(find.text('作品 p1'));
    await tester.pumpAndSettle();
    expect(find.text('从本收藏夹移除'), findsOneWidget);

    await tester.tap(find.text('从本收藏夹移除'));
    await tester.pumpAndSettle();

    expect(controller.folderPosts(folder.id), isEmpty);
    expect(find.text('旅行 · 0'), findsOneWidget);
    expect(find.textContaining('收藏夹还是空的'), findsOneWidget);
  });

  testWidgets('长按作品可移动到其他收藏夹', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = _controller();
    addTearDown(controller.dispose);
    final travel = await controller.createFolder('旅行');
    final food = await controller.createFolder('美食');
    await controller.saveToFolder(travel.id, _post('p1'));

    await _openFolder(tester, controller, '旅行');

    await tester.longPress(find.text('作品 p1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移动到其他收藏夹'));
    await tester.pumpAndSettle();

    expect(find.text('1 个可选'), findsOneWidget);
    await tester.tap(find.text('美食'));
    await tester.pumpAndSettle();

    expect(controller.folderPosts(travel.id), isEmpty);
    expect(controller.folderPosts(food.id).map((post) => post.id), ['p1']);
    expect(find.textContaining('已移动到「美食」'), findsOneWidget);
  });

  testWidgets('可新建收藏夹并移动作品', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = _controller();
    addTearDown(controller.dispose);
    final travel = await controller.createFolder('旅行');
    await controller.saveToFolder(travel.id, _post('p1'));

    await _openFolder(tester, controller, '旅行');

    await tester.longPress(find.text('作品 p1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移动到其他收藏夹'));
    await tester.pumpAndSettle();

    expect(find.text('暂无其他收藏夹'), findsOneWidget);
    await tester.tap(find.text('新建收藏夹并移动'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '灵感');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(controller.folderPosts(travel.id), isEmpty);
    final created = controller.folders.firstWhere(
      (folder) => folder.name == '灵感',
    );
    expect(controller.folderPosts(created.id).map((post) => post.id), ['p1']);
  });
}
