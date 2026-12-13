import 'package:doudou/models/app_preferences.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/services/cover_color.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeCoverColors extends CoverColorExtractor {
  _FakeCoverColors({this.color})
    : super(
        DouyinWebApi(client: MockClient((_) async => http.Response('{}', 404))),
      );

  final Color? color;
  final calls = <String>[];

  @override
  Future<Color?> extract(String coverUrl) async {
    calls.add(coverUrl);
    return color;
  }
}

VideoPost _post(String id, String coverUrl) => VideoPost(
  id: id,
  description: '作品 $id',
  author: VideoAuthor(id: 'author', nickname: '作者', avatarUrl: ''),
  coverUrl: coverUrl,
  videoUrl: '',
  webUrl: '',
  likeCount: 0,
  commentCount: 0,
  shareCount: 0,
  collectCount: 0,
  duration: const Duration(seconds: 10),
);

AppController _controller(CoverColorExtractor coverColors) => AppController(
  api: DouyinWebApi(client: MockClient((_) async => http.Response('{}', 404))),
  coverColors: coverColors,
);

void main() {
  test('动态取色跟随当前作品封面并缓存结果', () async {
    SharedPreferences.setMockInitialValues({});
    final coverColors = _FakeCoverColors(color: const Color(0xFF3366CC));
    final controller = _controller(coverColors);
    addTearDown(controller.dispose);
    await controller.init();
    await controller.updatePreferences(
      controller.preferences.copyWith(dynamicColor: true),
    );

    final post = _post('a', 'https://example.com/a.jpg');
    await controller.updateDynamicColorFromPost(post);
    expect(controller.themeSeedColor, const Color(0xFF3366CC));

    await controller.updateDynamicColorFromPost(post);
    expect(coverColors.calls, hasLength(1), reason: '同一封面不应重复取色');

    await controller.updatePreferences(
      controller.preferences.copyWith(dynamicColor: false),
    );
    expect(controller.themeSeedColor, AppColor.blue.seed);
  });

  test('取色失败时回退到手动主题色', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = _controller(_FakeCoverColors());
    addTearDown(controller.dispose);
    await controller.init();
    await controller.updatePreferences(
      controller.preferences.copyWith(dynamicColor: true),
    );

    await controller.updateDynamicColorFromPost(
      _post('a', 'https://example.com/a.jpg'),
    );
    expect(controller.themeSeedColor, AppColor.blue.seed);
  });

  test('关闭动态取色时不请求封面', () async {
    SharedPreferences.setMockInitialValues({});
    final coverColors = _FakeCoverColors(color: const Color(0xFF3366CC));
    final controller = _controller(coverColors);
    addTearDown(controller.dispose);
    await controller.init();

    await controller.updateDynamicColorFromPost(
      _post('a', 'https://example.com/a.jpg'),
    );
    expect(coverColors.calls, isEmpty);
    expect(controller.themeSeedColor, AppColor.blue.seed);
  });
}
