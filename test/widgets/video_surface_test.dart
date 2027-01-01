import 'dart:async';

import 'package:doudou/app_routes.dart';
import 'package:doudou/models/app_preferences.dart';
import 'package:doudou/models/danmaku.dart';
import 'package:doudou/models/video_post.dart';
import 'package:doudou/screens/search_screen.dart';
import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/services/video_preloader.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/widgets/danmaku_overlay.dart';
import 'package:doudou/widgets/post_feed_page.dart';
import 'package:doudou/widgets/video_surface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart'
    as platform_interface;

const _post = VideoPost(
  id: 'video-surface-test',
  description: '测试作品',
  author: VideoAuthor(id: 'test-author', nickname: '作者', avatarUrl: ''),
  coverUrl: '',
  videoUrl: 'https://video.example.test/first.mp4',
  playUrls: [
    'https://video.example.test/first.mp4',
    'https://video.example.test/second.mp4',
  ],
  webUrl: '',
  likeCount: 0,
  commentCount: 0,
  shareCount: 0,
  collectCount: 0,
  duration: Duration(minutes: 2),
);

class _FakeVideoPlayerPlatform extends platform_interface.VideoPlayerPlatform {
  final sources = <int, platform_interface.DataSource>{};
  final streams = <int, StreamController<platform_interface.VideoEvent>>{};
  final calls = <(String, int, Object?)>[];
  final disposed = <int>[];
  final positions = <int, Duration>{};
  bool autoInitialize = true;
  int failPlays = 0;
  int positionReads = 0;
  Size videoSize = const Size(1920, 1080);

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(
    platform_interface.VideoCreationOptions options,
  ) async {
    final id = sources.length;
    sources[id] = options.dataSource;
    streams[id] = StreamController<platform_interface.VideoEvent>(
      onCancel: () async {},
    );
    if (autoInitialize) initializePlayer(id);
    return id;
  }

  void initializePlayer(int id) {
    streams[id]!.add(
      platform_interface.VideoEvent(
        eventType: platform_interface.VideoEventType.initialized,
        duration: _post.duration,
        size: videoSize,
      ),
    );
  }

  void emit(int id, platform_interface.VideoEvent event) {
    streams[id]?.add(event);
  }

  void emitBuffering(int id, bool buffering) {
    emit(
      id,
      platform_interface.VideoEvent(
        eventType: buffering
            ? platform_interface.VideoEventType.bufferingStart
            : platform_interface.VideoEventType.bufferingEnd,
      ),
    );
  }

  @override
  Stream<platform_interface.VideoEvent> videoEventsFor(int playerId) =>
      streams[playerId]!.stream;

  @override
  Future<void> dispose(int playerId) async {
    disposed.add(playerId);
  }

  @override
  Future<void> play(int playerId) async {
    calls.add(('play', playerId, null));
    if (failPlays > 0) {
      failPlays -= 1;
      throw Exception('autoplay blocked');
    }
  }

  @override
  Future<void> pause(int playerId) async {
    calls.add(('pause', playerId, null));
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {
    calls.add(('loop', playerId, looping));
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    calls.add(('speed', playerId, speed));
  }

  @override
  Future<void> setVolume(int playerId, double volume) async {
    calls.add(('volume', playerId, volume));
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    positions[playerId] = position;
    calls.add(('seek', playerId, position));
  }

  @override
  Future<Duration> getPosition(int playerId) async {
    positionReads += 1;
    return positions[playerId] ?? Duration.zero;
  }

  @override
  Widget buildViewWithOptions(platform_interface.VideoViewOptions options) =>
      SizedBox(key: ValueKey('fake_video_${options.playerId}'));

  Future<void> close() async {
    for (final stream in streams.values) {
      if (!stream.isClosed) await stream.close();
    }
  }
}

VideoPlayerController _player(WidgetTester tester) =>
    tester.widget<VideoPlayer>(find.byType(VideoPlayer)).controller;

Finder get _surface => find.byKey(const ValueKey('player_surface'));

Future<void> _tapSurface(WidgetTester tester) async {
  await tester.tap(_surface);
  await tester.pumpAndSettle();
}

Future<void> _openOptions(WidgetTester tester) async {
  final rect = tester.getRect(_surface);
  await tester.longPressAt(
    Offset(rect.left + rect.width * .75, rect.center.dy),
  );
  await tester.pumpAndSettle();
  // 依次是声音、弹幕、听视频三个开关。
  expect(find.byType(SwitchListTile), findsNWidgets(2));
  expect(
    find.byType(ChoiceChip),
    findsNWidgets(AppPreferences.playbackSpeeds.length),
  );
}

Future<void> _closeOptions(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(ChoiceChip).first)).pop();
  await tester.pumpAndSettle();
  expect(find.byType(ChoiceChip), findsNothing);
}

void _expectFit(
  WidgetTester tester,
  VideoFit fit, {
  Size videoSize = const Size(1920, 1080),
}) {
  final fitted = find.descendant(
    of: _surface,
    matching: find.byType(FittedBox),
  );
  expect(fitted, findsOneWidget);
  final widget = tester.widget<FittedBox>(fitted);
  expect(
    widget.fit,
    fit.resolve(videoSize: videoSize, viewportSize: tester.getSize(_surface)),
  );
  expect(widget.clipBehavior, Clip.hardEdge);
  final blackBackground = find.ancestor(
    of: fitted,
    matching: find.byWidgetPredicate(
      (widget) => widget is ColoredBox && widget.color == Colors.black,
    ),
  );
  expect(blackBackground, findsOneWidget);
  final videoBox = widget.child! as SizedBox;
  expect(videoBox.width, videoSize.width);
  expect(videoBox.height, videoSize.height);
}

class _DanmakuApi extends DouyinWebApi {
  _DanmakuApi()
    : super(client: MockClient((_) async => http.Response('{}', 404)));

  @override
  Future<DanmakuPage> fetchDanmaku(
    VideoPost post, {
    int durationMs = 60000,
    int segmentMs = 30000,
    int maxSegments = 4,
  }) async => const DanmakuPage(
    items: [Danmaku(id: 'd1', text: '测试弹幕', offsetTime: 0)],
    total: 1,
  );
}

void _surfaceTest(
  String name,
  Future<void> Function(WidgetTester tester) body,
) {
  testWidgets(name, (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pumpAndSettle();
    }
  });
}

void main() {
  group('$VideoSurface', () {
    late platform_interface.VideoPlayerPlatform originalPlatform;
    late _FakeVideoPlayerPlatform platform;
    late AppController app;
    late List<Uri> apiRequests;

    setUp(() {
      originalPlatform = platform_interface.VideoPlayerPlatform.instance;
      platform = _FakeVideoPlayerPlatform();
      platform_interface.VideoPlayerPlatform.instance = platform;
      apiRequests = <Uri>[];
      app = AppController(
        api: DouyinWebApi(
          client: MockClient((request) async {
            apiRequests.add(request.url);
            return http.Response('{}', 404);
          }),
        ),
      );
    });

    tearDown(() async {
      try {
        await platform.close();
        expect(platform.disposed, unorderedEquals(platform.sources.keys));
        // 弹幕与会话是播放器的正常后台请求；打开搜索页会预热热榜词条。
        // 除此以外不应触碰任何业务接口。
        final unexpected = apiRequests.where((url) {
          if (url.host == 'ttwid.bytedance.com') return false;
          if (url.host == 'mcs.zijieapi.com') return false;
          if (url.path.contains('/danmaku/')) return false;
          if (url.path.contains('/hot/search/list/')) return false;
          return true;
        });
        expect(unexpected, isEmpty);
      } finally {
        app.dispose();
        platform_interface.VideoPlayerPlatform.instance = originalPlatform;
      }
    });

    Future<void> pumpSurface(
      WidgetTester tester, {
      AppPreferences? preferences,
      bool active = true,
      VideoPost post = _post,
      VideoPreloader? preloader,
      double textScale = 1,
      VoidCallback? onCompleted,
    }) async {
      if (preferences != null) await app.updatePreferences(preferences);
      await tester.pumpWidget(
        AppScope(
          controller: app,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: Scaffold(
              body: VideoSurface(
                post: post,
                active: active,
                preloader: preloader,
                onCompleted: onCompleted,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final states = <String, (AppPreferences, bool)>{
      for (final autoPlay in [true, false])
        for (final loop in [true, false])
          for (final fit in VideoFit.values)
            for (final active in [true, false])
              'autoPlay=$autoPlay loop=$loop fit=${fit.name} active=$active': (
                AppPreferences(
                  autoPlay: autoPlay,
                  loopPlayback: loop,
                  playbackSpeed: autoPlay ? 1 : 1.25,
                  videoFit: fit,
                ),
                active,
              ),
    };

    for (final state in states.entries) {
      _surfaceTest('initial state ${state.key}', (tester) async {
        final preferences = state.value.$1;
        final active = state.value.$2;
        await pumpSurface(tester, preferences: preferences, active: active);
        final player = _player(tester);
        final id = player.playerId;
        final shouldPlay = active && preferences.autoPlay;
        expect(player.value.isInitialized, isTrue);
        expect(player.value.volume, 1);
        expect(player.value.isPlaying, shouldPlay);
        expect(player.value.isLooping, preferences.loopPlayback);
        expect(player.value.playbackSpeed, preferences.playbackSpeed);
        expect(platform.sources, hasLength(1));
        expect(
          platform.sources[id]!.sourceType,
          platform_interface.DataSourceType.network,
        );
        expect(platform.sources[id]!.uri, _post.playUrls.first);
        expect(platform.sources[id]!.httpHeaders, {
          'User-Agent': 'Mozilla/5.0',
          'Referer': 'https://www.douyin.com/',
        });
        expect(platform.calls.where((call) => call.$1 == 'volume'), [
          ('volume', id, 1.0),
        ]);
        expect(platform.calls.where((call) => call.$1 == 'loop').last, (
          'loop',
          id,
          preferences.loopPlayback,
        ));
        expect(
          platform.calls.where((call) => call.$1 == 'play'),
          shouldPlay ? [('play', id, null)] : isEmpty,
        );
        expect(
          platform.calls.where((call) => call.$1 == 'speed'),
          shouldPlay ? [('speed', id, preferences.playbackSpeed)] : isEmpty,
        );
        expect(
          find.byIcon(Icons.play_arrow_rounded),
          shouldPlay ? findsNothing : findsOneWidget,
        );
        _expectFit(tester, preferences.videoFit);
        expect(find.byType(ChoiceChip), findsNothing);
        expect(find.byType(SwitchListTile), findsNothing);
        expect(find.byIcon(Icons.speed_rounded), findsNothing);
        expect(find.byIcon(Icons.volume_up_rounded), findsNothing);
        expect(find.byIcon(Icons.volume_off_rounded), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    _surfaceTest('竖屏容器里横屏视频完整显示，竖屏视频仍铺满', (tester) async {
      await pumpSurface(tester);
      _expectFit(tester, VideoFit.adaptive);
      expect(
        tester
            .widget<FittedBox>(
              find.descendant(of: _surface, matching: find.byType(FittedBox)),
            )
            .fit,
        BoxFit.contain,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      platform.videoSize = const Size(1080, 1920);
      await pumpSurface(tester);
      _expectFit(tester, VideoFit.adaptive, videoSize: const Size(1080, 1920));
      expect(
        tester
            .widget<FittedBox>(
              find.descendant(of: _surface, matching: find.byType(FittedBox)),
            )
            .fit,
        BoxFit.cover,
      );
      expect(tester.takeException(), isNull);
    });

    _surfaceTest(
      'autoplay disabled still allows repeated manual play and pause',
      (tester) async {
        const preferences = AppPreferences(
          autoPlay: false,
          loopPlayback: false,
          playbackSpeed: 1.25,
          videoFit: VideoFit.contain,
        );
        await pumpSurface(tester, preferences: preferences);
        final player = _player(tester);
        for (var cycle = 0; cycle < 2; cycle++) {
          platform.calls.clear();
          await _tapSurface(tester);
          expect(player.value.isPlaying, isTrue);
          expect(platform.calls, [
            ('play', player.playerId, null),
            ('speed', player.playerId, 1.25),
          ]);
          platform.calls.clear();
          await _tapSurface(tester);
          expect(player.value.isPlaying, isFalse);
          expect(platform.calls, [('pause', player.playerId, null)]);
        }
        expect(app.preferences, same(preferences));
        expect(platform.sources, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );

    for (final autoPlay in [true, false]) {
      _surfaceTest(
        'active transitions honor autoPlay=$autoPlay and pause on exit',
        (tester) async {
          await pumpSurface(
            tester,
            preferences: AppPreferences(autoPlay: autoPlay),
            active: false,
          );
          final player = _player(tester);
          for (var cycle = 0; cycle < 2; cycle++) {
            platform.calls.clear();
            await pumpSurface(tester, active: true);
            expect(_player(tester), same(player));
            expect(player.value.isPlaying, autoPlay);
            expect(
              platform.calls,
              autoPlay
                  ? [
                      ('play', player.playerId, null),
                      ('speed', player.playerId, 1.0),
                    ]
                  : [('pause', player.playerId, null)],
            );
            if (!autoPlay) await _tapSurface(tester);
            platform.calls.clear();
            await pumpSurface(tester, active: false);
            expect(player.value.isPlaying, isFalse);
            expect(platform.calls, [('pause', player.playerId, null)]);
            platform.calls.clear();
            await tester.pump(const Duration(seconds: 1));
            await pumpSurface(tester, active: false);
            expect(platform.calls, isEmpty);
            expect(player.value.isPlaying, isFalse);
          }
          expect(platform.sources, hasLength(1));
          expect(tester.takeException(), isNull);
        },
      );
    }

    _surfaceTest('autoplay preference toggles apply immediately while active', (
      tester,
    ) async {
      await pumpSurface(tester);
      final player = _player(tester);
      platform.calls.clear();
      await app.updatePreferences(app.preferences.copyWith(autoPlay: false));
      await tester.pumpAndSettle();
      expect(player.value.isPlaying, isFalse);
      expect(platform.calls, [('pause', player.playerId, null)]);
      await _tapSurface(tester);
      expect(player.value.isPlaying, isTrue);
      await _tapSurface(tester);
      expect(player.value.isPlaying, isFalse);
      platform.calls.clear();
      await app.updatePreferences(app.preferences.copyWith(autoPlay: true));
      await tester.pumpAndSettle();
      expect(player.value.isPlaying, isTrue);
      expect(platform.calls, [
        ('play', player.playerId, null),
        ('speed', player.playerId, 1.0),
      ]);
      expect(_player(tester), same(player));
      expect(platform.sources, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('preference changes never start an inactive player', (
      tester,
    ) async {
      await pumpSurface(
        tester,
        preferences: const AppPreferences(autoPlay: false),
        active: false,
      );
      final player = _player(tester);
      platform.calls.clear();
      await app.updatePreferences(
        app.preferences.copyWith(
          autoPlay: true,
          loopPlayback: false,
          playbackSpeed: 1.5,
          videoFit: VideoFit.contain,
        ),
      );
      await tester.pumpAndSettle();
      expect(player.value.isPlaying, isFalse);
      expect(player.value.isLooping, isFalse);
      expect(player.value.playbackSpeed, 1.5);
      expect(platform.calls, [('loop', player.playerId, false)]);
      _expectFit(tester, VideoFit.contain);
      platform.calls.clear();
      await app.updatePreferences(app.preferences.copyWith(autoPlay: false));
      await tester.pumpAndSettle();
      expect(platform.calls, isEmpty);
      await pumpSurface(tester, active: true);
      expect(player.value.isPlaying, isFalse);
      expect(platform.sources, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    for (final autoPlay in [true, false]) {
      _surfaceTest(
        'rebuilds and unrelated notifications preserve pause and temporary speed with autoPlay=$autoPlay',
        (tester) async {
          await pumpSurface(
            tester,
            preferences: AppPreferences(autoPlay: autoPlay),
          );
          final player = _player(tester);
          if (!autoPlay) await _tapSurface(tester);
          await _openOptions(tester);
          await tester.tap(find.byKey(const ValueKey('player_speed_2.0')));
          await tester.pumpAndSettle();
          await _closeOptions(tester);
          expect(player.value.playbackSpeed, 2);
          await _tapSurface(tester);
          expect(player.value.isPlaying, isFalse);
          platform.calls.clear();
          await pumpSurface(tester);
          expect(player.value.isPlaying, isFalse);
          expect(player.value.playbackSpeed, 2);
          expect(platform.calls, isEmpty);
          await app.updatePreferences(
            app.preferences.copyWith(
              color: AppColor.teal,
              textScale: 1.3,
              gridDensity: GridDensity.compact,
              showPostDetails: false,
              recordWatchHistory: false,
              recordSearchHistory: false,
              startupPage: StartupPage.profile,
            ),
          );
          await tester.pumpAndSettle();
          await app.setThemeMode(ThemeMode.light);
          await tester.pumpAndSettle();
          await app.clearHistory();
          await tester.pumpAndSettle();
          expect(platform.calls, isEmpty);
          expect(player.value.isPlaying, isFalse);
          expect(player.value.playbackSpeed, 2);
          expect(app.preferences.playbackSpeed, 1);
          await app.updatePreferences(
            app.preferences.copyWith(
              loopPlayback: false,
              videoFit: VideoFit.contain,
            ),
          );
          await tester.pumpAndSettle();
          expect(platform.calls, [('loop', player.playerId, false)]);
          expect(player.value.isPlaying, isFalse);
          expect(player.value.playbackSpeed, 2);
          _expectFit(tester, VideoFit.contain);
          expect(_player(tester), same(player));
          expect(platform.sources, hasLength(1));
          expect(tester.takeException(), isNull);
        },
      );
    }

    _surfaceTest(
      'live loop speed and fit updates reuse the playing controller',
      (tester) async {
        await pumpSurface(tester);
        final player = _player(tester);
        final id = player.playerId;
        for (final loop in [false, true]) {
          platform.calls.clear();
          await app.updatePreferences(
            app.preferences.copyWith(loopPlayback: loop),
          );
          await tester.pumpAndSettle();
          expect(player.value.isLooping, loop);
          expect(player.value.isPlaying, isTrue);
          expect(platform.calls, [('loop', id, loop)]);
          expect(_player(tester), same(player));
        }
        for (final speed in [1.25, 0.75, 1.0]) {
          platform.calls.clear();
          await app.updatePreferences(
            app.preferences.copyWith(playbackSpeed: speed),
          );
          await tester.pumpAndSettle();
          expect(player.value.playbackSpeed, speed);
          expect(player.value.isPlaying, isTrue);
          expect(platform.calls, [('speed', id, speed)]);
          expect(_player(tester), same(player));
        }
        for (final fit in [VideoFit.contain, VideoFit.cover]) {
          platform.calls.clear();
          await app.updatePreferences(app.preferences.copyWith(videoFit: fit));
          await tester.pumpAndSettle();
          _expectFit(tester, fit);
          expect(platform.calls, isEmpty);
          expect(player.value.isPlaying, isTrue);
          expect(_player(tester), same(player));
        }
        expect(platform.sources, hasLength(1));
        expect(platform.disposed, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    _surfaceTest('speed changes while manually paused apply on the next play', (
      tester,
    ) async {
      await pumpSurface(tester);
      final player = _player(tester);
      await _tapSurface(tester);
      platform.calls.clear();
      await app.updatePreferences(
        app.preferences.copyWith(playbackSpeed: 1.25),
      );
      await tester.pumpAndSettle();
      expect(player.value.playbackSpeed, 1.25);
      expect(player.value.isPlaying, isFalse);
      expect(platform.calls, isEmpty);
      await _tapSurface(tester);
      expect(platform.calls, [
        ('play', player.playerId, null),
        ('speed', player.playerId, 1.25),
      ]);
      expect(_player(tester), same(player));
      expect(platform.sources, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    _surfaceTest(
      'initialization uses the latest preferences after a delayed event',
      (tester) async {
        platform.autoInitialize = false;
        await pumpSurface(tester);
        expect(find.byType(VideoPlayer), findsNothing);
        expect(find.byIcon(Icons.more_horiz), findsOneWidget);
        await tester.longPress(_surface);
        await tester.pumpAndSettle();
        expect(find.byType(ChoiceChip), findsNothing);
        await _tapSurface(tester);
        expect(platform.calls, isEmpty);
        const latest = AppPreferences(
          autoPlay: false,
          loopPlayback: false,
          playbackSpeed: 1.25,
          videoFit: VideoFit.contain,
        );
        await app.updatePreferences(latest);
        await tester.pumpAndSettle();
        platform.initializePlayer(0);
        await tester.pumpAndSettle();
        final player = _player(tester);
        expect(player.value.isInitialized, isTrue);
        expect(player.value.isPlaying, isFalse);
        expect(player.value.isLooping, isFalse);
        expect(player.value.playbackSpeed, 1.25);
        expect(platform.calls.where((call) => call.$1 == 'play'), isEmpty);
        _expectFit(tester, VideoFit.contain);
        await _tapSurface(tester);
        expect(platform.calls.last, ('speed', player.playerId, 1.25));
        expect(platform.sources, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );

    for (final speed in AppPreferences.playbackSpeeds) {
      _surfaceTest(
        'long press speed $speed calls the platform without saving it',
        (tester) async {
          const defaults = AppPreferences(playbackSpeed: 1.25);
          await pumpSurface(tester, preferences: defaults);
          final player = _player(tester);
          var preferenceNotifications = 0;
          app.preferencesNotifier.addListener(() => preferenceNotifications++);
          await _openOptions(tester);
          expect(
            find.byKey(const ValueKey('player_danmaku_send')),
            findsOneWidget,
            reason: '播放设置里应有发弹幕入口',
          );
          expect(AppPreferences.playbackSpeeds, [
            0.5,
            0.75,
            1.0,
            1.25,
            1.5,
            2.0,
            3.0,
          ]);
          for (final option in AppPreferences.playbackSpeeds) {
            final chip = tester.widget<ChoiceChip>(
              find.byKey(ValueKey('player_speed_$option')),
            );
            expect(chip.label, isA<Text>());
            expect((chip.label as Text).data, '${option}x');
            expect(chip.selected, option == defaults.playbackSpeed);
          }
          platform.calls.clear();
          await tester.tap(find.byKey(ValueKey('player_speed_$speed')));
          await tester.pumpAndSettle();
          expect(platform.calls, [('speed', player.playerId, speed)]);
          expect(player.value.playbackSpeed, speed);
          expect(player.value.isPlaying, isTrue);
          for (final option in AppPreferences.playbackSpeeds) {
            expect(
              tester
                  .widget<ChoiceChip>(
                    find.byKey(ValueKey('player_speed_$option')),
                  )
                  .selected,
              option == speed,
            );
          }
          expect(preferenceNotifications, 0);
          expect(app.preferences, same(defaults));
          expect(app.preferences.toJson(), defaults.toJson());
          await _closeOptions(tester);
          await _openOptions(tester);
          expect(
            tester
                .widget<ChoiceChip>(find.byKey(ValueKey('player_speed_$speed')))
                .selected,
            isTrue,
          );
          expect(_player(tester), same(player));
          expect(platform.sources, hasLength(1));
          expect(tester.takeException(), isNull);
        },
      );
    }

    _surfaceTest('长按视频左侧临时加速，松手恢复原倍速', (tester) async {
      await pumpSurface(tester);
      final player = _player(tester);
      expect(player.value.playbackSpeed, 1);

      final rect = tester.getRect(_surface);
      final gesture = await tester.startGesture(
        Offset(rect.left + rect.width * .25, rect.center.dy),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(player.value.playbackSpeed, 2);
      expect(find.text('2.0x 加速中'), findsOneWidget);

      await gesture.up();
      await tester.pump();
      expect(player.value.playbackSpeed, 1);
      expect(find.text('2.0x 加速中'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('自动连播开启时关闭循环，播完只回调一次', (tester) async {
      var completed = 0;
      await pumpSurface(
        tester,
        preferences: const AppPreferences(autoPlayNext: true),
        onCompleted: () => completed++,
      );
      final player = _player(tester);
      final id = player.playerId;
      expect(player.value.isLooping, isFalse);
      expect(platform.calls, contains(('loop', id, false)));

      void finish() {
        platform.streams[id]!.add(
          platform_interface.VideoEvent(
            eventType: platform_interface.VideoEventType.completed,
          ),
        );
      }

      finish();
      await tester.pump();
      await tester.pump();
      expect(completed, 1);

      finish();
      await tester.pump();
      await tester.pump();
      expect(completed, 1);
      expect(tester.takeException(), isNull);
    });

    _surfaceTest(
      'sound switch sends mute and unmute without changing preferences',
      (tester) async {
        await pumpSurface(tester);
        final player = _player(tester);
        final defaults = app.preferences;
        await _openOptions(tester);
        expect(
          tester
              .widget<SwitchListTile>(find.byType(SwitchListTile).first)
              .value,
          isTrue,
        );
        expect(find.text('声音'), findsOneWidget);
        expect(find.text('已开启'), findsOneWidget);
        for (final enabled in [false, true]) {
          platform.calls.clear();
          await tester.tap(find.byType(SwitchListTile).first);
          await tester.pumpAndSettle();
          final volume = enabled ? 1.0 : 0.0;
          expect(platform.calls, [('volume', player.playerId, volume)]);
          expect(player.value.volume, volume);
          expect(player.value.isPlaying, isTrue);
          expect(
            tester
                .widget<SwitchListTile>(find.byType(SwitchListTile).first)
                .value,
            enabled,
          );
          expect(find.text(enabled ? '已开启' : '当前静音'), findsOneWidget);
          expect(app.preferences, same(defaults));
        }
        await _closeOptions(tester);
        expect(find.byIcon(Icons.volume_up_rounded), findsNothing);
        expect(find.byIcon(Icons.volume_off_rounded), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    _surfaceTest(
      'long press retains the source menu and switches the real data source',
      (tester) async {
        const defaults = AppPreferences(
          autoPlay: false,
          loopPlayback: false,
          playbackSpeed: 1.25,
          videoFit: VideoFit.contain,
        );
        await pumpSurface(tester, preferences: defaults);
        final original = _player(tester);
        await _openOptions(tester);
        expect(find.text('当前源 1 · 共 2 个地址'), findsOneWidget);
        await tester.tap(find.text('切换播放源'));
        await tester.pumpAndSettle();
        expect(find.byType(ChoiceChip), findsNothing);
        expect(find.text('源 1 · 当前'), findsOneWidget);
        expect(find.text('源 2'), findsOneWidget);
        await tester.tap(find.text('源 2'));
        await tester.pumpAndSettle();
        await tester.pump();
        await tester.pumpAndSettle();
        final replacement = _player(tester);
        expect(replacement, isNot(same(original)));
        expect(platform.disposed, [original.playerId]);
        expect(platform.sources, hasLength(2));
        expect(platform.sources[replacement.playerId]!.uri, _post.playUrls[1]);
        expect(replacement.value.isPlaying, isFalse);
        expect(replacement.value.isLooping, isFalse);
        expect(replacement.value.playbackSpeed, 1.25);
        expect(replacement.value.volume, 1);
        _expectFit(tester, VideoFit.contain);
        expect(app.preferences, same(defaults));
        await _openOptions(tester);
        expect(find.text('当前源 2 · 共 2 个地址'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    _surfaceTest(
      'single-source posts keep sound and speed but omit source switching',
      (tester) async {
        final singleSource = VideoPost.fromSnapshot({
          ..._post.toJson(),
          'playUrls': [_post.videoUrl],
        });
        await pumpSurface(tester, post: singleSource);
        await _openOptions(tester);
        expect(find.text('声音'), findsOneWidget);
        expect(find.text('播放速度'), findsOneWidget);
        expect(find.text('切换播放源'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    _surfaceTest('unmount disposes the player and stops position polling', (
      tester,
    ) async {
      await pumpSurface(tester);
      final player = _player(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(platform.positionReads, greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pumpAndSettle();
      expect(platform.disposed, [player.playerId]);
      final reads = platform.positionReads;
      await tester.pump(const Duration(seconds: 1));
      expect(platform.positionReads, reads);
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('320px large text options remain usable without overflow', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await pumpSurface(tester, textScale: 2.6);
      await _openOptions(tester);
      expect(tester.takeException(), isNull);
      final speedControl = find.byKey(const ValueKey('player_speed_2.0'));
      await tester.ensureVisible(speedControl);
      await tester.pumpAndSettle();
      await tester.tap(speedControl);
      await tester.pumpAndSettle();
      expect(_player(tester).value.playbackSpeed, 2);
      await tester.ensureVisible(find.byType(SwitchListTile).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SwitchListTile).first);
      await tester.pumpAndSettle();
      expect(_player(tester).value.volume, 0);
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('浏览器拦截有声自动播放时静音起播并提示，首次点击直接恢复声音', (tester) async {
      platform.failPlays = 1;
      await pumpSurface(tester);
      final player = _player(tester);
      expect(player.value.isPlaying, isTrue);
      expect(player.value.volume, 0);
      expect(find.text('浏览器限制了有声自动播放，点击视频即可恢复声音'), findsOneWidget);
      expect(find.byKey(const ValueKey('player_unmute_hint')), findsOneWidget);

      // 第一次点击只恢复声音，不打断正在播放的视频。
      await _tapSurface(tester);
      expect(player.value.isPlaying, isTrue);
      expect(player.value.volume, 1);
      expect(find.byKey(const ValueKey('player_unmute_hint')), findsNothing);
      expect(
        platform.calls
            .where((call) => call.$1 == 'volume')
            .map((call) => call.$3),
        containsAllInOrder([0.0, 1.0]),
      );

      // 恢复声音之后，再次点击才按正常逻辑暂停。
      await _tapSurface(tester);
      expect(player.value.isPlaying, isFalse);
      expect(player.value.volume, 1);
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('手动静音后切换播放源，新控制器继承静音', (tester) async {
      await pumpSurface(tester);
      final original = _player(tester);
      await _openOptions(tester);
      await tester.tap(find.byType(SwitchListTile).first);
      await tester.pumpAndSettle();
      expect(original.value.volume, 0);
      await _closeOptions(tester);

      await _openOptions(tester);
      await tester.tap(find.text('切换播放源'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('源 2'));
      await tester.pumpAndSettle();
      await tester.pump();
      await tester.pumpAndSettle();

      final replacement = _player(tester);
      expect(replacement, isNot(same(original)));
      expect(platform.disposed, [original.playerId]);
      expect(replacement.value.volume, 0);
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('预加载器预热好的控制器可被直接接管', (tester) async {
      final api = DouyinWebApi(
        client: MockClient((_) async => http.Response('', 404)),
      );
      addTearDown(api.close);
      final preloader = VideoPreloader(
        api: api,
        ahead: 1,
        primeDuration: Duration.zero,
      );
      addTearDown(preloader.dispose);
      final preloaded = VideoPost.fromSnapshot({
        ..._post.toJson(),
        'id': 'preloaded-post',
        'videoUrl': 'https://video.example.test/preloaded.mp4',
        'playUrls': ['https://video.example.test/preloaded.mp4'],
      });
      preloader.update([_post, preloaded], 0);
      for (var i = 0; i < 50 && !preloader.isReady(preloaded.id); i++) {
        await tester.pump(const Duration(milliseconds: 5));
      }
      expect(preloader.isReady(preloaded.id), isTrue);
      expect(platform.sources, hasLength(1));

      await pumpSurface(tester, post: preloaded, preloader: preloader);
      expect(preloader.entryCount, 0);
      expect(platform.sources, hasLength(1));
      final player = _player(tester);
      expect(player.value.isInitialized, isTrue);
      expect(player.value.isPlaying, isTrue);
      expect(platform.sources[player.playerId]!.uri, preloaded.videoUrl);
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('视频进度条贴紧视频底边并铺满全宽', (tester) async {
      await tester.pumpWidget(
        AppScope(
          controller: app,
          child: const MaterialApp(
            home: Scaffold(body: PostFeedPage(post: _post, active: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bar = find.byKey(const ValueKey('video_progress_bar'));
      expect(bar, findsOneWidget);
      final barRect = tester.getRect(bar);
      final pageRect = tester.getRect(find.byType(PostFeedPage));
      expect(barRect.bottom, moreOrLessEquals(pageRect.bottom));
      expect(barRect.left, moreOrLessEquals(pageRect.left));
      expect(barRect.right, moreOrLessEquals(pageRect.right));
      expect(barRect.height, 24);
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('听视频模式隐藏画面并支持音频控件播放暂停与退出', (tester) async {
      await pumpSurface(tester);
      final player = _player(tester);
      expect(player.value.isPlaying, isTrue);

      await _openOptions(tester);
      await tester.tap(find.byKey(const ValueKey('player_listen_switch')));
      await tester.pumpAndSettle();
      expect(app.preferences.listenMode, isTrue);
      await _closeOptions(tester);

      expect(find.byKey(const ValueKey('listen_mode_view')), findsOneWidget);
      expect(find.text('正在听视频'), findsOneWidget);
      expect(player.value.isPlaying, isTrue);

      await tester.tap(find.byKey(const ValueKey('listen_play_button')));
      await tester.pumpAndSettle();
      expect(player.value.isPlaying, isFalse);

      await tester.tap(find.byKey(const ValueKey('listen_play_button')));
      await tester.pumpAndSettle();
      expect(player.value.isPlaying, isTrue);

      await tester.tap(find.byKey(const ValueKey('listen_exit_button')));
      await tester.pumpAndSettle();
      expect(app.preferences.listenMode, isFalse);
      expect(find.byKey(const ValueKey('listen_mode_view')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('听视频模式隐藏简介与操作栏，退出后恢复', (tester) async {
      await app.updatePreferences(const AppPreferences(listenMode: true));
      await tester.pumpWidget(
        AppScope(
          controller: app,
          child: const MaterialApp(
            home: Scaffold(body: PostFeedPage(post: _post, active: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('listen_mode_view')), findsOneWidget);
      expect(find.text('更多'), findsNothing);
      expect(find.text('@作者'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('listen_exit_button')));
      await tester.pumpAndSettle();
      expect(app.preferences.listenMode, isFalse);
      expect(find.byKey(const ValueKey('listen_mode_view')), findsNothing);
      expect(find.text('更多'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('作者主页或搜索页覆盖时暂停播放，返回后继续', (tester) async {
      await tester.pumpWidget(
        AppScope(
          controller: app,
          child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            home: const Scaffold(body: PostFeedPage(post: _post, active: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final player = _player(tester);
      expect(player.value.isPlaying, isTrue);

      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      // 作者主页（普通页面路由）覆盖视频页时暂停。
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('作者主页')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(player.value.isPlaying, isFalse);
      expect(platform.calls.where((call) => call.$1 == 'pause'), isNotEmpty);

      navigator.pop();
      await tester.pumpAndSettle();
      expect(player.value.isPlaying, isTrue);

      // 搜索页同样暂停，返回后恢复。
      unawaited(showSearchScreen(tester.element(find.byType(PostFeedPage))));
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsOneWidget);
      expect(player.value.isPlaying, isFalse);

      navigator.pop();
      await tester.pumpAndSettle();
      expect(player.value.isPlaying, isTrue);
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('多清晰度视频保存前先弹出清晰度选择', (tester) async {
      const post = VideoPost(
        id: 'quality-post',
        description: '多清晰度视频',
        author: VideoAuthor(id: 'test-author', nickname: '作者', avatarUrl: ''),
        coverUrl: '',
        videoUrl: 'https://video.example.test/first.mp4',
        playUrls: ['https://video.example.test/first.mp4'],
        webUrl: '',
        likeCount: 0,
        commentCount: 0,
        shareCount: 0,
        collectCount: 0,
        duration: Duration(seconds: 5),
        videoSources: [
          VideoSource(
            label: '超清 1080P',
            url: 'https://video.example.test/1080.mp4',
            bitRate: 2400000,
          ),
          VideoSource(
            label: '高清 720P',
            url: 'https://video.example.test/720.mp4',
            bitRate: 1200000,
          ),
        ],
      );
      await app.updatePreferences(const AppPreferences(autoPlay: false));
      await tester.pumpWidget(
        AppScope(
          controller: app,
          child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            home: const Scaffold(body: PostFeedPage(post: post, active: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.more_horiz_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存视频到本地'));
      await tester.pumpAndSettle();
      expect(find.text('选择下载清晰度'), findsOneWidget);
      expect(find.text('超清 1080P'), findsOneWidget);
      expect(find.text('高清 720P'), findsOneWidget);
      expect(find.text('2400 kbps'), findsOneWidget);

      Navigator.of(tester.element(find.text('选择下载清晰度'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('选择下载清晰度'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('播放设置可切换清晰度并重建播放器', (tester) async {
      const post = VideoPost(
        id: 'quality-play-post',
        description: '清晰度播放',
        author: VideoAuthor(id: 'test-author', nickname: '作者', avatarUrl: ''),
        coverUrl: '',
        videoUrl: 'https://video.example.test/first.mp4',
        playUrls: [
          'https://video.example.test/first.mp4',
          'https://video.example.test/second.mp4',
        ],
        webUrl: '',
        likeCount: 0,
        commentCount: 0,
        shareCount: 0,
        collectCount: 0,
        duration: Duration(seconds: 30),
        videoSources: [
          VideoSource(
            label: '超清 1080P',
            url: 'https://video.example.test/1080.mp4',
            bitRate: 2400000,
          ),
          VideoSource(
            label: '高清 720P',
            url: 'https://video.example.test/720.mp4',
            bitRate: 1200000,
          ),
        ],
      );
      await tester.pumpWidget(
        AppScope(
          controller: app,
          child: MaterialApp(
            navigatorObservers: [appRouteObserver],
            home: const Scaffold(body: PostFeedPage(post: post, active: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(platform.sources, hasLength(1));
      expect(
        '${platform.sources.values.first.uri}',
        'https://video.example.test/first.mp4',
      );

      final rect = tester.getRect(_surface);
      await tester.longPressAt(
        Offset(rect.left + rect.width * .75, rect.center.dy),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('player_quality_auto')),
            )
            .selected,
        isTrue,
      );
      expect(
        find.byKey(const ValueKey('player_quality_超清 1080P')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('player_quality_高清 720P')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('player_quality_高清 720P')),
      );
      await tester.tap(find.byKey(const ValueKey('player_quality_高清 720P')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('player_quality_高清 720P')),
        findsNothing,
        reason: '选择清晰度后关闭播放设置弹层',
      );
      expect(platform.sources, hasLength(2));
      expect(
        '${platform.sources.values.last.uri}',
        'https://video.example.test/720.mp4',
      );

      // 重新打开播放设置，已选档位保持选中。
      final nextRect = tester.getRect(_surface);
      await tester.longPressAt(
        Offset(nextRect.left + nextRect.width * .75, nextRect.center.dy),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('player_quality_高清 720P')),
            )
            .selected,
        isTrue,
      );
      await _closeOptions(tester);
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('弹幕字号与不透明度跟随设置', (tester) async {
      final controller = AppController(api: _DanmakuApi());
      addTearDown(controller.dispose);
      await controller.updatePreferences(
        const AppPreferences(
          danmakuScale: DanmakuScale.huge,
          danmakuOpacity: DanmakuOpacity.solid,
        ),
      );
      await tester.pumpWidget(
        AppScope(
          controller: controller,
          child: const MaterialApp(
            home: Scaffold(body: VideoSurface(post: _post, active: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 打开播放设置启用弹幕。
      final rect = tester.getRect(_surface);
      await tester.longPressAt(
        Offset(rect.left + rect.width * .75, rect.center.dy),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('player_danmaku_switch')));
      // 弹幕浮层自带 50ms 定时重绘，启用后不能用 pumpAndSettle。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final overlay = tester.widget<DanmakuOverlay>(
        find.byType(DanmakuOverlay),
      );
      expect(overlay.fontSize, DanmakuScale.huge.fontSize);
      expect(overlay.opacity, DanmakuOpacity.solid.value);

      // 运行中改设置，浮层立即跟随。
      await controller.updatePreferences(
        controller.preferences.copyWith(
          danmakuScale: DanmakuScale.small,
          danmakuOpacity: DanmakuOpacity.light,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final updated = tester.widget<DanmakuOverlay>(
        find.byType(DanmakuOverlay),
      );
      expect(updated.fontSize, DanmakuScale.small.fontSize);
      expect(updated.opacity, DanmakuOpacity.light.value);
      expect(tester.takeException(), isNull);
    });
    _surfaceTest('缓冲时显示加载指示器，缓冲结束后隐藏', (tester) async {
      await pumpSurface(tester);
      final player = _player(tester);
      expect(player.value.isPlaying, isTrue);
      platform.emitBuffering(player.playerId, true);
      await tester.pump();
      await tester.pump();
      expect(player.value.isBuffering, isTrue);
      expect(find.byKey(const ValueKey('player_buffering')), findsOneWidget);
      platform.emitBuffering(player.playerId, false);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('player_buffering')), findsNothing);
      expect(player.value.isBuffering, isFalse);
    });

    _surfaceTest('水平拖动显示进度预览并在松手后跳转到目标位置', (tester) async {
      await pumpSurface(tester);
      final player = _player(tester);
      final id = player.playerId;
      final rect = tester.getRect(_surface);
      final gesture = await tester.startGesture(rect.center);
      await gesture.moveBy(const Offset(80, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(160, 0));
      await tester.pump();
      expect(find.byKey(const ValueKey('player_seek_preview')), findsOneWidget);
      expect(find.textContaining('/ 02:00'), findsOneWidget);
      expect(platform.calls.where((call) => call.$1 == 'seek'), isEmpty);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('player_seek_preview')), findsNothing);
      final seeks = platform.calls
          .where((call) => call.$1 == 'seek' && call.$2 == id)
          .toList();
      expect(seeks, hasLength(1));
      final target = seeks.single.$3 as Duration;
      // 屏幕宽 480，横向拖动约 240 换算为 120 秒时长的一半左右。
      expect(target.inSeconds, inInclusiveRange(40, 75));
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('播放出错时自动切换到下一个播放地址', (tester) async {
      await pumpSurface(tester);
      final first = _player(tester);
      final firstId = first.playerId;
      platform.streams[firstId]!.addError(
        PlatformException(code: 'DECODE', message: '解码失败'),
      );
      await tester.pumpAndSettle();
      expect(platform.sources, hasLength(2));
      expect(platform.sources[1]!.uri, _post.playUrls[1]);
      expect(platform.disposed, contains(firstId));
      expect(find.textContaining('视频暂时无法播放'), findsNothing);
      final second = _player(tester);
      expect(second.playerId, isNot(firstId));
      expect(second.value.isInitialized, isTrue);
      expect(tester.takeException(), isNull);
    });

    _surfaceTest('应用切到后台自动暂停，回到前台继续播放', (tester) async {
      await pumpSurface(tester);
      final player = _player(tester);
      final id = player.playerId;
      expect(player.value.isPlaying, isTrue);
      platform.calls.clear();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(player.value.isPlaying, isFalse);
      expect(platform.calls.where((call) => call.$1 == 'pause'), [
        ('pause', id, null),
      ]);

      platform.calls.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(player.value.isPlaying, isTrue);
      expect(platform.calls.where((call) => call.$1 == 'play'), [
        ('play', id, null),
      ]);
      expect(tester.takeException(), isNull);
    });
  });
}
