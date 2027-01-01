import 'dart:async';
import 'dart:convert';

import 'package:doudou/app.dart';
import 'package:doudou/models/app_preferences.dart';
import 'package:doudou/screens/settings_screen.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('$DoudouApp startup', () {
    for (final page in StartupPage.values) {
      testWidgets('${page.name} opens the matching shell page', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(412, 915);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        SharedPreferences.setMockInitialValues({
          'app_preferences': jsonEncode(
            AppPreferences(startupPage: page).toJson(),
          ),
        });
        final controller = AppController(
          api: DouyinWebApi(
            client: MockClient((_) async => http.Response('{}', 404)),
          ),
        );
        await controller.init();
        addTearDown(controller.dispose);
        await tester.pumpWidget(DoudouApp(controller: controller));
        await tester.pumpAndSettle();
        final stack = find
            .descendant(
              of: find.byType(DoudouHomeShell),
              matching: find.byType(IndexedStack),
            )
            .first;
        expect(tester.widget<IndexedStack>(stack).index, page.navigationIndex);
        expect(
          tester
              .widget<NavigationBar>(find.byType(NavigationBar))
              .selectedIndex,
          switch (page.navigationIndex) {
            0 => 0,
            1 => 1,
            _ => 2,
          },
        );
        expect(tester.takeException(), isNull);
        expect(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text('导入'),
          ),
          findsNothing,
        );
      });
    }
  });

  group('$DoudouApp immersive mode', () {
    testWidgets('隐藏顶栏与底部导航，并提供退出入口', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      SharedPreferences.setMockInitialValues({
        'app_preferences': jsonEncode(
          const AppPreferences(immersiveMode: true).toJson(),
        ),
      });
      final controller = AppController(
        api: DouyinWebApi(
          client: MockClient((_) async => http.Response('{}', 404)),
        ),
      );
      await controller.init();
      addTearDown(controller.dispose);
      await tester.pumpWidget(DoudouApp(controller: controller));
      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byKey(const ValueKey('home_layout_toggle')), findsNothing);
      expect(find.byTooltip('退出沉浸模式'), findsOneWidget);

      await tester.tap(find.byTooltip('退出沉浸模式'));
      await tester.pumpAndSettle();
      expect(controller.preferences.immersiveMode, isFalse);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('$DoudouApp custom appearance', () {
    testWidgets(
      'narrow settings subpages apply text scale and grid density without overflow',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 700);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final controller = AppController(
          api: DouyinWebApi(
            client: MockClient((_) async => http.Response('{}', 404)),
          ),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(DoudouApp(controller: controller));
        await tester.pumpAndSettle();
        tester
            .state<NavigatorState>(find.byType(Navigator).first)
            .push(
              MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
            );
        await tester.pumpAndSettle();

        Finder detailScrollable(String category) => find
            .descendant(
              of: find.byKey(ValueKey('settings_detail_$category')),
              matching: find.byType(Scrollable),
            )
            .first;
        Future<void> tapSetting(String category, String key) async {
          final tile = find.byKey(ValueKey(key));
          if (tile.evaluate().isEmpty) {
            await tester.scrollUntilVisible(
              tile,
              160,
              scrollable: detailScrollable(category),
            );
            await tester.pumpAndSettle();
          }
          await tester.ensureVisible(tile);
          await tester.pumpAndSettle();
          await tester.tap(tile);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        await tester.tap(
          find.byKey(const ValueKey('settings_category_appearance')),
        );
        await tester.pumpAndSettle();
        expect(find.text('外观设置'), findsOneWidget);
        await tapSetting('appearance', 'settings_text_scale');
        final scaleOption = find.byKey(
          const ValueKey('settings_text_scale_130'),
        );
        await tester.ensureVisible(scaleOption);
        await tester.pumpAndSettle();
        await tester.tap(scaleOption);
        await tester.pumpAndSettle();
        expect(controller.preferences.textScale, 1.3);
        expect(tester.takeException(), isNull);
        await tester.pageBack();
        await tester.pumpAndSettle();

        final layoutCategory = find.byKey(
          const ValueKey('settings_category_layout'),
        );
        await tester.ensureVisible(layoutCategory);
        await tester.pumpAndSettle();
        await tester.tap(layoutCategory);
        await tester.pumpAndSettle();
        await tapSetting('layout', 'settings_grid');
        final gridOption = find.byKey(const ValueKey('settings_grid_compact'));
        await tester.ensureVisible(gridOption);
        await tester.pumpAndSettle();
        await tester.tap(gridOption);
        await tester.pumpAndSettle();
        expect(controller.preferences.gridDensity, GridDensity.compact);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'theme and font scale apply live without losing current route',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final controller = AppController(
          api: DouyinWebApi(
            client: MockClient((_) async => http.Response('{}', 404)),
          ),
        );
        addTearDown(controller.dispose);
        await tester.pumpWidget(DoudouApp(controller: controller));
        await tester.pumpAndSettle();
        final navigator = tester.state<NavigatorState>(
          find.byType(Navigator).first,
        );
        navigator.push(
          MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
        );
        await tester.pumpAndSettle();
        await controller.setThemeMode(ThemeMode.dark);
        await controller.updatePreferences(
          const AppPreferences(color: AppColor.violet, textScale: 1.3),
        );
        await tester.pumpAndSettle();
        var context = tester.element(find.byType(SettingsScreen));
        var scheme = Theme.of(context).colorScheme;
        expect(
          scheme.primary,
          ColorScheme.fromSeed(
            seedColor: AppColor.violet.seed,
            brightness: Brightness.dark,
          ).primary,
        );
        expect(scheme.surface, AppTheme.darkSurface);
        expect(MediaQuery.textScalerOf(context).scale(20), closeTo(39, .001));
        expect(find.text('设置'), findsOneWidget);
        await controller.resetPreferences();
        await tester.pumpAndSettle();
        context = tester.element(find.byType(SettingsScreen));
        scheme = Theme.of(context).colorScheme;
        expect(MediaQuery.textScalerOf(context).scale(20), closeTo(30, .001));
        expect(
          scheme.primary,
          ColorScheme.fromSeed(seedColor: AppColor.blue.seed).primary,
        );
        expect(scheme.surface, AppTheme.lightSurface);
        expect(find.text('设置'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('$DoudouApp 横屏看视频', () {
    testWidgets('横屏矮窗口在首页收起底部导航，转回竖屏恢复', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 400);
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
      await tester.pumpWidget(DoudouApp(controller: controller));
      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byKey(const ValueKey('home_layout_toggle')), findsOneWidget);

      tester.view.physicalSize = const Size(412, 915);
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('横屏全屏模式隐藏顶栏与底部导航，并可从右上角退出', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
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
      await tester.pumpWidget(DoudouApp(controller: controller));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);

      // 系统方向锁在测试环境里不回包，状态同步更新后直接泵帧。
      unawaited(controller.setVideoLandscape(true));
      await tester.pumpAndSettle();
      expect(controller.videoLandscape, isTrue);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byKey(const ValueKey('home_layout_toggle')), findsNothing);
      expect(find.byTooltip('退出横屏全屏'), findsOneWidget);

      await tester.tap(find.byTooltip('退出横屏全屏'));
      await tester.pumpAndSettle();
      expect(controller.videoLandscape, isFalse);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byKey(const ValueKey('home_layout_toggle')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
