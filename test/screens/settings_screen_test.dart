import 'dart:convert';

import 'package:doudou/models/app_preferences.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/screens/settings_screen.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _historyPost = VideoPost(
  id: 'existing-post',
  description: '已有作品',
  author: VideoAuthor(id: 'author', nickname: '作者', avatarUrl: ''),
  coverUrl: '',
  videoUrl: '',
  webUrl: '',
  likeCount: 0,
  commentCount: 0,
  shareCount: 0,
  collectCount: 0,
  duration: Duration(seconds: 10),
);

Future<AppController> _pumpSettings(
  WidgetTester tester, {
  Size size = const Size(480, 900),
  double systemTextScale = 1,
  Map<String, Object> initialValues = const {},
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  SharedPreferences.setMockInitialValues(initialValues);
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
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, child) => MaterialApp(
          theme: AppTheme.light(seedColor: controller.preferences.color.seed),
          darkTheme: AppTheme.dark(
            seedColor: controller.preferences.color.seed,
          ),
          themeMode: controller.themeMode,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(
                systemTextScale * controller.preferences.textScale,
              ),
            ),
            child: child!,
          ),
          home: const SettingsScreen(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return controller;
}

Future<void> _revealSetting(WidgetTester tester, Finder target) async {
  final scrollable = find.byType(Scrollable).first;
  if (target.evaluate().isEmpty) {
    tester.state<ScrollableState>(scrollable).position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(target, 160, scrollable: scrollable);
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _tapSetting(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await _revealSetting(tester, target);
  await tester.tap(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _expectStoredPreferences(AppPreferences expected) async {
  final stored = await SharedPreferences.getInstance();
  expect(jsonDecode(stored.getString('app_preferences')!), expected.toJson());
}

Future<void> _changeTheme(
  WidgetTester tester,
  AppController controller,
  ThemeMode mode,
  String label,
) async {
  final control = find.byType(SegmentedButton<ThemeMode>);
  await _revealSetting(tester, control);
  final option = find.descendant(of: control, matching: find.text(label));
  await tester.ensureVisible(option);
  await tester.tap(option);
  await tester.pumpAndSettle();
  expect(controller.themeMode, mode);
  expect(tester.takeException(), isNull);
}

void main() {
  group('$SettingsScreen responsive appearance controls', () {
    final states = <String, (Size, double)>{
      'narrow': (const Size(320, 568), 1),
      'large text': (const Size(320, 568), 2),
      'desktop': (const Size(1440, 900), 1),
    };
    for (final state in states.entries) {
      testWidgets('${state.key} changes appearance without overflow', (
        tester,
      ) async {
        final controller = await _pumpSettings(
          tester,
          size: state.value.$1,
          systemTextScale: state.value.$2,
        );
        await _changeTheme(tester, controller, ThemeMode.dark, '深色');
        await _changeTheme(tester, controller, ThemeMode.light, '浅色');
        await _changeTheme(tester, controller, ThemeMode.system, '跟随系统');
      });
    }
  });

  group('$SettingsScreen customization controls', () {
    testWidgets('all choices and switches update only their preference', (
      tester,
    ) async {
      final controller = await _pumpSettings(tester);
      var expected = const AppPreferences();
      expect(find.text('接口与设置'), findsOneWidget);
      expect(controller.preferences.toJson(), expected.toJson());
      final navigationIndex = controller.navigationIndex;

      for (final page in StartupPage.values) {
        final key = 'settings_startup_${page.name}';
        await _tapSetting(tester, key);
        expected = expected.copyWith(startupPage: page);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(controller.navigationIndex, navigationIndex);
        final target = find.byKey(ValueKey(key));
        final chip = tester.widget<ChoiceChip>(target);
        expect(chip.selected, isTrue);
        expect(chip.showCheckmark, isTrue);
        expect(
          find.descendant(of: target, matching: find.text(page.label)),
          findsOneWidget,
        );
        await _expectStoredPreferences(expected);
      }
      for (final color in AppColor.values) {
        final key = 'settings_color_${color.name}';
        await _tapSetting(tester, key);
        expected = expected.copyWith(color: color);
        expect(controller.preferences.toJson(), expected.toJson());
        final target = find.byKey(ValueKey(key));
        final chip = tester.widget<ChoiceChip>(target);
        expect(chip.selected, isTrue);
        expect(chip.showCheckmark, isTrue);
        expect(
          find.descendant(of: target, matching: find.text(color.label)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: target,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Container &&
                  widget.decoration is BoxDecoration &&
                  (widget.decoration! as BoxDecoration).color == color.seed &&
                  (widget.decoration! as BoxDecoration).shape ==
                      BoxShape.circle,
            ),
          ),
          findsOneWidget,
        );
      }
      for (final scale in AppPreferences.textScales) {
        final key = 'settings_text_scale_${(scale * 100).round()}';
        await _tapSetting(tester, key);
        expected = expected.copyWith(textScale: scale);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(
          tester.widget<ChoiceChip>(find.byKey(ValueKey(key))).selected,
          isTrue,
        );
        expect(
          MediaQuery.textScalerOf(tester.element(find.byKey(ValueKey(key))))
              .scale(10),
          closeTo(10 * scale, 0.001),
        );
      }
      for (final value in [false, true]) {
        await _tapSetting(tester, 'settings_auto_play');
        expected = expected.copyWith(autoPlay: value);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(
          tester
              .widget<SwitchListTile>(
                find.byKey(const ValueKey('settings_auto_play')),
              )
              .value,
          value,
        );
        await _expectStoredPreferences(expected);
        await _tapSetting(tester, 'settings_loop_playback');
        expected = expected.copyWith(loopPlayback: value);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(
          tester
              .widget<SwitchListTile>(
                find.byKey(const ValueKey('settings_loop_playback')),
              )
              .value,
          value,
        );
        await _expectStoredPreferences(expected);
      }
      for (final speed in AppPreferences.playbackSpeeds) {
        final key = 'settings_playback_speed_$speed';
        await _tapSetting(tester, key);
        expected = expected.copyWith(playbackSpeed: speed);
        expect(controller.preferences.toJson(), expected.toJson());
        final target = find.byKey(ValueKey(key));
        final chip = tester.widget<ChoiceChip>(target);
        expect(chip.selected, isTrue);
        expect(chip.showCheckmark, isTrue);
        expect(
          find.descendant(of: target, matching: find.text('$speed×')),
          findsOneWidget,
        );
        await _expectStoredPreferences(expected);
      }
      for (final fit in VideoFit.values) {
        final key = 'settings_video_fit_${fit.name}';
        await _tapSetting(tester, key);
        expected = expected.copyWith(videoFit: fit);
        expect(controller.preferences.toJson(), expected.toJson());
        final target = find.byKey(ValueKey(key));
        final chip = tester.widget<ChoiceChip>(target);
        expect(chip.selected, isTrue);
        expect(chip.showCheckmark, isTrue);
        expect(
          find.descendant(of: target, matching: find.text(fit.label)),
          findsOneWidget,
        );
        await _expectStoredPreferences(expected);
      }
      for (final density in GridDensity.values) {
        final key = 'settings_grid_${density.name}';
        await _tapSetting(tester, key);
        expected = expected.copyWith(gridDensity: density);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(
          tester.widget<ChoiceChip>(find.byKey(ValueKey(key))).selected,
          isTrue,
        );
      }
      for (final value in [false, true]) {
        await _tapSetting(tester, 'settings_show_post_details');
        expected = expected.copyWith(showPostDetails: value);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(
          tester
              .widget<SwitchListTile>(
                find.byKey(const ValueKey('settings_show_post_details')),
              )
              .value,
          value,
        );
        await _tapSetting(tester, 'settings_record_watch_history');
        expected = expected.copyWith(recordWatchHistory: value);
        expect(controller.preferences.toJson(), expected.toJson());
        await _tapSetting(tester, 'settings_record_search_history');
        expected = expected.copyWith(recordSearchHistory: value);
        expect(controller.preferences.toJson(), expected.toJson());
      }
      final stored = await SharedPreferences.getInstance();
      expect(
        jsonDecode(stored.getString('app_preferences')!),
        expected.toJson(),
      );
      expect(controller.themeMode, ThemeMode.system);
    });

    testWidgets('startup selection preserves the current navigation index', (
      tester,
    ) async {
      const initial = AppPreferences(startupPage: StartupPage.profile);
      final controller = await _pumpSettings(
        tester,
        initialValues: {'app_preferences': jsonEncode(initial.toJson())},
      );
      expect(controller.navigationIndex, StartupPage.profile.navigationIndex);
      controller.setNavigationIndex(2);
      await tester.pumpAndSettle();
      for (final page in StartupPage.values) {
        await _tapSetting(tester, 'settings_startup_${page.name}');
        final expected = initial.copyWith(startupPage: page);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(controller.navigationIndex, 2);
        await _expectStoredPreferences(expected);
      }
    });

    testWidgets('disabling recording retains existing local history', (
      tester,
    ) async {
      final controller = await _pumpSettings(
        tester,
        initialValues: {
          'history_posts': jsonEncode([_historyPost.toJson()]),
          'search_history': <String>['已有搜索'],
        },
      );
      await _tapSetting(tester, 'settings_record_watch_history');
      await _tapSetting(tester, 'settings_record_search_history');
      expect(controller.preferences.recordWatchHistory, isFalse);
      expect(controller.preferences.recordSearchHistory, isFalse);
      await controller.recordHistory(
        VideoPost.fromSnapshot({..._historyPost.toJson(), 'id': 'new-post'}),
      );
      await controller.rememberSearch('新的搜索');
      await tester.pumpAndSettle();
      expect(controller.historyPosts.map((post) => post.id), ['existing-post']);
      expect(controller.searchHistory, ['已有搜索']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reset requires confirmation and preserves unrelated data', (
      tester,
    ) async {
      const customized = AppPreferences(
        color: AppColor.violet,
        textScale: 1.15,
        gridDensity: GridDensity.compact,
        showPostDetails: false,
        recordWatchHistory: false,
        recordSearchHistory: false,
        startupPage: StartupPage.profile,
        autoPlay: false,
        loopPlayback: false,
        playbackSpeed: 1.5,
        videoFit: VideoFit.contain,
      );
      final unchanged = <String, Object>{
        'douyin_proxy': 'https://proxy.example.test',
        'douyin_cookie': 'ttwid=test; sessionid=private-test-session;',
        'profile_name': '自定义名字',
        'profile_bio': '自定义简介',
        'saved_posts': <String>['existing-post'],
        'saved_snapshots': jsonEncode([_historyPost.toJson()]),
        'history_posts': jsonEncode([_historyPost.toJson()]),
        'search_history': <String>['已有搜索'],
      };
      final controller = await _pumpSettings(
        tester,
        initialValues: {
          ...unchanged,
          'theme_mode': 'dark',
          'app_preferences': jsonEncode(customized.toJson()),
        },
      );
      final stored = await SharedPreferences.getInstance();
      final before = {for (final key in stored.getKeys()) key: stored.get(key)};
      final navigationIndex = controller.navigationIndex;

      await _tapSetting(tester, 'settings_reset_defaults');
      expect(
        find.byKey(const ValueKey('settings_reset_dialog')),
        findsOneWidget,
      );
      expect(controller.preferences.toJson(), customized.toJson());
      expect(controller.themeMode, ThemeMode.dark);
      await tester.tap(find.byKey(const ValueKey('settings_reset_cancel')));
      await tester.pumpAndSettle();
      expect(controller.preferences.toJson(), customized.toJson());
      expect(controller.themeMode, ThemeMode.dark);
      expect(controller.navigationIndex, navigationIndex);
      expect({
        for (final key in stored.getKeys()) key: stored.get(key),
      }, before);
      expect(find.byKey(const ValueKey('settings_reset_dialog')), findsNothing);

      await _tapSetting(tester, 'settings_reset_defaults');
      await tester.tap(find.byKey(const ValueKey('settings_reset_confirm')));
      await tester.pumpAndSettle();
      expect(controller.preferences.toJson(), const AppPreferences().toJson());
      expect(controller.themeMode, ThemeMode.system);
      expect(controller.navigationIndex, navigationIndex);
      expect(stored.containsKey('app_preferences'), isFalse);
      expect(stored.containsKey('theme_mode'), isFalse);
      expect(find.byKey(const ValueKey('settings_reset_dialog')), findsNothing);
      for (final entry in unchanged.entries) {
        expect(stored.get(entry.key), entry.value, reason: entry.key);
      }
      expect(controller.baseUrl, 'https://proxy.example.test');
      expect(controller.hasCookie, isTrue);
      expect(controller.profileName, '自定义名字');
      expect(controller.profileBio, '自定义简介');
      expect(controller.savedPosts.map((post) => post.id), ['existing-post']);
      expect(controller.historyPosts.map((post) => post.id), ['existing-post']);
      expect(controller.searchHistory, ['已有搜索']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('320px with double system text can operate every control', (
      tester,
    ) async {
      final controller = await _pumpSettings(
        tester,
        size: const Size(320, 568),
        systemTextScale: 2,
      );
      await _changeTheme(tester, controller, ThemeMode.dark, '深色');
      for (final color in AppColor.values) {
        await _tapSetting(tester, 'settings_color_${color.name}');
        expect(controller.preferences.color, color);
      }
      for (final scale in AppPreferences.textScales) {
        await _tapSetting(
          tester,
          'settings_text_scale_${(scale * 100).round()}',
        );
        expect(controller.preferences.textScale, scale);
      }
      final scaleControl = find.byKey(
        const ValueKey('settings_text_scale_130'),
      );
      expect(
        MediaQuery.textScalerOf(tester.element(scaleControl)).scale(10),
        closeTo(26, 0.001),
      );
      final navigationIndex = controller.navigationIndex;
      for (final page in StartupPage.values) {
        await _tapSetting(tester, 'settings_startup_${page.name}');
        expect(controller.preferences.startupPage, page);
        expect(controller.navigationIndex, navigationIndex);
        expect(controller.preferences.textScale, 1.3);
      }
      for (final value in [false, true, false]) {
        await _tapSetting(tester, 'settings_auto_play');
        expect(controller.preferences.autoPlay, value);
        await _tapSetting(tester, 'settings_loop_playback');
        expect(controller.preferences.loopPlayback, value);
      }
      for (final speed in AppPreferences.playbackSpeeds) {
        await _tapSetting(tester, 'settings_playback_speed_$speed');
        expect(controller.preferences.playbackSpeed, speed);
      }
      for (final fit in [VideoFit.cover, VideoFit.contain]) {
        await _tapSetting(tester, 'settings_video_fit_${fit.name}');
        expect(controller.preferences.videoFit, fit);
      }
      await _expectStoredPreferences(controller.preferences);
      for (final density in GridDensity.values) {
        await _tapSetting(tester, 'settings_grid_${density.name}');
        expect(controller.preferences.gridDensity, density);
      }
      await _tapSetting(tester, 'settings_show_post_details');
      await _tapSetting(tester, 'settings_record_watch_history');
      await _tapSetting(tester, 'settings_record_search_history');
      expect(controller.preferences.showPostDetails, isFalse);
      expect(controller.preferences.recordWatchHistory, isFalse);
      expect(controller.preferences.recordSearchHistory, isFalse);
      final customized = controller.preferences.toJson();
      await _tapSetting(tester, 'settings_reset_defaults');
      await tester.tap(find.byKey(const ValueKey('settings_reset_cancel')));
      await tester.pumpAndSettle();
      expect(controller.preferences.toJson(), customized);
      expect(controller.themeMode, ThemeMode.dark);
      expect(tester.takeException(), isNull);
      await _tapSetting(tester, 'settings_reset_defaults');
      await tester.tap(find.byKey(const ValueKey('settings_reset_confirm')));
      await tester.pumpAndSettle();
      expect(controller.preferences.toJson(), const AppPreferences().toJson());
      expect(controller.themeMode, ThemeMode.system);
      expect(tester.takeException(), isNull);
    });

    testWidgets('沉浸模式开关写入偏好并可恢复', (tester) async {
      final controller = await _pumpSettings(tester);

      await _tapSetting(tester, 'settings_immersive_mode');
      expect(controller.preferences.immersiveMode, isTrue);
      await _expectStoredPreferences(controller.preferences);

      await _tapSetting(tester, 'settings_immersive_mode');
      expect(controller.preferences.immersiveMode, isFalse);
      await _expectStoredPreferences(controller.preferences);
    });

    testWidgets('动态取色开关写入偏好并可关闭', (tester) async {
      final controller = await _pumpSettings(tester);

      await _tapSetting(tester, 'settings_dynamic_color');
      expect(controller.preferences.dynamicColor, isTrue);
      await _expectStoredPreferences(controller.preferences);

      await _tapSetting(tester, 'settings_dynamic_color');
      expect(controller.preferences.dynamicColor, isFalse);
      await _expectStoredPreferences(controller.preferences);
      expect(controller.themeSeedColor, controller.preferences.color.seed);
    });

    testWidgets('自动连播开关写入偏好并禁用单条循环', (tester) async {
      final controller = await _pumpSettings(tester);

      await _tapSetting(tester, 'settings_auto_play_next');
      expect(controller.preferences.autoPlayNext, isTrue);
      await _expectStoredPreferences(controller.preferences);

      final loop = find.byKey(const ValueKey('settings_loop_playback'));
      await _revealSetting(tester, loop);
      expect(tester.widget<SwitchListTile>(loop).onChanged, isNull);

      await _tapSetting(tester, 'settings_auto_play_next');
      expect(controller.preferences.autoPlayNext, isFalse);
      await _expectStoredPreferences(controller.preferences);
    });
  });
}
