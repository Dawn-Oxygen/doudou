import 'package:doudou/models/app_preferences.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:doudou/theme/app_theme.dart';
import 'package:doudou/widgets/post_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

VideoPost _post(String id) => VideoPost(
  id: id,
  description: '较长的作品描述用于验证窄屏与大字号布局',
  author: VideoAuthor(id: 'author-$id', nickname: '较长的作者昵称', avatarUrl: ''),
  coverUrl: '',
  videoUrl: '',
  webUrl: '',
  likeCount: 100,
  commentCount: 0,
  shareCount: 0,
  collectCount: 0,
  duration: const Duration(seconds: 10),
  createdAt: DateTime(2026, 1, 1),
);

void main() {
  group('$PostGrid', () {
    late AppController controller;
    setUp(() {
      controller = AppController(
        api: DouyinWebApi(
          client: MockClient((_) async => http.Response('{}', 404)),
        ),
      );
    });
    tearDown(() => controller.dispose());

    test('columns follow available width and retain explicit overrides', () {
      final widths = <double, int>{
        288: 2,
        343: 2,
        736: 3,
        992: 4,
        1408: 6,
        2200: 6,
      };
      for (final entry in widths.entries) {
        final delegate = PostGrid.delegateFor(entry.key);
        expect(delegate.crossAxisCount, entry.value);
        expect(delegate.mainAxisSpacing, 12);
        expect(delegate.crossAxisSpacing, 12);
      }
      expect(PostGrid.delegateFor(1408, columns: 3).crossAxisCount, 3);
      expect(
        PostGrid.delegateFor(
          343,
          textScaler: TextScaler.linear(2),
        ).mainAxisExtent,
        PostGrid.delegateFor(343).mainAxisExtent! + 96,
      );
    });

    test('density and metadata change column count and card height', () {
      expect(
        PostGrid.delegateFor(
          992,
          density: GridDensity.comfortable,
        ).crossAxisCount,
        3,
      );
      expect(
        PostGrid.delegateFor(992, density: GridDensity.standard).crossAxisCount,
        4,
      );
      expect(
        PostGrid.delegateFor(992, density: GridDensity.compact).crossAxisCount,
        5,
      );
      expect(
        PostGrid.delegateFor(288, density: GridDensity.compact).crossAxisCount,
        2,
      );
      expect(
        PostGrid.delegateFor(
          992,
          columns: 2,
          density: GridDensity.compact,
        ).crossAxisCount,
        2,
      );
      expect(
        PostGrid.delegateFor(992, showDetails: false).mainAxisExtent,
        PostGrid.delegateFor(992).mainAxisExtent! - 32,
      );
    });

    testWidgets('live preferences update grid density and metadata', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1024, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: AppScope(
            controller: controller,
            child: Scaffold(
              body: PostGrid(posts: [_post('1'), _post('2')], onTap: (_) {}),
            ),
          ),
        ),
      );
      expect(
        (tester.widget<GridView>(find.byType(GridView)).gridDelegate
                as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount,
        4,
      );
      expect(find.text('较长的作者昵称'), findsNWidgets(2));
      await controller.updatePreferences(
        controller.preferences.copyWith(
          gridDensity: GridDensity.compact,
          showPostDetails: false,
        ),
      );
      await tester.pump();
      expect(
        (tester.widget<GridView>(find.byType(GridView)).gridDelegate
                as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount,
        5,
      );
      expect(find.text('较长的作者昵称'), findsNothing);
      expect(find.byType(PostGridCard), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    final states = <String, (Size, double, ThemeData Function())>{
      'narrow light': (const Size(320, 568), 1, AppTheme.light),
      'narrow large text': (const Size(320, 568), 2, AppTheme.light),
      'mobile dark': (const Size(375, 812), 1, AppTheme.dark),
      'tablet': (const Size(768, 1024), 1, AppTheme.light),
      'desktop': (const Size(1440, 900), 1, AppTheme.dark),
    };
    for (final state in states.entries) {
      testWidgets('${state.key} renders cards without overflow', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = state.value.$1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          MaterialApp(
            theme: state.value.$3(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(state.value.$2)),
              child: child!,
            ),
            home: AppScope(
              controller: controller,
              child: Scaffold(
                body: PostGrid(posts: [_post('1'), _post('2')], onTap: (_) {}),
              ),
            ),
          ),
        );
        expect(find.byType(PostGridCard), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('tap and long press preserve index callbacks', (tester) async {
      final taps = <int>[];
      final longPresses = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: AppScope(
            controller: controller,
            child: Scaffold(
              body: PostGrid(
                posts: [_post('1'), _post('2')],
                onTap: taps.add,
                onLongPress: longPresses.add,
              ),
            ),
          ),
        ),
      );
      final second = find.byKey(const ValueKey('post_2_action'));
      await tester.tap(second);
      await tester.pumpAndSettle();
      await tester.longPress(second);
      await tester.pumpAndSettle();
      expect(taps, [1]);
      expect(longPresses, [1]);
      expect(tester.takeException(), isNull);
    });
  });
}
