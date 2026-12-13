import 'package:doudou/models/app_preferences.dart';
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
      expect(value.videoFit, VideoFit.cover);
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
                expect(fit.fit.name, fit.name);
              }
            }
          }
        }
      }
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
        ).toJson(),
      );
      expect(value.color, AppColor.blue);
    });
  });
}
