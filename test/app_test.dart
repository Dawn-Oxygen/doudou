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
      expect(find.byIcon(Icons.tune_rounded), findsNothing);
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
      'inline font change switches narrow theme controls without unbounded layout',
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
        expect(
          tester
              .widget<SegmentedButton<ThemeMode>>(
                find.byType(SegmentedButton<ThemeMode>),
              )
              .direction,
          Axis.horizontal,
        );
        await Scrollable.ensureVisible(
          tester.element(find.byKey(const ValueKey('settings_text_scale_130'))),
          alignment: .9,
        );
        await tester.pumpAndSettle();
        expect(find.byType(SegmentedButton<ThemeMode>), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('settings_text_scale_130')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final control = find.byType(SegmentedButton<ThemeMode>);
        expect(
          tester.widget<SegmentedButton<ThemeMode>>(control).direction,
          Axis.vertical,
        );
        expect(tester.getSize(control).height, lessThan(300));
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('settings_grid_compact')),
          200,
          scrollable: find
              .descendant(
                of: find.byType(SettingsScreen),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await Scrollable.ensureVisible(
          tester.element(find.byKey(const ValueKey('settings_grid_compact'))),
          alignment: .5,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('settings_grid_compact')));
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
        expect(find.text('接口与设置'), findsOneWidget);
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
        expect(find.text('接口与设置'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
