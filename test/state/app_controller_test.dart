import 'dart:convert';

import 'package:doudou/models/app_preferences.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<AppController> _controller() async {
  final controller = AppController(
    api: DouyinWebApi(
      client: MockClient((_) async => http.Response('{}', 404)),
    ),
  );
  await controller.init();
  await Future<void>.delayed(Duration.zero);
  addTearDown(controller.dispose);
  return controller;
}

const _post = VideoPost(
  id: 'local-post',
  description: '作品',
  author: VideoAuthor(id: 'author', nickname: '作者', avatarUrl: ''),
  coverUrl: '',
  videoUrl: '',
  webUrl: '',
  likeCount: 0,
  commentCount: 0,
  shareCount: 0,
  collectCount: 0,
  duration: Duration.zero,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('$AppController custom preferences', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('defaults load without introducing persisted values', () async {
      final controller = await _controller();
      expect(controller.preferences.toJson(), const AppPreferences().toJson());
      expect(
        (await SharedPreferences.getInstance()).containsKey('app_preferences'),
        isFalse,
      );
    });

    test('removes legacy local profile preferences on init', () async {
      SharedPreferences.setMockInitialValues({
        'profile_name': '抖音访客',
        'profile_bio': '旧简介',
      });
      await _controller();
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.containsKey('profile_name'), isFalse);
      expect(preferences.containsKey('profile_bio'), isFalse);
    });

    test('updates notify and persist all preferences across restart', () async {
      final controller = await _controller();
      var notifications = 0;
      var preferenceNotifications = 0;
      controller.addListener(() => notifications++);
      controller.preferencesNotifier.addListener(
        () => preferenceNotifications++,
      );
      const value = AppPreferences(
        color: AppColor.violet,
        textScale: 1.3,
        gridDensity: GridDensity.compact,
        showPostDetails: false,
        recordWatchHistory: false,
        recordSearchHistory: false,
        startupPage: StartupPage.profile,
        autoPlay: false,
        loopPlayback: false,
        playbackSpeed: 1.25,
        videoFit: VideoFit.contain,
      );
      await controller.updatePreferences(value);
      expect(notifications, 1);
      expect(preferenceNotifications, 1);
      expect(
        jsonDecode(
          (await SharedPreferences.getInstance()).getString('app_preferences')!,
        ),
        value.toJson(),
      );
      expect(controller.navigationIndex, 0);
      final restarted = await _controller();
      expect(restarted.preferences.toJson(), value.toJson());
      expect(restarted.navigationIndex, 2);
    });

    for (final page in StartupPage.values) {
      test(
        'startup ${page.name} uses shell index and only affects next startup',
        () async {
          SharedPreferences.setMockInitialValues({
            'app_preferences': jsonEncode(
              AppPreferences(startupPage: page).toJson(),
            ),
          });
          final controller = await _controller();
          expect(controller.navigationIndex, page.navigationIndex);
          final other = page == StartupPage.home
              ? StartupPage.profile
              : StartupPage.home;
          await controller.updatePreferences(
            controller.preferences.copyWith(startupPage: other),
          );
          expect(controller.navigationIndex, page.navigationIndex);
          await controller.resetPreferences();
          expect(controller.navigationIndex, page.navigationIndex);
          final restarted = await _controller();
          expect(restarted.navigationIndex, 0);
        },
      );
    }

    for (final raw in ['{broken', '[]', 'null']) {
      test('invalid storage $raw does not prevent startup', () async {
        SharedPreferences.setMockInitialValues({'app_preferences': raw});
        final controller = await _controller();
        expect(
          controller.preferences.toJson(),
          const AppPreferences().toJson(),
        );
      });
    }

    test(
      'recording switches preserve old records and stop new additions',
      () async {
        final controller = await _controller();
        await controller.recordHistory(_post);
        await controller.rememberSearch('已有搜索');
        await controller.updatePreferences(
          controller.preferences.copyWith(
            recordWatchHistory: false,
            recordSearchHistory: false,
          ),
        );
        final before = (await SharedPreferences.getInstance()).getString(
          'history_posts',
        );
        await controller.recordHistory(
          const VideoPost(
            id: 'new-post',
            description: '不应保存',
            author: VideoAuthor(id: 'author', nickname: '作者', avatarUrl: ''),
            coverUrl: '',
            videoUrl: '',
            webUrl: '',
            likeCount: 0,
            commentCount: 0,
            shareCount: 0,
            collectCount: 0,
            duration: Duration.zero,
          ),
        );
        await controller.rememberSearch('不应保存');
        expect(controller.historyPosts.single.description, '作品');
        expect(controller.searchHistory, ['已有搜索']);
        expect(
          (await SharedPreferences.getInstance()).getString('history_posts'),
          before,
        );
        await controller.updatePreferences(
          controller.preferences.copyWith(
            recordWatchHistory: true,
            recordSearchHistory: true,
          ),
        );
        await controller.rememberSearch('重新保存');
        await controller.clearHistory();
        await controller.recordHistory(_post);
        expect(controller.historyPosts.single.id, _post.id);
        expect(controller.searchHistory, ['重新保存', '已有搜索']);
      },
    );

    test('reset restores defaults but preserves identity configuration and records', () async {
      SharedPreferences.setMockInitialValues({
        'douyin_cookie': 'ttwid=own-session; sessionid=own-login',
        'douyin_proxy': 'http://127.0.0.1:8097',
      });
      final controller = await _controller();
      await controller.recordHistory(_post);
      await controller.rememberSearch('本机搜索');
      await controller.setThemeMode(ThemeMode.dark);
      await controller.updatePreferences(
        const AppPreferences(color: AppColor.blue, textScale: 1.3),
      );
      await controller.resetPreferences();
      expect(controller.preferences.toJson(), const AppPreferences().toJson());
      expect(controller.themeMode, ThemeMode.system);
      expect(controller.hasCookie, isTrue);
      expect(controller.historyPosts.single.id, _post.id);
      expect(controller.searchHistory, ['本机搜索']);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.containsKey('theme_mode'), isFalse);
      expect(preferences.containsKey('app_preferences'), isFalse);
      expect(preferences.getString('douyin_proxy'), 'http://127.0.0.1:8097');
      expect(preferences.getString('douyin_cookie'), contains('own-login'));
      final restarted = await _controller();
      expect(restarted.preferences.toJson(), const AppPreferences().toJson());
      expect(restarted.historyPosts.single.id, _post.id);
      expect(restarted.searchHistory, ['本机搜索']);
    });

    test('写接口未确认时回滚点赞、收藏与关注状态', () async {
      SharedPreferences.setMockInitialValues({
        'douyin_cookie': 'ttwid=own-session; sessionid=own-login',
      });
      final client = MockClient((request) async {
        if (request.url.host == 'mcs.zijieapi.com') {
          return http.Response(
            '{"e":0,"web_id":"webid-123"}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/aweme/v1/web/user/profile/other/') {
          return http.Response(
            '{"status_code":0,"user":{"uid":"123456","sec_uid":"author"}}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        // 写接口返回 200 空响应：抖音风控或未确认，不能当作成功。
        return http.Response('', 200);
      });
      final controller = AppController(api: DouyinWebApi(client: client));
      await controller.init();
      addTearDown(controller.dispose);

      expect(await controller.toggleLike(_post), isFalse);
      expect(controller.isLiked(_post), isFalse);
      expect(controller.interactionError, isNotEmpty);

      expect(await controller.toggleSave(_post), isFalse);
      expect(controller.isSaved(_post), isFalse);
      expect(controller.interactionError, isNotEmpty);

      expect(await controller.toggleAuthorFollow(_post.author.id), isFalse);
      expect(controller.isFollowingAuthor(_post.author.id), isFalse);

      final stored = await SharedPreferences.getInstance();
      expect(stored.containsKey('liked_posts'), isFalse);
      expect(stored.containsKey('saved_posts'), isFalse);
      expect(stored.containsKey('following_authors'), isFalse);

      final restart = await _controller();
      expect(restart.isLiked(_post), isFalse);
      expect(restart.isSaved(_post), isFalse);
      expect(restart.isFollowingAuthor(_post.author.id), isFalse);
    });
  });
}
