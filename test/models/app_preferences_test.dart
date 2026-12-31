import 'package:doudou/models/app_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('$AppPreferences', () {
    test('defaults preserve existing behavior', () {
      const value = AppPreferences();
      expect(value.color, AppColor.blue);
      expect(value.textScale, 1);
      expect(value.gridDensity, GridDensity.standard);
      expect(value.showPostDetails, isTrue);
      expect(value.recordWatchHistory, isTrue);
      expect(value.recordSearchHistory, isTrue);
      expect(value.startupPage, StartupPage.home);
      expect(value.autoPlay, isTrue);
      expect(value.loopPlayback, isTrue);
      expect(value.playbackSpeed, 1);
      expect(value.videoFit, VideoFit.adaptive);
      expect(value.resumePlayback, isTrue);
      expect(value.immersiveMode, isFalse);
      expect(value.autoPlayNext, isFalse);
      expect(value.dynamicColor, isFalse);
    });

    test('all supported values round trip', () {
      for (final color in AppColor.values) {
        for (final density in GridDensity.values) {
          for (final scale in AppPreferences.textScales) {
            final value = AppPreferences(
              color: color,
              gridDensity: density,
              textScale: scale,
              showPostDetails: false,
              recordWatchHistory: false,
              recordSearchHistory: false,
            );
            expect(
              AppPreferences.fromJson(value.toJson()).toJson(),
              value.toJson(),
            );
            expect(color.label, isNotEmpty);
            expect(density.label, isNotEmpty);
          }
        }
      }
    });

    test('playback and startup values round trip', () {
      for (final page in StartupPage.values) {
        for (final fit in VideoFit.values) {
          for (final speed in AppPreferences.playbackSpeeds) {
            for (final autoPlay in [false, true]) {
              for (final loop in [false, true]) {
                final value = AppPreferences(
                  startupPage: page,
                  videoFit: fit,
                  playbackSpeed: speed,
                  autoPlay: autoPlay,
                  loopPlayback: loop,
                );
                expect(
                  AppPreferences.fromJson(value.toJson()).toJson(),
                  value.toJson(),
                );
                expect(page.label, isNotEmpty);
                expect(page.navigationIndex, isIn([0, 2]));
                expect(fit.label, isNotEmpty);
              }
            }
          }
        }
      }
    });

    test('弹幕字号与不透明度可持久化，旧数据回落默认值', () {
      for (final scale in DanmakuScale.values) {
        for (final opacity in DanmakuOpacity.values) {
          final value = AppPreferences(
            danmakuScale: scale,
            danmakuOpacity: opacity,
          );
          expect(
            AppPreferences.fromJson(value.toJson()).toJson(),
            value.toJson(),
          );
          expect(scale.label, isNotEmpty);
          expect(scale.fontSize, greaterThan(0));
          expect(opacity.label, isNotEmpty);
          expect(opacity.value, inInclusiveRange(0, 1));
        }
      }
      expect(
        AppPreferences.fromJson(const {}).danmakuScale,
        DanmakuScale.medium,
      );
      expect(
        AppPreferences.fromJson(const {}).danmakuOpacity,
        DanmakuOpacity.clear,
      );
      expect(
        AppPreferences.fromJson(const {
          'danmaku_scale': 'unknown',
          'danmaku_opacity': 9,
        }).toJson(),
        const AppPreferences().toJson(),
      );
    });

    test('智能适配只在竖屏容器里完整显示横屏视频', () {
      const portraitPhone = Size(480, 900);
      const landscapeWindow = Size(900, 480);
      const landscapeVideo = Size(1920, 1080);
      const portraitVideo = Size(1080, 1920);
      expect(
        VideoFit.adaptive.resolve(
          videoSize: landscapeVideo,
          viewportSize: portraitPhone,
        ),
        BoxFit.contain,
      );
      expect(
        VideoFit.adaptive.resolve(
          videoSize: portraitVideo,
          viewportSize: portraitPhone,
        ),
        BoxFit.cover,
      );
      expect(
        VideoFit.adaptive.resolve(
          videoSize: landscapeVideo,
          viewportSize: landscapeWindow,
        ),
        BoxFit.cover,
      );
      // 横屏看竖屏视频：完整显示整条画面，不把上下裁掉。
      expect(
        VideoFit.adaptive.resolve(
          videoSize: portraitVideo,
          viewportSize: landscapeWindow,
        ),
        BoxFit.contain,
      );
      expect(
        VideoFit.contain.resolve(
          videoSize: landscapeVideo,
          viewportSize: landscapeWindow,
        ),
        BoxFit.contain,
      );
      expect(
        VideoFit.cover.resolve(
          videoSize: landscapeVideo,
          viewportSize: portraitPhone,
        ),
        BoxFit.cover,
      );
    });

    test('旧版本保存的裁剪填充迁移为智能适配', () {
      for (final json in <Map<String, dynamic>>[
        {'video_fit': 'cover'},
        {'video_fit': 'stretch'},
        {'video_fit_mode': 'unknown'},
      ]) {
        expect(AppPreferences.fromJson(json).videoFit, VideoFit.adaptive);
      }
      expect(
        AppPreferences.fromJson({'video_fit': 'contain'}).videoFit,
        VideoFit.contain,
      );
      expect(
        AppPreferences.fromJson({'video_fit_mode': 'cover'}).videoFit,
        VideoFit.cover,
      );
    });

    test('unknown and malformed persisted values use defaults', () {
      for (final json in <Map<String, dynamic>>[
        {},
        {'color': 'unknown', 'grid_density': 7, 'text_scale': 100},
        {
          'text_scale': '1.3',
          'show_post_details': 'false',
          'record_watch_history': 0,
          'record_search_history': null,
          'startup_page': 'messages',
          'auto_play': 'false',
          'loop_playback': 0,
          'playback_speed': '1.5',
          'video_fit': 'stretch',
        },
        {'startup_page': 3, 'playback_speed': 20, 'video_fit': null},
      ]) {
        expect(
          AppPreferences.fromJson(json).toJson(),
          const AppPreferences().toJson(),
        );
      }
    });

    test('copyWith keeps omitted values and replaces selected values', () {
      const value = AppPreferences(color: AppColor.blue, textScale: 1.3);
      expect(value.copyWith().toJson(), value.toJson());
      final updated = value.copyWith(
        color: AppColor.teal,
        textScale: 0.9,
        gridDensity: GridDensity.compact,
        showPostDetails: false,
        recordWatchHistory: false,
        recordSearchHistory: false,
        startupPage: StartupPage.profile,
        autoPlay: false,
        loopPlayback: false,
        playbackSpeed: 1.25,
        videoFit: VideoFit.contain,
        immersiveMode: true,
        autoPlayNext: true,
        dynamicColor: true,
        danmakuScale: DanmakuScale.large,
        danmakuOpacity: DanmakuOpacity.solid,
      );
      expect(
        updated.toJson(),
        const AppPreferences(
          color: AppColor.teal,
          textScale: 0.9,
          gridDensity: GridDensity.compact,
          showPostDetails: false,
          recordWatchHistory: false,
          recordSearchHistory: false,
          startupPage: StartupPage.profile,
          autoPlay: false,
          loopPlayback: false,
          playbackSpeed: 1.25,
          videoFit: VideoFit.contain,
          immersiveMode: true,
          autoPlayNext: true,
          dynamicColor: true,
          danmakuScale: DanmakuScale.large,
          danmakuOpacity: DanmakuOpacity.solid,
        ).toJson(),
      );
      expect(value.color, AppColor.blue);
    });
  });

  group('首页布局', () {
    test('默认全屏滑动，可持久化为双栏瀑布流，未知值回退默认', () {
      expect(const AppPreferences().homeLayout, HomeLayout.feed);
      const waterfall = AppPreferences(homeLayout: HomeLayout.waterfall);
      expect(waterfall.toJson()['home_layout'], 'waterfall');
      expect(
        AppPreferences.fromJson(waterfall.toJson()).homeLayout,
        HomeLayout.waterfall,
      );
      expect(
        AppPreferences.fromJson(const {'home_layout': 'unknown'}).homeLayout,
        HomeLayout.feed,
      );
      expect(
        waterfall.copyWith(homeLayout: HomeLayout.feed).homeLayout,
        HomeLayout.feed,
      );
    });
  });
}
