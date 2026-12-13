import 'dart:convert';

import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _aweme(String id, String authorId) => {
  'aweme_id': id,
  'desc': '作品 $id',
  'create_time': 1714000000,
  'author': {
    'sec_uid': authorId,
    'nickname': '作者 $authorId',
    'avatar_thumb': {
      'url_list': ['https://example.com/avatar.jpg'],
    },
  },
  'video': {
    'play_addr': {
      'url_list': ['https://example.com/$id.mp4'],
    },
    'cover': {
      'url_list': ['https://example.com/cover.jpg'],
    },
    'duration': 12000,
  },
  'statistics': {'digg_count': 10, 'comment_count': 2},
};

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

AppController _controller() => AppController(
  api: DouyinWebApi(
    client: MockClient((request) async {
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
      if (request.url.path == '/aweme/v1/web/tab/feed/') {
        return _json({
          'status_code': 0,
          'aweme_list': [_aweme('a', 'author-a'), _aweme('b', 'author-b')],
          'has_more': 0,
        });
      }
      return http.Response('{}', 404);
    }),
  ),
);

Future<void> _settle(AppController controller) async {
  for (
    var i = 0;
    i < 100 && (controller.loadingFeed || controller.posts.isEmpty);
    i++
  ) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<AppController> _ready() async {
  final controller = _controller();
  await controller.init();
  await _settle(controller);
  addTearDown(controller.dispose);
  return controller;
}

/// 模拟重启：新的控制器读取同一份本机存储。
Future<AppController> _restart() async {
  final controller = _controller();
  await controller.init();
  await _settle(controller);
  addTearDown(controller.dispose);
  return controller;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('播放进度记忆', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('过短的位置不记录，达到阈值后记录并跨重启保留', () async {
      final controller = await _ready();
      await controller.saveProgress(
        'a',
        position: const Duration(seconds: 2),
        duration: const Duration(minutes: 3),
      );
      expect(controller.progressOf('a'), isNull);

      await controller.saveProgress(
        'a',
        position: const Duration(seconds: 30),
        duration: const Duration(minutes: 3),
      );
      expect(controller.progressOf('a'), 30000);

      final restarted = await _restart();
      expect(restarted.progressOf('a'), 30000);
    });

    test('接近结尾时视为看完并清除记录', () async {
      final controller = await _ready();
      await controller.saveProgress(
        'a',
        position: const Duration(seconds: 30),
        duration: const Duration(minutes: 3),
      );
      expect(controller.progressOf('a'), isNotNull);

      await controller.saveProgress(
        'a',
        position: const Duration(seconds: 178),
        duration: const Duration(minutes: 3),
      );
      expect(controller.progressOf('a'), isNull);
    });

    test('关闭开关后不再记录，清空接口会移除全部进度', () async {
      final controller = await _ready();
      await controller.updatePreferences(
        controller.preferences.copyWith(resumePlayback: false),
      );
      await controller.saveProgress(
        'a',
        position: const Duration(seconds: 30),
        duration: const Duration(minutes: 3),
      );
      expect(controller.progressOf('a'), isNull);

      await controller.updatePreferences(
        controller.preferences.copyWith(resumePlayback: true),
      );
      await controller.saveProgress(
        'a',
        position: const Duration(seconds: 30),
        duration: const Duration(minutes: 3),
      );
      expect(controller.progressCount, 1);

      await controller.clearAllProgress();
      expect(controller.progressCount, 0);
      expect(controller.progressOf('a'), isNull);
    });
  });

  group('不感兴趣与屏蔽', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('屏蔽作品后立即移出推荐流，并在重新加载时继续过滤', () async {
      final controller = await _ready();
      expect(controller.posts.map((post) => post.id), containsAll(['a', 'b']));

      await controller.hidePost(
        controller.posts.firstWhere((p) => p.id == 'a'),
      );
      expect(controller.posts.map((post) => post.id), isNot(contains('a')));
      expect(controller.hiddenCount, 1);

      await controller.loadFeed(force: true);
      expect(controller.posts.map((post) => post.id), isNot(contains('a')));
    });

    test('屏蔽作者后该作者的作品不再进入推荐流', () async {
      final controller = await _ready();
      final target = controller.posts.firstWhere((post) => post.id == 'a');
      await controller.hidePost(target, alsoAuthor: true);

      expect(controller.isAuthorHidden('author-a'), isTrue);
      expect(controller.hiddenAuthors, contains('author-a'));

      await controller.loadFeed(force: true);
      expect(
        controller.posts.map((post) => post.author.id),
        isNot(contains('author-a')),
      );
    });

    test('屏蔽记录跨重启保留，撤销与清空后可恢复', () async {
      final controller = await _ready();
      final target = controller.posts.firstWhere((post) => post.id == 'a');
      await controller.hidePost(target, alsoAuthor: true);

      final restarted = await _restart();
      expect(restarted.hiddenCount, 2);

      await restarted.unhidePost('a');
      await restarted.unhideAuthor('author-a');
      expect(restarted.hiddenCount, 0);

      await restarted.hidePost(target);
      expect(restarted.hiddenCount, 1);
      await restarted.clearHidden();
      expect(restarted.hiddenCount, 0);
    });
  });
}
