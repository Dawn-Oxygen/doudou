import 'package:flutter/material.dart';

enum AppColor {
  green('标志绿', Color(0xFF2DB35A)),
  rose('品牌红', Color(0xFFFE2C55)),
  teal('青绿', Color(0xFF00897B)),
  blue('海蓝', Color(0xFF1565C0)),
  violet('紫罗兰', Color(0xFF7E57C2)),
  orange('暖橙', Color(0xFFEF6C00));

  const AppColor(this.label, this.seed);

  final String label;
  final Color seed;
}

enum GridDensity {
  comfortable('宽松', 280),
  standard('标准', 220),
  compact('紧凑', 170);

  const GridDensity(this.label, this.cardWidth);

  final String label;
  final double cardWidth;
}

enum StartupPage {
  home('首页', 0),
  profile('我的', 2);

  const StartupPage(this.label, this.navigationIndex);

  final String label;
  final int navigationIndex;
}

enum VideoFit {
  adaptive('智能适配'),
  contain('完整显示'),
  cover('裁剪填充');

  const VideoFit(this.label);

  final String label;

  /// 计算实际填充方式。
  ///
  /// 智能适配在「视频与容器方向相反」时完整显示，避免放大裁掉大半画面：
  /// 竖屏容器放横屏视频、横屏容器放竖屏视频（如横屏全屏看竖屏视频）；
  /// 方向一致时保持铺满。
  BoxFit resolve({required Size videoSize, required Size viewportSize}) {
    if (this == VideoFit.contain) return BoxFit.contain;
    if (this == VideoFit.cover) return BoxFit.cover;
    final landscapeVideo = videoSize.width > videoSize.height;
    final landscapeViewport = viewportSize.width > viewportSize.height;
    return landscapeVideo != landscapeViewport ? BoxFit.contain : BoxFit.cover;
  }
}

/// 首页视频流布局。
enum HomeLayout {
  feed('全屏滑动'),
  waterfall('双栏瀑布流');

  const HomeLayout(this.label);

  final String label;
}

/// 视频弹幕字号档位。
enum DanmakuScale {
  small('小', 12),
  medium('中', 15),
  large('大', 19),
  huge('特大', 24);

  const DanmakuScale(this.label, this.fontSize);

  final String label;
  final double fontSize;
}

/// 视频弹幕不透明度档位。
enum DanmakuOpacity {
  light('半透明', 0.5),
  soft('柔和', 0.72),
  clear('清晰', 0.9),
  solid('不透明', 1);

  const DanmakuOpacity(this.label, this.value);

  final String label;
  final double value;
}

/// 读取画面适配设置。
///
/// 旧版本只保存 `video_fit`，且默认值是裁剪填充；升级后统一迁移为智能适配，
/// 避免手机竖屏继续把横屏视频裁掉大半。旧版本里主动选过「完整显示」的保持原样。
VideoFit _readVideoFit(Map<String, dynamic> json) {
  final stored = json['video_fit_mode'];
  if (stored is String) {
    return VideoFit.values.firstWhere(
      (value) => value.name == stored,
      orElse: () => VideoFit.adaptive,
    );
  }
  return json['video_fit'] == VideoFit.contain.name
      ? VideoFit.contain
      : VideoFit.adaptive;
}

@immutable
class AppPreferences {
  const AppPreferences({
    this.color = AppColor.blue,
    this.textScale = 1,
    this.gridDensity = GridDensity.standard,
    this.showPostDetails = true,
    this.recordWatchHistory = true,
    this.recordSearchHistory = true,
    this.startupPage = StartupPage.home,
    this.autoPlay = true,
    this.loopPlayback = true,
    this.playbackSpeed = 1,
    this.videoFit = VideoFit.adaptive,
    this.resumePlayback = true,
    this.immersiveMode = false,
    this.autoPlayNext = false,
    this.dynamicColor = false,
    this.listenMode = false,
    this.danmakuScale = DanmakuScale.medium,
    this.danmakuOpacity = DanmakuOpacity.clear,
    this.homeLayout = HomeLayout.feed,
  });

  static const textScales = [0.9, 1.0, 1.15, 1.3];
  static const playbackSpeeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

  final AppColor color;
  final double textScale;
  final GridDensity gridDensity;
  final bool showPostDetails;
  final bool recordWatchHistory;
  final bool recordSearchHistory;
  final StartupPage startupPage;
  final bool autoPlay;
  final bool loopPlayback;
  final double playbackSpeed;
  final VideoFit videoFit;

  /// 重新打开作品时是否从上次观看位置继续播放。
  final bool resumePlayback;

  /// 首页沉浸模式：只保留视频标题，隐藏顶栏、操作按钮和全局导航。
  final bool immersiveMode;

  /// 播放结束后自动进入下一条作品。
  final bool autoPlayNext;

  /// 动态取色：根据当前播放视频的封面生成主题色。
  final bool dynamicColor;

  /// 听视频模式：隐藏视频画面、仅播放声音，切换页面时也继续收听。
  final bool listenMode;

  /// 视频弹幕的文字大小与不透明度。
  final DanmakuScale danmakuScale;
  final DanmakuOpacity danmakuOpacity;

  /// 首页布局：全屏滑动或双栏瀑布流。
  final HomeLayout homeLayout;

  AppPreferences copyWith({
    AppColor? color,
    double? textScale,
    GridDensity? gridDensity,
    bool? showPostDetails,
    bool? recordWatchHistory,
    bool? recordSearchHistory,
    StartupPage? startupPage,
    bool? autoPlay,
    bool? loopPlayback,
    double? playbackSpeed,
    VideoFit? videoFit,
    bool? resumePlayback,
    bool? immersiveMode,
    bool? autoPlayNext,
    bool? dynamicColor,
    bool? listenMode,
    DanmakuScale? danmakuScale,
    DanmakuOpacity? danmakuOpacity,
    HomeLayout? homeLayout,
  }) => AppPreferences(
    color: color ?? this.color,
    textScale: textScale ?? this.textScale,
    gridDensity: gridDensity ?? this.gridDensity,
    showPostDetails: showPostDetails ?? this.showPostDetails,
    recordWatchHistory: recordWatchHistory ?? this.recordWatchHistory,
    recordSearchHistory: recordSearchHistory ?? this.recordSearchHistory,
    startupPage: startupPage ?? this.startupPage,
    autoPlay: autoPlay ?? this.autoPlay,
    loopPlayback: loopPlayback ?? this.loopPlayback,
    playbackSpeed: playbackSpeed ?? this.playbackSpeed,
    videoFit: videoFit ?? this.videoFit,
    resumePlayback: resumePlayback ?? this.resumePlayback,
    immersiveMode: immersiveMode ?? this.immersiveMode,
    autoPlayNext: autoPlayNext ?? this.autoPlayNext,
    dynamicColor: dynamicColor ?? this.dynamicColor,
    listenMode: listenMode ?? this.listenMode,
    danmakuScale: danmakuScale ?? this.danmakuScale,
    danmakuOpacity: danmakuOpacity ?? this.danmakuOpacity,
    homeLayout: homeLayout ?? this.homeLayout,
  );

  factory AppPreferences.fromJson(Map<String, dynamic> json) {
    final scale = json['text_scale'];
    final speed = json['playback_speed'];
    return AppPreferences(
      color: AppColor.values.firstWhere(
        (value) => value.name == json['color'],
        orElse: () => AppColor.blue,
      ),
      textScale: scale is num && textScales.contains(scale.toDouble())
          ? scale.toDouble()
          : 1,
      gridDensity: GridDensity.values.firstWhere(
        (value) => value.name == json['grid_density'],
        orElse: () => GridDensity.standard,
      ),
      showPostDetails: json['show_post_details'] is bool
          ? json['show_post_details'] as bool
          : true,
      recordWatchHistory: json['record_watch_history'] is bool
          ? json['record_watch_history'] as bool
          : true,
      recordSearchHistory: json['record_search_history'] is bool
          ? json['record_search_history'] as bool
          : true,
      startupPage: StartupPage.values.firstWhere(
        (value) => value.name == json['startup_page'],
        orElse: () => StartupPage.home,
      ),
      autoPlay: json['auto_play'] is bool ? json['auto_play'] as bool : true,
      loopPlayback: json['loop_playback'] is bool
          ? json['loop_playback'] as bool
          : true,
      playbackSpeed: speed is num && playbackSpeeds.contains(speed.toDouble())
          ? speed.toDouble()
          : 1,
      videoFit: _readVideoFit(json),
      resumePlayback: json['resume_playback'] is bool
          ? json['resume_playback'] as bool
          : true,
      immersiveMode: json['immersive_mode'] is bool
          ? json['immersive_mode'] as bool
          : false,
      autoPlayNext: json['auto_play_next'] is bool
          ? json['auto_play_next'] as bool
          : false,
      dynamicColor: json['dynamic_color'] is bool
          ? json['dynamic_color'] as bool
          : false,
      listenMode: json['listen_mode'] is bool
          ? json['listen_mode'] as bool
          : false,
      danmakuScale: DanmakuScale.values.firstWhere(
        (value) => value.name == json['danmaku_scale'],
        orElse: () => DanmakuScale.medium,
      ),
      danmakuOpacity: DanmakuOpacity.values.firstWhere(
        (value) => value.name == json['danmaku_opacity'],
        orElse: () => DanmakuOpacity.clear,
      ),
      homeLayout: HomeLayout.values.firstWhere(
        (value) => value.name == json['home_layout'],
        orElse: () => HomeLayout.feed,
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'color': color.name,
    'text_scale': textScale,
    'grid_density': gridDensity.name,
    'show_post_details': showPostDetails,
    'record_watch_history': recordWatchHistory,
    'record_search_history': recordSearchHistory,
    'startup_page': startupPage.name,
    'auto_play': autoPlay,
    'loop_playback': loopPlayback,
    'playback_speed': playbackSpeed,
    'video_fit_mode': videoFit.name,
    'resume_playback': resumePlayback,
    'immersive_mode': immersiveMode,
    'auto_play_next': autoPlayNext,
    'dynamic_color': dynamicColor,
    'listen_mode': listenMode,
    'danmaku_scale': danmakuScale.name,
    'danmaku_opacity': danmakuOpacity.name,
    'home_layout': homeLayout.name,
  };
}
