import 'dart:convert';

import 'package:doudou/models/app_preferences.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/screens/settings_screen.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/theme/app_theme.dart';
import 'package:doudou/widgets/ui_kit.dart';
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

bool _isWide(WidgetTester tester) =>
    tester.view.physicalSize.width / tester.view.devicePixelRatio >= 840;

Finder _verticalScrollable(Finder parent) => find.descendant(
  of: parent,
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is Scrollable && widget.axisDirection == AxisDirection.down,
  ),
);

Finder _mainScrollable() =>
    _verticalScrollable(find.byKey(const ValueKey('settings_list')));

Finder _detailScrollable(String category) =>
    _verticalScrollable(find.byKey(ValueKey('settings_detail_$category')));

Future<void> _revealIn(
  WidgetTester tester,
  Finder scrollable,
  Finder target,
) async {
  if (target.evaluate().isEmpty) {
    tester.state<ScrollableState>(scrollable).position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(target, 160, scrollable: scrollable);
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

/// 点按控件中心；极端字号下单个设置项可能高过视口，则点按其可见区域中心。
Future<void> _tapVisible(WidgetTester tester, Finder target) async {
  final rect = tester.getRect(target);
  final size = tester.view.physicalSize / tester.view.devicePixelRatio;
  final top = rect.top.clamp(0.0, size.height);
  final bottom = rect.bottom.clamp(0.0, size.height);
  final y = bottom > top ? (top + bottom) / 2 : size.height / 2;
  await tester.tapAt(Offset(rect.center.dx, y));
}

Future<void> _openCategory(WidgetTester tester, String category) async {
  if (!_isWide(tester) && find.byType(BackButton).evaluate().isNotEmpty) {
    await tester.pageBack();
    await tester.pumpAndSettle();
  }
  final tile = find.byKey(ValueKey('settings_category_$category'));
  await _revealIn(tester, _mainScrollable(), tile);
  await tester.tap(tile);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _tapSetting(
  WidgetTester tester,
  String category,
  String key,
) async {
  await _openCategory(tester, category);
  final target = find.byKey(ValueKey(key));
  await _revealIn(tester, _detailScrollable(category), target);
  await _tapVisible(tester, target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _selectOption(
  WidgetTester tester,
  String category,
  String tileKey,
  String optionKey,
) async {
  await _tapSetting(tester, category, tileKey);
  final option = find.byKey(ValueKey(optionKey));
  expect(option, findsOneWidget);
  await tester.ensureVisible(option);
  await tester.pumpAndSettle();
  await tester.tap(option);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Switch _switchOf(WidgetTester tester, String key) => tester.widget<Switch>(
  find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Switch)),
);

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
  await _selectOption(
    tester,
    'appearance',
    'settings_theme_mode',
    'settings_theme_mode_${mode.name}',
  );
  expect(controller.themeMode, mode);
  expect(find.textContaining('当前：$label'), findsWidgets);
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

    testWidgets('wide layout keeps category list beside the selected detail', (
      tester,
    ) async {
      final controller = await _pumpSettings(
        tester,
        size: const Size(1440, 900),
      );
      expect(find.byKey(const ValueKey('settings_list')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings_category_appearance')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('settings_theme_mode')), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);

      await _openCategory(tester, 'playback');
      expect(find.byKey(const ValueKey('settings_list')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_auto_play')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_theme_mode')), findsNothing);
      expect(controller.themeMode, ThemeMode.system);
    });
  });

  group('$SettingsScreen customization controls', () {
    testWidgets('all choices and switches update only their preference', (
      tester,
    ) async {
      final controller = await _pumpSettings(tester);
      var expected = const AppPreferences();
      expect(find.text('设置'), findsOneWidget);
      expect(controller.preferences.toJson(), expected.toJson());
      final navigationIndex = controller.navigationIndex;

      for (final page in StartupPage.values) {
        await _selectOption(
          tester,
          'layout',
          'settings_startup',
          'settings_startup_${page.name}',
        );
        expected = expected.copyWith(startupPage: page);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(controller.navigationIndex, navigationIndex);
        expect(find.textContaining('当前：${page.label}'), findsWidgets);
        await _expectStoredPreferences(expected);
      }
      for (final color in AppColor.values) {
        await _selectOption(
          tester,
          'appearance',
          'settings_color',
          'settings_color_${color.name}',
        );
        expected = expected.copyWith(color: color);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(find.textContaining('当前：${color.label}'), findsWidgets);
        await _expectStoredPreferences(expected);
      }
      for (final scale in AppPreferences.textScales) {
        final percent = (scale * 100).round();
        await _selectOption(
          tester,
          'appearance',
          'settings_text_scale',
          'settings_text_scale_$percent',
        );
        expected = expected.copyWith(textScale: scale);
        expect(controller.preferences.toJson(), expected.toJson());
        final tile = find.byKey(const ValueKey('settings_text_scale'));
        await _revealIn(tester, _detailScrollable('appearance'), tile);
        expect(
          MediaQuery.textScalerOf(tester.element(tile)).scale(10),
          closeTo(10 * scale, 0.001),
        );
        await _expectStoredPreferences(expected);
      }
      for (final value in [false, true]) {
        await _tapSetting(tester, 'playback', 'settings_auto_play');
        expected = expected.copyWith(autoPlay: value);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(_switchOf(tester, 'settings_auto_play').value, value);
        await _expectStoredPreferences(expected);
        await _tapSetting(tester, 'playback', 'settings_loop_playback');
        expected = expected.copyWith(loopPlayback: value);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(_switchOf(tester, 'settings_loop_playback').value, value);
        await _expectStoredPreferences(expected);
      }
      for (final speed in AppPreferences.playbackSpeeds) {
        await _selectOption(
          tester,
          'playback',
          'settings_playback_speed',
          'settings_playback_speed_$speed',
        );
        expected = expected.copyWith(playbackSpeed: speed);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(find.textContaining('当前：$speed×'), findsWidgets);
        await _expectStoredPreferences(expected);
      }
      for (final fit in VideoFit.values) {
        await _selectOption(
          tester,
          'playback',
          'settings_video_fit',
          'settings_video_fit_${fit.name}',
        );
        expected = expected.copyWith(videoFit: fit);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(find.textContaining('当前：${fit.label}'), findsWidgets);
        await _expectStoredPreferences(expected);
      }
      for (final density in GridDensity.values) {
        await _selectOption(
          tester,
          'layout',
          'settings_grid',
          'settings_grid_${density.name}',
        );
        expected = expected.copyWith(gridDensity: density);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(find.textContaining('当前：${density.label}'), findsWidgets);
        await _expectStoredPreferences(expected);
      }
      for (final value in [false, true]) {
        await _tapSetting(tester, 'layout', 'settings_show_post_details');
        expected = expected.copyWith(showPostDetails: value);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(_switchOf(tester, 'settings_show_post_details').value, value);
        await _tapSetting(tester, 'records', 'settings_record_watch_history');
        expected = expected.copyWith(recordWatchHistory: value);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(_switchOf(tester, 'settings_record_watch_history').value, value);
        await _tapSetting(tester, 'records', 'settings_record_search_history');
        expected = expected.copyWith(recordSearchHistory: value);
        expect(controller.preferences.toJson(), expected.toJson());
        expect(
          _switchOf(tester, 'settings_record_search_history').value,
          value,
        );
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
        await _selectOption(
          tester,
          'layout',
          'settings_startup',
          'settings_startup_${page.name}',
        );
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
      await _tapSetting(tester, 'records', 'settings_record_watch_history');
      await _tapSetting(tester, 'records', 'settings_record_search_history');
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

      await _tapSetting(tester, 'records', 'settings_reset_defaults');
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

      await _tapSetting(tester, 'records', 'settings_reset_defaults');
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
      expect(stored.containsKey('profile_name'), isFalse);
      expect(stored.containsKey('profile_bio'), isFalse);
      expect(stored.containsKey('saved_posts'), isFalse);
      expect(stored.containsKey('saved_snapshots'), isFalse);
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
        await _selectOption(
          tester,
          'appearance',
          'settings_color',
          'settings_color_${color.name}',
        );
        expect(controller.preferences.color, color);
      }
      for (final scale in AppPreferences.textScales) {
        final percent = (scale * 100).round();
        await _selectOption(
          tester,
          'appearance',
          'settings_text_scale',
          'settings_text_scale_$percent',
        );
        expect(controller.preferences.textScale, scale);
      }
      final scaleTile = find.byKey(const ValueKey('settings_text_scale'));
      await _revealIn(tester, _detailScrollable('appearance'), scaleTile);
      expect(
        MediaQuery.textScalerOf(tester.element(scaleTile)).scale(10),
        closeTo(26, 0.001),
      );
      final navigationIndex = controller.navigationIndex;
      for (final page in StartupPage.values) {
        await _selectOption(
          tester,
          'layout',
          'settings_startup',
          'settings_startup_${page.name}',
        );
        expect(controller.preferences.startupPage, page);
        expect(controller.navigationIndex, navigationIndex);
        expect(controller.preferences.textScale, 1.3);
      }
      for (final value in [false, true, false]) {
        await _tapSetting(tester, 'playback', 'settings_auto_play');
        expect(controller.preferences.autoPlay, value);
        await _tapSetting(tester, 'playback', 'settings_loop_playback');
        expect(controller.preferences.loopPlayback, value);
      }
      for (final speed in AppPreferences.playbackSpeeds) {
        await _selectOption(
          tester,
          'playback',
          'settings_playback_speed',
          'settings_playback_speed_$speed',
        );
        expect(controller.preferences.playbackSpeed, speed);
      }
      for (final fit in [VideoFit.cover, VideoFit.contain]) {
        await _selectOption(
          tester,
          'playback',
          'settings_video_fit',
          'settings_video_fit_${fit.name}',
        );
        expect(controller.preferences.videoFit, fit);
      }
      for (final danmakuScale in DanmakuScale.values) {
        await _selectOption(
          tester,
          'playback',
          'settings_danmaku_scale',
          'settings_danmaku_scale_${danmakuScale.name}',
        );
        expect(controller.preferences.danmakuScale, danmakuScale);
      }
      for (final danmakuOpacity in DanmakuOpacity.values) {
        await _selectOption(
          tester,
          'playback',
          'settings_danmaku_opacity',
          'settings_danmaku_opacity_${danmakuOpacity.name}',
        );
        expect(controller.preferences.danmakuOpacity, danmakuOpacity);
      }
      await _expectStoredPreferences(controller.preferences);
      for (final density in GridDensity.values) {
        await _selectOption(
          tester,
          'layout',
          'settings_grid',
          'settings_grid_${density.name}',
        );
        expect(controller.preferences.gridDensity, density);
      }
      await _tapSetting(tester, 'layout', 'settings_show_post_details');
      await _tapSetting(tester, 'records', 'settings_record_watch_history');
      await _tapSetting(tester, 'records', 'settings_record_search_history');
      expect(controller.preferences.showPostDetails, isFalse);
      expect(controller.preferences.recordWatchHistory, isFalse);
      expect(controller.preferences.recordSearchHistory, isFalse);
      final customized = controller.preferences.toJson();
      await _tapSetting(tester, 'records', 'settings_reset_defaults');
      await tester.tap(find.byKey(const ValueKey('settings_reset_cancel')));
      await tester.pumpAndSettle();
      expect(controller.preferences.toJson(), customized);
      expect(controller.themeMode, ThemeMode.dark);
      expect(tester.takeException(), isNull);
      await _tapSetting(tester, 'records', 'settings_reset_defaults');
      await tester.tap(find.byKey(const ValueKey('settings_reset_confirm')));
      await tester.pumpAndSettle();
      expect(controller.preferences.toJson(), const AppPreferences().toJson());
      expect(controller.themeMode, ThemeMode.system);
      expect(tester.takeException(), isNull);
    });

    testWidgets('设置项支持搜索并跳转到对应分类', (tester) async {
      final controller = await _pumpSettings(tester);
      expect(find.byKey(const ValueKey('settings_search')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('settings_search')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_search_field')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings_search_results')),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const ValueKey('settings_search_field')),
        '网格',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_search_result_grid')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings_search_result_theme_mode')),
        findsNothing,
      );
      expect(find.text('内容与布局'), findsWidgets);
      await tester.tap(
        find.byKey(const ValueKey('settings_search_result_grid')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_detail_layout')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('settings_grid')), findsOneWidget);
      expect(controller.preferences.gridDensity, GridDensity.standard);
    });

    testWidgets('设置搜索支持关键词别名与无结果提示', (tester) async {
      await _pumpSettings(tester);
      await tester.tap(find.byKey(const ValueKey('settings_search')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings_search_field')),
        '倍速',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_search_result_playback_speed')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings_search_result_grid')),
        findsNothing,
      );

      await tester.enterText(
        find.byKey(const ValueKey('settings_search_field')),
        '不存在的设置项',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings_search_empty')),
        findsOneWidget,
      );
      expect(find.text('没有找到相关设置'), findsOneWidget);
    });

    testWidgets('宽屏设置搜索直接切换到对应分类', (tester) async {
      await _pumpSettings(tester, size: const Size(1440, 900));
      await tester.tap(find.byKey(const ValueKey('settings_search')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('settings_search_field')),
        '网格',
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings_search_result_grid')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings_list')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings_detail_layout')),
        findsOneWidget,
      );
      expect(find.text('内容与布局'), findsWidgets);
      expect(find.byType(BackButton), findsNothing);
    });

    testWidgets('沉浸模式开关写入偏好并可恢复', (tester) async {
      final controller = await _pumpSettings(tester);

      await _tapSetting(tester, 'appearance', 'settings_immersive_mode');
      expect(controller.preferences.immersiveMode, isTrue);
      expect(_switchOf(tester, 'settings_immersive_mode').value, isTrue);
      await _expectStoredPreferences(controller.preferences);

      await _tapSetting(tester, 'appearance', 'settings_immersive_mode');
      expect(controller.preferences.immersiveMode, isFalse);
      await _expectStoredPreferences(controller.preferences);
    });

    testWidgets('动态取色开关写入偏好并可关闭', (tester) async {
      final controller = await _pumpSettings(tester);

      await _tapSetting(tester, 'appearance', 'settings_dynamic_color');
      expect(controller.preferences.dynamicColor, isTrue);
      expect(_switchOf(tester, 'settings_dynamic_color').value, isTrue);
      await _expectStoredPreferences(controller.preferences);

      await _tapSetting(tester, 'appearance', 'settings_dynamic_color');
      expect(controller.preferences.dynamicColor, isFalse);
      await _expectStoredPreferences(controller.preferences);
      expect(controller.themeSeedColor, controller.preferences.color.seed);
    });

    testWidgets('自动连播开关写入偏好并禁用单条循环', (tester) async {
      final controller = await _pumpSettings(tester);

      await _tapSetting(tester, 'playback', 'settings_auto_play_next');
      expect(controller.preferences.autoPlayNext, isTrue);
      await _expectStoredPreferences(controller.preferences);

      final loop = find.byKey(const ValueKey('settings_loop_playback'));
      await _revealIn(tester, _detailScrollable('playback'), loop);
      expect(_switchOf(tester, 'settings_loop_playback').onChanged, isNull);
      expect(find.text('自动连播已开启，当前不会单条循环。'), findsOneWidget);

      await _tapSetting(tester, 'playback', 'settings_auto_play_next');
      expect(controller.preferences.autoPlayNext, isFalse);
      await _expectStoredPreferences(controller.preferences);
    });
  });

  testWidgets('账号与登录采用 M3 分组卡片与描边输入框，窄屏大字号不溢出', (tester) async {
    await _pumpSettings(tester, size: const Size(320, 640), systemTextScale: 2);
    await _openCategory(tester, 'account');

    expect(find.byType(SurfaceCard), findsAtLeastNWidgets(2));
    final fieldFinder = find.byKey(const ValueKey('settings_cookie_field'));
    await _revealIn(tester, _detailScrollable('account'), fieldFinder);
    final field = tester.widget<TextField>(fieldFinder);
    expect(field.decoration?.filled, isFalse);
    expect(field.decoration?.enabledBorder, isA<OutlineInputBorder>());
    final border = field.decoration!.enabledBorder! as OutlineInputBorder;
    expect(border.borderRadius, BorderRadius.circular(AppTheme.radiusXSmall));

    await tester.enterText(fieldFinder, 'sessionid=test');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings_cookie_login')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('全部设置分类统一采用 M3 分组卡片', (tester) async {
    await _pumpSettings(tester);
    for (final category in SettingsCategory.values) {
      await _openCategory(tester, category.name);
      expect(
        find.byType(SurfaceCard),
        findsWidgets,
        reason: '${category.name} 缺少分组卡片',
      );
    }
  });

  testWidgets('清理与维护分类提供导入作品入口', (tester) async {
    await _pumpSettings(tester);
    await _openCategory(tester, 'maintenance');
    final tile = find.byKey(const ValueKey('settings_import_video'));
    await _revealIn(tester, _detailScrollable('maintenance'), tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.text('导入抖音作品'), findsWidgets);
    expect(find.byKey(const ValueKey('import_video_field')), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('import_video_field')), findsNothing);
  });
}
