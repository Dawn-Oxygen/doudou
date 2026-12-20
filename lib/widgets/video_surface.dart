import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../models/app_preferences.dart';
import '../models/danmaku.dart';
import '../models/video_post.dart';
import '../services/douyin_web_api.dart';
import '../services/video_preloader.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'danmaku_overlay.dart';
import 'image_viewer.dart';

class VideoSurface extends StatefulWidget {
  const VideoSurface({
    super.key,
    required this.post,
    required this.active,
    this.onCompleted,
    this.preloader,
  });

  final VideoPost post;
  final bool active;

  /// 开启自动连播时，当前视频播放结束会回调一次。
  final VoidCallback? onCompleted;

  /// 上层列表的预加载器，切换到本条时可接管已预热的控制器。
  final VideoPreloader? preloader;

  @override
  State<VideoSurface> createState() => _VideoSurfaceState();
}

class _VideoSurfaceState extends State<VideoSurface> {
  VideoPlayerController? _controller;
  Object? _error;
  PageController? _galleryController;
  int _galleryIndex = 0;
  bool _started = false;
  double? _dragValue;
  bool _resumeAfterSeek = false;
  List<String> _sources = const [];
  int _sourceIndex = 0;
  bool _refreshedSources = false;
  AppPreferences? _preferences;
  AppController? _app;
  Timer? _progressTimer;
  bool _resumed = false;
  bool _completionNotified = false;

  /// 用户主动静音（长按右侧播放设置）；新控制器也要继承该偏好。
  bool _userMuted = false;

  /// 浏览器拦截有声自动播放后临时静音，下一次用户手势会恢复音量。
  bool _autoplayMuted = false;
  bool _autoplayHintShown = false;

  bool get _shouldLoop {
    final preferences = _preferences;
    if (preferences == null) return false;
    return preferences.loopPlayback && !preferences.autoPlayNext;
  }

  void _onControllerUpdate() {
    final value = _controller?.value;
    if (value == null || !value.isInitialized) return;
    if (!widget.active || !(_preferences?.autoPlayNext ?? false)) {
      _completionNotified = false;
      return;
    }
    if (!value.isCompleted) {
      _completionNotified = false;
      return;
    }
    if (_completionNotified) return;
    _completionNotified = true;
    widget.onCompleted?.call();
  }

  /// 弹幕列表；为空表示该作品没有弹幕或尚未加载完成。
  List<Danmaku> _danmaku = const [];
  bool _danmakuLoaded = false;

  /// 弹幕默认关闭，可在长按播放设置里开启。
  bool _danmakuEnabled = false;

  /// 长按左侧临时加速前的倍速；为 null 表示当前没有加速。
  double? _boostPreviousSpeed;
  double? _boostSpeed;
  static const _longPressBoostSpeed = 2.0;

  @override
  void initState() {
    super.initState();
    if (widget.post.isImagePost) {
      _galleryController = PageController();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final previous = _preferences;
    final app = AppScope.of(context);
    _app = app;
    final preferences = app.preferences;
    _preferences = preferences;
    if (widget.post.isImagePost) return;
    if (!_started) {
      _started = true;
      _initialize();
      _noteViewed();
      return;
    }
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (previous?.loopPlayback != preferences.loopPlayback ||
        previous?.autoPlayNext != preferences.autoPlayNext) {
      unawaited(controller.setLooping(_shouldLoop));
    }
    if (previous?.playbackSpeed != preferences.playbackSpeed) {
      unawaited(controller.setPlaybackSpeed(preferences.playbackSpeed));
    }
    if (widget.active && previous?.autoPlay != preferences.autoPlay) {
      if (preferences.autoPlay) {
        unawaited(_play(controller));
      } else {
        unawaited(controller.pause());
      }
    }
  }

  void _noteViewed() {
    if (!widget.active) return;
    final controller = AppScope.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(controller.recordHistory(widget.post));
    });
  }

  void _ensureSources() {
    if (_sources.isNotEmpty) return;
    _sources = playableVideoSources(widget.post);
    _sourceIndex = 0;
  }

  Future<void> _initialize() async {
    _ensureSources();
    if (_sources.isEmpty) {
      setState(() => _error = '没有可播放的视频地址');
      return;
    }
    final api = AppScope.of(context).api;
    final rawSource = _sources[_sourceIndex];
    final preloaded = _sourceIndex == 0
        ? widget.preloader?.takeReady(widget.post, rawSource)
        : null;
    final url = api.playbackUrl(rawSource, viaProxy: kIsWeb);
    final controller =
        preloaded ??
        VideoPlayerController.networkUrl(
          Uri.parse(url),
          httpHeaders: videoRequestHeaders,
        );
    _controller = controller;
    _completionNotified = false;
    _autoplayMuted = false;
    controller.addListener(_onControllerUpdate);
    try {
      if (!controller.value.isInitialized) {
        await controller.initialize();
      }
      if (!mounted || _controller != controller) {
        await controller.dispose();
        return;
      }
      if (_userMuted && controller.value.volume > 0) {
        await controller.setVolume(0);
      }
      await controller.setLooping(_shouldLoop);
      await controller.setPlaybackSpeed(_preferences!.playbackSpeed);
      await _restoreProgress(controller);
      _startProgressTimer();
      if (widget.active && _preferences!.autoPlay) await _play(controller);
      if (mounted) setState(() {});
      // 弹幕在播放器就绪后再拉取，避免与首帧加载争抢连接。
      unawaited(_loadDanmaku(controller));
    } catch (error) {
      if (!mounted || _controller != controller) return;
      _controller = null;
      await controller.dispose();
      if (_sourceIndex + 1 < _sources.length) {
        setState(() {
          _sourceIndex += 1;
          _error = null;
        });
        await _initialize();
        return;
      }
      if (!_refreshedSources) {
        _refreshedSources = true;
        final fresh = await _refreshSources(api);
        if (!mounted) return;
        if (fresh) {
          setState(() => _error = null);
          await _initialize();
          return;
        }
      }
      if (mounted) setState(() => _error = error);
    }
  }

  /// 拉取当前作品的弹幕。
  ///
  /// 弹幕只是装饰，失败时静默忽略，不影响视频播放。
  Future<void> _loadDanmaku(VideoPlayerController controller) async {
    if (_danmakuLoaded) return;
    _danmakuLoaded = true;
    try {
      final duration = controller.value.duration.inMilliseconds;
      final page = await AppScope.of(context).api.fetchDanmaku(
        widget.post,
        durationMs: duration > 0 ? duration : 60000,
      );
      if (!mounted) return;
      if (page.items.isEmpty) return;
      setState(() => _danmaku = page.items);
    } catch (_) {
      // 忽略：没有弹幕时照常播放。
    }
  }

  /// 重新打开作品时跳回上次观看位置；只恢复一次，避免用户手动拖动后被覆盖。
  Future<void> _restoreProgress(VideoPlayerController controller) async {
    if (_resumed) return;
    _resumed = true;
    final app = _app;
    if (app == null || !(_preferences?.resumePlayback ?? false)) return;
    final saved = app.progressOf(widget.post.id);
    if (saved == null || saved <= 0) return;
    final total = controller.value.duration.inMilliseconds;
    final target = total > 1000 ? saved.clamp(0, total - 1000) : saved;
    if (target <= 0) return;
    try {
      await controller.seekTo(Duration(milliseconds: target));
    } catch (_) {
      // 个别平台不支持初始化后立即跳转，忽略即可。
    }
  }

  void _startProgressTimer() {
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _saveProgress(),
    );
  }

  void _saveProgress({bool force = false}) {
    final app = _app;
    final controller = _controller;
    if (app == null || controller == null) return;
    final value = controller.value;
    if (!value.isInitialized) return;
    if (!force && !value.isPlaying) return;
    unawaited(
      app.saveProgress(
        widget.post.id,
        position: value.position,
        duration: value.duration,
      ),
    );
  }

  Future<void> _play(VideoPlayerController controller) async {
    try {
      await controller.play();
    } catch (_) {
      // 浏览器会阻止有声自动播放：先静音起播，等用户下一次点击/滑动再恢复声音。
      _autoplayMuted = true;
      await controller.setVolume(0);
      await controller.play();
      if (mounted && !_autoplayHintShown) {
        _autoplayHintShown = true;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('浏览器限制了有声自动播放，点击视频即可恢复声音')),
        );
      }
    }
  }

  /// 浏览器拦截自动播放造成的临时静音在用户手势后恢复；手动静音不自动恢复。
  Future<void> _restoreSound(VideoPlayerController controller) async {
    if (!_autoplayMuted || _userMuted) return;
    _autoplayMuted = false;
    try {
      await controller.setVolume(1);
    } catch (_) {
      // 控制器已切换或释放时忽略。
    }
  }

  /// 本地地址全部失效时，通过作品详情接口重新签发播放地址。
  Future<bool> _refreshSources(DouyinWebApi api) async {
    if (widget.post.webUrl.isEmpty) return false;
    try {
      final post = await api.fetchPost(widget.post.webUrl);
      final urls = post.playUrls.isNotEmpty
          ? post.playUrls
          : (post.videoUrl.isEmpty ? const <String>[] : [post.videoUrl]);
      if (urls.isEmpty) return false;
      _sources = urls;
      _sourceIndex = 0;
      _refreshedSources = false;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _switchSource(int index) async {
    if (index < 0 || index >= _sources.length || index == _sourceIndex) return;
    final previous = _controller;
    _controller = null;
    setState(() {
      _sourceIndex = index;
      _error = null;
      _refreshedSources = false;
    });
    await previous?.dispose();
    if (mounted) await _initialize();
  }

  Future<void> _showSources() async {
    final selected = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  Text(
                    '切换播放源',
                    style: Theme.of(sheetContext).textTheme.titleMedium,
                  ),
                  const Spacer(),
                  Text(
                    '共 ${_sources.length} 个地址',
                    style: Theme.of(sheetContext).textTheme.bodySmall?.copyWith(
                      color: Theme.of(sheetContext)
                          .colorScheme
                          .onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: _sources.length,
                itemBuilder: (context, index) {
                  final active = index == _sourceIndex;
                  final uri = Uri.tryParse(_sources[index]);
                  final host = uri?.host ?? '未知地址';
                  final path = uri?.path ?? '';
                  return ListTile(
                    leading: Icon(
                      active ? Icons.wifi_rounded : Icons.wifi_find_rounded,
                      color: active
                          ? Theme.of(context).colorScheme.primary
                          : null,
                    ),
                    title: Text('源 ${index + 1}${active ? ' · 当前' : ''}'),
                    subtitle: Text(
                      path.contains('/aweme/v1/play/') ? '$host · 接口签发' : host,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: active ? const Icon(Icons.check_circle) : null,
                    onTap: () => Navigator.pop(sheetContext, index),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (selected != null) await _switchSource(selected);
  }

  @override
  void didUpdateWidget(covariant VideoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    if (widget.active) {
      _noteViewed();
    } else {
      _stopBoost();
    }
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (widget.active && _preferences!.autoPlay) {
      unawaited(_resumePlayback(controller, userGesture: true));
    } else {
      unawaited(controller.pause());
      _saveProgress(force: true);
    }
  }

  void _togglePlay() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    setState(() {
      if (controller.value.isPlaying) {
        controller.pause();
      } else {
        unawaited(_resumePlayback(controller, userGesture: true));
      }
    });
  }

  /// 已播放到结尾时先回到开头，再重新播放。
  Future<void> _resumePlayback(
    VideoPlayerController controller, {
    bool userGesture = false,
  }) async {
    if (userGesture) await _restoreSound(controller);
    if (controller.value.isCompleted) {
      await controller.seekTo(Duration.zero);
    }
    await _play(controller);
  }

  /// 长按左侧临时加速；长按右侧仍打开播放设置。
  void _handleLongPressStart(LongPressStartDetails details) {
    final width = context.size?.width ?? MediaQuery.sizeOf(context).width;
    if (details.localPosition.dx < width / 2) {
      _startBoost();
    } else {
      _showPlayerOptions();
    }
  }

  void _startBoost() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (_boostPreviousSpeed != null) return;
    final previous = controller.value.playbackSpeed;
    final target = previous < _longPressBoostSpeed
        ? _longPressBoostSpeed
        : previous;
    _boostPreviousSpeed = previous;
    _boostSpeed = target;
    setState(() {});
    unawaited(_restoreSound(controller));
    unawaited(controller.setPlaybackSpeed(target));
  }

  void _stopBoost() {
    final previous = _boostPreviousSpeed;
    if (previous == null) return;
    _boostPreviousSpeed = null;
    _boostSpeed = null;
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      unawaited(controller.setPlaybackSpeed(previous));
    }
    if (mounted) setState(() {});
  }

  /// 长按视频右侧弹出播放设置：声音、倍速与播放源。
  Future<void> _showPlayerOptions() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    await _restoreSound(controller);
    if (!mounted) return;
    var speed = controller.value.playbackSpeed;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final value = controller.value;
          final soundOn = value.volume > 0;
          return SafeArea(
            child: SingleChildScrollView(
              key: const ValueKey('player_options_sheet'),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile(
                    secondary: Icon(
                      soundOn
                          ? Icons.volume_up_rounded
                          : Icons.volume_off_rounded,
                    ),
                    title: const Text('声音'),
                    subtitle: Text(soundOn ? '已开启' : '当前静音'),
                    value: soundOn,
                    onChanged: (on) async {
                      _userMuted = !on;
                      _autoplayMuted = false;
                      await controller.setVolume(on ? 1 : 0);
                      if (sheetContext.mounted) setSheetState(() {});
                    },
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    key: const ValueKey('player_danmaku_switch'),
                    secondary: const Icon(Icons.subtitles_rounded),
                    title: const Text('弹幕'),
                    subtitle: Text(
                      _danmaku.isEmpty ? '该作品暂无弹幕' : '共 ${_danmaku.length} 条',
                    ),
                    value: _danmakuEnabled && _danmaku.isNotEmpty,
                    onChanged: _danmaku.isEmpty
                        ? null
                        : (on) {
                            setSheetState(() {});
                            setState(() => _danmakuEnabled = on);
                          },
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.speed_rounded),
                            const SizedBox(width: 12),
                            const Expanded(child: Text('播放速度')),
                            Text(
                              '${speed}x',
                              style: Theme.of(sheetContext).textTheme.bodyMedium
                                  ?.copyWith(
                                    color: Theme.of(sheetContext)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final option in AppPreferences.playbackSpeeds)
                              ChoiceChip(
                                key: ValueKey('player_speed_$option'),
                                label: Text('${option}x'),
                                selected: speed == option,
                                onSelected: (_) async {
                                  speed = option;
                                  await controller.setPlaybackSpeed(speed);
                                  if (sheetContext.mounted) {
                                    setSheetState(() {});
                                  }
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (_sources.length > 1) ...[
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.swap_horiz_rounded),
                      title: const Text('切换播放源'),
                      subtitle: Text(
                        '当前源 ${_sourceIndex + 1} · 共 ${_sources.length} 个地址',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        _showSources();
                      },
                    ),
                  ],
                  const SizedBox(height: 8),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _seekStart(double value) {
    final controller = _controller;
    if (controller == null) return;
    _resumeAfterSeek = controller.value.isPlaying;
    if (_resumeAfterSeek) controller.pause();
    setState(() => _dragValue = value);
  }

  void _seekUpdate(double value) {
    setState(() => _dragValue = value);
    _controller?.seekTo(Duration(milliseconds: value.round()));
  }

  void _seekEnd(double value) {
    final controller = _controller;
    setState(() => _dragValue = null);
    controller?.seekTo(Duration(milliseconds: value.round()));
    if (_resumeAfterSeek && controller != null) {
      unawaited(_restoreSound(controller));
      controller.play();
    }
    _resumeAfterSeek = false;
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _saveProgress(force: true);
    _controller
      ?..removeListener(_onControllerUpdate)
      ..dispose();
    _galleryController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.post.isImagePost) {
      return _ImageGallery(
        images: widget.post.images,
        controller: _galleryController!,
        index: _galleryIndex,
        onPageChanged: (index) => setState(() => _galleryIndex = index),
      );
    }
    final controller = _controller;
    return GestureDetector(
      key: const ValueKey('player_surface'),
      onTap: _togglePlay,
      onLongPressStart: _handleLongPressStart,
      onLongPressEnd: (_) => _stopBoost(),
      onLongPressCancel: _stopBoost,
      child: Stack(
        fit: StackFit.expand,
        children: [
          PostCover(url: widget.post.coverUrl),
          if (controller != null)
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: controller,
              builder: (context, value, _) {
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    if (value.isInitialized)
                      IgnorePointer(
                        child: LayoutBuilder(
                          builder: (context, constraints) => ColoredBox(
                            color: AppTheme.mediaSurface,
                            child: FittedBox(
                              fit: _preferences!.videoFit.resolve(
                                videoSize: value.size,
                                viewportSize: constraints.biggest,
                              ),
                              clipBehavior: Clip.hardEdge,
                              child: SizedBox(
                                width: value.size.width,
                                height: value.size.height,
                                child: VideoPlayer(controller),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _togglePlay,
                        onLongPressStart: _handleLongPressStart,
                        onLongPressEnd: (_) => _stopBoost(),
                        onLongPressCancel: _stopBoost,
                      ),
                    ),
                    if (!value.isPlaying && _error == null)
                      IgnorePointer(
                        child: Center(
                          child: Container(
                            width: 68,
                            height: 68,
                            decoration: const BoxDecoration(
                              color: AppTheme.onOverlayDisabled,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              value.isInitialized
                                  ? Icons.play_arrow_rounded
                                  : Icons.more_horiz,
                              color: AppTheme.onOverlay,
                              size: 44,
                            ),
                          ),
                        ),
                      ),
                    if (value.isInitialized)
                      Positioned(
                        left: 8,
                        right: 8,
                        bottom: 0,
                        child: _buildProgress(context, value),
                      ),
                    if (value.isInitialized && _danmakuEnabled)
                      Positioned.fill(
                        child: DanmakuOverlay(
                          items: _danmaku,
                          positionMs: value.position.inMilliseconds,
                        ),
                      ),
                  ],
                );
              },
            ),
          if (_boostSpeed != null)
            Positioned(
              top: 12,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.overlayScrim,
                      borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.fast_forward_rounded,
                          color: AppTheme.onOverlay,
                          size: 15,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${_boostSpeed}x 加速中',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(color: AppTheme.onOverlay),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.wifi_off_rounded,
                      color: AppTheme.onOverlayDisabled,
                      size: 38,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '视频暂时无法播放\n可能是播放地址已过期或当前平台不支持',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: AppTheme.onOverlayVariant,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      alignment: WrapAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () {
                            setState(() {
                              _error = null;
                              _controller?.dispose();
                              _controller = null;
                              _refreshedSources = false;
                            });
                            _initialize();
                          },
                          icon: const Icon(Icons.refresh),
                          label: const Text('重新加载'),
                        ),
                        if (_sources.length > 1)
                          FilledButton.tonalIcon(
                            onPressed: _showSources,
                            icon: const Icon(Icons.swap_horiz_rounded),
                            label: const Text('切换播放源'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildProgress(BuildContext context, VideoPlayerValue value) {
    final max = value.duration.inMilliseconds.toDouble();
    final buffered = [
      if (max > 0)
        (value.buffered.isEmpty
                ? value.position.inMilliseconds.toDouble()
                : value.buffered.last.end.inMilliseconds.toDouble())
            .clamp(0.0, max),
    ];
    final current = (_dragValue ?? value.position.inMilliseconds.toDouble())
        .clamp(0.0, max <= 0 ? 1.0 : max)
        .toDouble();
    return SizedBox(
      height: 26,
      child: SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 2.5,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4.5),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
          activeTrackColor: AppTheme.like,
          inactiveTrackColor: AppTheme.onOverlay.withValues(alpha: .24),
          secondaryActiveTrackColor: AppTheme.onOverlay.withValues(alpha: .38),
          thumbColor: AppTheme.onOverlay,
          overlayColor: AppTheme.onOverlay.withValues(alpha: .24),
          trackShape: const RectangularSliderTrackShape(),
        ),
        child: Slider(
          value: max <= 0 ? 0 : current,
          max: max <= 0 ? 1 : max,
          secondaryTrackValue: buffered.isEmpty ? null : buffered.first,
          onChangeStart: max <= 0 ? null : _seekStart,
          onChanged: max <= 0 ? null : _seekUpdate,
          onChangeEnd: max <= 0 ? null : _seekEnd,
        ),
      ),
    );
  }
}

class _ImageGallery extends StatelessWidget {
  const _ImageGallery({
    required this.images,
    required this.controller,
    required this.index,
    required this.onPageChanged,
  });

  final List<String> images;
  final PageController controller;
  final int index;
  final ValueChanged<int> onPageChanged;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        PageView.builder(
          controller: controller,
          itemCount: images.length,
          onPageChanged: onPageChanged,
          itemBuilder: (context, page) => ColoredBox(
            color: AppTheme.mediaSurface,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      ImageViewerScreen(images: images, initialIndex: page),
                ),
              ),
              child: Image.network(
                images[page],
                fit: BoxFit.contain,
                loadingBuilder: (context, child, progress) {
                  if (progress == null) return child;
                  return const Center(
                    child: SizedBox(
                      width: 32,
                      height: 32,
                      child: CircularProgressIndicator(
                        color: AppTheme.onOverlayVariant,
                      ),
                    ),
                  );
                },
                errorBuilder: (_, _, _) => const Center(
                  child: Icon(
                    Icons.broken_image_outlined,
                    color: AppTheme.onOverlayDisabled,
                    size: 40,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (images.length > 1)
          Positioned(
            left: 0,
            right: 0,
            bottom: 18,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var dot = 0; dot < images.length; dot++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: dot == index ? 16 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: dot == index
                          ? AppTheme.onOverlay
                          : AppTheme.onOverlayDisabled,
                      borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
