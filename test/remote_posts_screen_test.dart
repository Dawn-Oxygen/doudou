import 'package:doudou/models/video_post.dart';
import 'package:doudou/screens/remote_posts_screen.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/widgets/post_grid.dart';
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
  likeCount: 1,
  commentCount: 0,
  shareCount: 0,
  collectCount: 0,
  duration: const Duration(seconds: 10),
);

Future<AppController> _controller() async {
  SharedPreferences.setMockInitialValues({});
  final controller = AppController(
    api: DouyinWebApi(
      client: MockClient((_) async => http.Response('{}', 404)),
    ),
  );
  await controller.init();
  addTearDown(controller.dispose);
  return controller;
}

void main() {
  testWidgets('云端作品网格展示标题、数量与作品', (tester) async {
    final controller = await _controller();
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: MaterialApp(
          home: RemotePostsScreen(
            title: '云端收藏',
            loader: (_, _) async => VideoPage(
              items: [_post('cloud-1')],
              cursor: null,
              hasMore: false,
            ),
            emptyText: '没有内容',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('云端收藏'), findsOneWidget);
    expect(find.text('1 条'), findsOneWidget);
    expect(find.byType(PostGridCard), findsOneWidget);
  });

  testWidgets('云端作品网格为空时展示自定义提示', (tester) async {
    final controller = await _controller();
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: MaterialApp(
          home: RemotePostsScreen(
            title: '云端历史',
            loader: (_, _) async =>
                const VideoPage(items: [], cursor: null, hasMore: false),
            emptyText: '云端还没有观看记录',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('云端还没有观看记录'), findsOneWidget);
    expect(find.byType(PostGridCard), findsNothing);
  });

  testWidgets('收藏夹作品网格支持确认后移出作品', (tester) async {
    final controller = await _controller();
    final removed = <String>[];
    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: MaterialApp(
          home: RemotePostsScreen(
            title: '海边',
            loader: (_, _) async => VideoPage(
              items: [_post('f1'), _post('f2')],
              cursor: null,
              hasMore: false,
            ),
            emptyText: '没有内容',
            removeLabel: '移出收藏夹',
            onRemovePost: (post) async => removed.add(post.id),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PostGridCard), findsNWidgets(2));

    await tester.tap(find.byKey(const ValueKey('post_remove_f1')));
    await tester.pumpAndSettle();
    expect(find.text('移出收藏夹'), findsWidgets);
    expect(find.byKey(const ValueKey('post_remove_confirm')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('post_remove_cancel')));
    await tester.pumpAndSettle();
    expect(removed, isEmpty);
    expect(find.byType(PostGridCard), findsNWidgets(2));

    await tester.tap(find.byKey(const ValueKey('post_remove_f1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('post_remove_confirm')));
    await tester.pumpAndSettle();
    expect(removed, ['f1']);
    expect(find.byType(PostGridCard), findsOneWidget);
    expect(find.text('已移出收藏夹'), findsOneWidget);
  });
}
