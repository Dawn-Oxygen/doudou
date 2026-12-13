import 'dart:convert';

import 'package:doudou/models/app_preferences.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/widgets/post_feed_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _post = VideoPost(
  id: 'post-1',
  description: '沉浸模式只保留这段标题 #话题',
  author: VideoAuthor(id: 'author', nickname: '作者', avatarUrl: ''),
  coverUrl: '',
  videoUrl: '',
  webUrl: '',
  likeCount: 10,
  commentCount: 2,
  shareCount: 3,
  collectCount: 4,
  duration: Duration(seconds: 10),
  images: ['https://example.com/image.jpg'],
  hashtags: [VideoTag(id: 'tag-1', name: '话题')],
  location: '上海',
  musicTitle: '原声',
);

Future<AppController> _pump(
  WidgetTester tester, {
  required bool immersive,
}) async {
  SharedPreferences.setMockInitialValues({
    'app_preferences': jsonEncode(
      AppPreferences(immersiveMode: immersive).toJson(),
    ),
  });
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
      child: const MaterialApp(
        home: Scaffold(body: PostFeedPage(post: _post, active: true)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  testWidgets('沉浸模式只保留视频标题', (tester) async {
    await _pump(tester, immersive: true);

    expect(
      find.textContaining('沉浸模式只保留这段标题', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('@作者'), findsNothing);
    expect(find.text('上海'), findsNothing);
    expect(find.text('更多'), findsNothing);
    expect(find.byIcon(Icons.favorite_border_rounded), findsNothing);
    expect(find.byIcon(Icons.music_note_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关闭沉浸模式后恢复作者与操作栏', (tester) async {
    final controller = await _pump(tester, immersive: true);
    await controller.updatePreferences(
      controller.preferences.copyWith(immersiveMode: false),
    );
    await tester.pumpAndSettle();

    expect(find.text('@作者'), findsOneWidget);
    expect(find.text('更多'), findsOneWidget);
    expect(find.text('上海'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('视频下方的作者、简介与原声使用白色文字', (tester) async {
    await _pump(tester, immersive: false);

    expect(tester.widget<Text>(find.text('@作者')).style?.color, Colors.white);
    expect(tester.widget<Text>(find.text('上海')).style?.color, Colors.white);
    expect(tester.widget<Text>(find.text('原声')).style?.color, Colors.white);

    final description = tester.widget<Text>(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            (widget.textSpan?.toPlainText().contains('沉浸模式') ?? false),
      ),
    );
    expect(description.style?.color, Colors.white);
    expect(tester.takeException(), isNull);
  });
}
