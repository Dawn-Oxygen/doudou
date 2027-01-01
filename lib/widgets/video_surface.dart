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
import 'login_sheet.dart';

class VideoSurface extends StatefulWidget {
  const VideoSurface({
    super.key,
    required this.post,
    required this.active,
    this.onCompleted,
    this.preloader,
    this.onControllerChanged,
  });

  final VideoPost post;
  final bool active;

  /// 开启自动连播时，当前视频播放结束会回调一次。
  final VoidCallback? onCompleted;

  /// 上层列表的预加载器，切换到本条时可接管已预热的控制器。
  final VideoPreloader? preloader;

  /// 播放控制器创建/释放时通知上层，便于在视频下方单独布局进度条。
  final ValueChanged<VideoPlayerController?>? onControllerChanged;

  @override
  State<VideoSurface> createState() => _VideoSurfaceState();
}

class _VideoSurfaceState extends State<VideoSurface>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  Object? _error;
  PageController? _galleryController;
  int _galleryIndex = 0;
  bool _started = false;
  List<String> _sources = const [];
  int _sourceIndex = 0;
  bool _refreshedSources = false;

  /// 作品可选的清晰度档位（来自 `video.bit_rate`）；`_qualityIndex < 0` 表示自动。
  List<VideoSource> _qualityOptions = const [];
  int _qualityIndex = -1;

  /// 切换清晰度/播放源时先记下当前进度，新控制器就绪后恢复。
  Duration? _pendingSeek;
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

  /// 水平拖动快进 / 快退：起点进度与当前预览目标（毫秒）。
  double? _seekStartMs;
  double? _seekTargetMs;

  /// 播放过程中出错时只触发一次自动换源 / 重签。
  bool _recoveringError = false;

  bool get _shouldLoop {
    final preferences = _preferences;
    if (preferences == null) return false;
    return preferences.loopPlayback && !preferences.autoPlayNext;
  }

  void _onControllerUpdate() {
    final controller = _controller;
    final value = controller?.value;
    if (value == null) return;
    if (value.hasError && !_recoveringError && _error == null) {
      _recoveringError = true;
      scheduleMicrotask(() => _recoverFromError(controller!));
    }
    if (!value.isInitialized) return;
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
    WidgetsBinding.instance.addObserver(this);
    if (widget.post.isImagePost) {
      _galleryController = PageController();
    }
  }

  /// 应用切到后台时保存进度并结束临时加速。
  ///
  /// 暂停 / 恢复播放由 video_player 自带的生命周期观察者负责，
  /// 这里避免重复调用 platform 导致同一事件触发两次暂停或播放。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused &&
        state != AppLifecycleState.hidden) {
      return;
    }
    _stopBoost();
    _saveProgress(force: true);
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
    _qualityOptions = widget.post.videoSources;
    _applySources();
  }

  /// 自动：使用全部可播放地址逐一兜底；指定清晰度：只播放该档地址。
  void _applySources() {
    if (_qualityIndex >= 0 && _qualityIndex < _qualityOptions.length) {
      _sources = [_qualityOptions[_qualityIndex].url];
    } else {
      _sources = playableVideoSources(widget.post);
    }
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
    widget.onControllerChanged?.call(controller);
    _completionNotified = false;
    _autoplayMuted = false;
    _recoveringError = false;
    controller.addListener(_onControllerUpdate);
    try {
      if (!controller.value.isInitialized) {
        await controller.initialize();
      }
      if (!mounted || _controller != controller) {
        await controller.dispose();
        return;
      }
      if (_userMuted || _autoplayMuted) {
        if (controller.value.volume > 0) await controller.setVolume(0);
      } else if (controller.value.volume <= 0) {
        // 预热/复用控制器可能还停留在静音状态，接管后明确恢复音量。
        await controller.setVolume(1);
      }
      await controller.setLooping(_shouldLoop);
      await controller.setPlaybackSpeed(_preferences!.playbackSpeed);
      await _restoreProgress(controller);
      final pending = _pendingSeek;
      if (pending != null && pending > Duration.zero) {
        _pendingSeek = null;
        try {
          await controller.seekTo(pending);
        } catch (_) {
          // 平台不支持初始化后立即跳转时忽略，从头播放即可。
        }
      }
      _startProgressTimer();
      if (widget.active && _preferences!.autoPlay) await _play(controller);
      if (mounted) setState(() {});
      // 弹幕在播放器就绪后再拉取，避免与首帧加载争抢连接。
      unawaited(_loadDanmaku(controller));
    } catch (error) {
      if (!mounted || _controller != controller) return;
      _controller = null;
      widget.onControllerChanged?.call(null);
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

  /// 播放过程中出错（解码失败、地址过期等）时自动切到下一个地址；
  /// 所有本地地址都失败后再通过作品详情接口重签一次。
  Future<void> _recoverFromError(VideoPlayerController controller) async {
    if (!mounted || _controller != controller) {
      _recoveringError = false;
      return;
    }
    final message = controller.value.errorDescription;
    if (_sourceIndex + 1 < _sources.length) {
      await _switchSource(_sourceIndex + 1);
      _recoveringError = false;
      return;
    }
    final api = _app?.api;
    if (!_refreshedSources && api != null) {
      _refreshedSources = true;
      final fresh = await _refreshSources(api);
      if (fresh && mounted) {
        _recoveringError = false;
        await _initialize();
        return;
      }
    }
    _recoveringError = false;
    if (mounted) {
      setState(() {
        _error = message == null || message.isEmpty ? '视频播放失败' : message;
      });
    }
  }

  /// 水平拖动快进 / 快退：视频宽度对应整段时长，松开后一次性跳转。
  void _handleSeekDragStart(DragStartDetails details) {
    final controller = _controller;
    final value = controller?.value;
    if (controller == null || value == null || !value.isInitialized) return;
    if (value.duration <= Duration.zero) return;
    _stopBoost();
    unawaited(_restoreSound(controller));
    setState(() {
      _seekStartMs = value.position.inMilliseconds.toDouble();
      _seekTargetMs = _seekStartMs;
    });
  }

  void _handleSeekDragUpdate(DragUpdateDetails details) {
    final start = _seekStartMs;
    final controller = _controller;
    if (start == null || controller == null) return;
    if (!controller.value.isInitialized) return;
    final total = controller.value.duration.inMilliseconds;
    if (total <= 0) return;
    final width = context.size?.width ?? MediaQuery.sizeOf(context).width;
    if (width <= 0) return;
    final delta = (details.primaryDelta ?? 0) / width * total;
    final current = _seekTargetMs ?? start;
    setState(() {
      _seekTargetMs = (current + delta).clamp(0.0, total.toDouble()).toDouble();
    });
  }

  void _handleSeekDragEnd(DragEndDetails details) {
    final start = _seekStartMs;
    final target = _seekTargetMs;
    final controller = _controller;
    setState(() {
      _seekStartMs = null;
      _seekTargetMs = null;
    });
    if (start == null || target == null || controller == null) return;
    if (!controller.value.isInitialized) return;
    // 拖动距离过短时当作误触，不打断当前播放。
    if ((target - start).abs() < 500) return;
    unawaited(controller.seekTo(Duration(milliseconds: target.round())));
  }

  void _handleSeekDragCancel() {
    if (_seekStartMs == null && _seekTargetMs == null) return;
    setState(() {
      _seekStartMs = null;
      _seekTargetMs = null;
    });
  }

  String _formatSeekTime(Duration duration) {
    final totalSeconds = duration.inSeconds < 0 ? 0 : duration.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
  }

  Widget _buildSeekPreview(BuildContext context) {
    final total = _controller?.value.duration ?? Duration.zero;
    final target = Duration(milliseconds: (_seekTargetMs ?? 0).round());
    final start = _seekStartMs ?? 0;
    final deltaSeconds = ((target.inMilliseconds - start) / 1000).round();
    final forward = deltaSeconds >= 0;
    return IgnorePointer(
      child: Center(
        child: Container(
          key: const ValueKey('player_seek_preview'),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: AppTheme.overlayScrim,
            borderRadius: BorderRadius.circular(AppTheme.radiusPill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                forward
                    ? Icons.fast_forward_rounded
                    : Icons.fast_rewind_rounded,
                color: AppTheme.onOverlay,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(
                '${_formatSeekTime(target)} / ${_formatSeekTime(total)}',
                style: Theme.of(context).textTheme.labelLarge
                    ?.copyWith(color: AppTheme.onOverlay),
              ),
              const SizedBox(width: 8),
              Text(
                '${forward ? '+' : '-'}${deltaSeconds.abs()}s',
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: AppTheme.onOverlayVariant),
              ),
            ],
          ),
        ),
      ),
    );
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
      if (mounted) setState(() {});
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
    if (mounted) setState(() {});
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
      // 刷新拿到的是最新签名地址，清晰度选择回到自动、按新地址重新兜底。
      _qualityOptions = post.videoSources;
      _qualityIndex = -1;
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
    final position = previous?.value.position;
    if (position != null && position > Duration.zero) _pendingSeek = position;
    _controller = null;
    widget.onControllerChanged?.call(null);
    setState(() {
      _sourceIndex = index;
      _error = null;
      _refreshedSources = false;
    });
    await previous?.dispose();
    if (mounted) await _initialize();
  }

  /// 切换播放清晰度：`index < 0` 回到自动选源。
  Future<void> _selectQuality(int index) async {
    if (index == _qualityIndex) return;
    final previous = _controller;
    final position = previous?.value.position;
    if (position != null && position > Duration.zero) _pendingSeek = position;
    _controller = null;
    widget.onControllerChanged?.call(null);
    setState(() {
      _qualityIndex = index;
      _applySources();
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
    if (_autoplayMuted && !_userMuted) {
      // 浏览器拦截有声自动播放后处于静音播放：第一次点按只恢复声音，不打断播放。
      unawaited(_resumePlayback(controller, userGesture: true));
      return;
    }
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
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 2, 12, 2),
                    child: Row(
                      children: [
                        const Icon(Icons.subtitles_rounded),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('弹幕'),
                              Text(
                                _danmaku.isEmpty
                                    ? '该作品暂无弹幕'
                                    : '共 ${_danmaku.length} 条',
                                style: Theme.of(sheetContext)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(
                                      color: Theme.of(sheetContext)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          key: const ValueKey('player_danmaku_send'),
                          onPressed: () {
                            Navigator.pop(sheetContext);
                            unawaited(_composeDanmaku());
                          },
                          child: const Text('发弹幕'),
                        ),
                        Switch(
                          key: const ValueKey('player_danmaku_switch'),
                          value: _danmakuEnabled && _danmaku.isNotEmpty,
                          onChanged: _danmaku.isEmpty
                              ? null
                              : (on) {
                                  setSheetState(() {});
                                  setState(() => _danmakuEnabled = on);
                                },
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    key: const ValueKey('player_listen_switch'),
                    secondary: const Icon(Icons.headphones_rounded),
                    title: const Text('听视频'),
                    subtitle: Text(
                      AppScope.of(sheetContext).preferences.listenMode
                          ? '已开启 · 关闭画面仅播放声音，切换页面也能继续听'
                          : '关闭画面仅播放声音，切换页面也能继续听',
                    ),
                    value: AppScope.of(sheetContext).preferences.listenMode,
                    onChanged: (on) async {
                      await _setListenMode(on);
                      if (sheetContext.mounted) setSheetState(() {});
                      if (mounted) setState(() {});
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
                  if (_qualityOptions.length > 1) ...[
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.hd_rounded),
                              const SizedBox(width: 12),
                              const Expanded(child: Text('清晰度')),
                              Text(
                                _qualityIndex < 0
                                    ? '自动'
                                    : _qualityOptions[_qualityIndex].label,
                                style: Theme.of(sheetContext)
                                    .textTheme
                                    .bodyMedium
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
                              ChoiceChip(
                                key: const ValueKey('player_quality_auto'),
                                label: const Text('自动'),
                                selected: _qualityIndex < 0,
                                onSelected: (_) {
                                  Navigator.pop(sheetContext);
                                  unawaited(_selectQuality(-1));
                                },
                              ),
                              for (var i = 0; i < _qualityOptions.length; i++)
                                ChoiceChip(
                                  key: ValueKey(
                                    'player_quality_${_qualityOptions[i].label}',
                                  ),
                                  label: Text(_qualityOptions[i].label),
                                  selected: _qualityIndex == i,
                                  onSelected: (_) {
                                    Navigator.pop(sheetContext);
                                    unawaited(_selectQuality(i));
                                  },
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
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

  /// 在当前播放进度发一条弹幕；失败提示原因，成功后立刻叠加到本地弹幕列表。
  Future<void> _composeDanmaku() async {
    final app = AppScope.of(context);
    if (!app.hasCookie) {
      unawaited(showLoginSheet(context));
      return;
    }
    final position = _controller?.value.position ?? Duration.zero;
    final text = await showDialog<String>(
      context: context,
      builder: (_) =>
          _DanmakuDialog(positionLabel: _formatDanmakuPosition(position)),
    );
    final clean = (text ?? '').trim();
    if (clean.isEmpty || !mounted) return;
    try {
      await app.api.sendDanmaku(
        widget.post.id,
        position: position,
        text: clean,
      );
      if (!mounted) return;
      setState(() {
        _danmakuLoaded = true;
        _danmaku = [
          ..._danmaku,
          Danmaku(
            id: 'local-${DateTime.now().millisecondsSinceEpoch}',
            text: clean,
            offsetTime: position.inMilliseconds,
          ),
        ];
        _danmakuEnabled = true;
      });
      showAppSnackBar(context, '弹幕已发送');
    } on DouyinApiException catch (error) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        error.message.isEmpty ? '弹幕发送失败，请稍后重试' : error.message,
      );
    } catch (_) {
      if (!mounted) return;
      showAppSnackBar(context, '弹幕发送失败，请稍后重试');
    }
  }

  String _formatDanmakuPosition(Duration position) {
    final minutes = position.inMinutes;
    final seconds = (position.inSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Future<void> _setListenMode(bool on) async {
    final app = AppScope.of(context);
    await app.updatePreferences(app.preferences.copyWith(listenMode: on));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
    final listening = _preferences?.listenMode ?? false;
    return GestureDetector(
      key: const ValueKey('player_surface'),
      onTap: _togglePlay,
      onLongPressStart: _handleLongPressStart,
      onLongPressEnd: (_) => _stopBoost(),
      onLongPressCancel: _stopBoost,
      onHorizontalDragStart: _handleSeekDragStart,
      onHorizontalDragUpdate: _handleSeekDragUpdate,
      onHorizontalDragEnd: _handleSeekDragEnd,
      onHorizontalDragCancel: _handleSeekDragCancel,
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
                    if (value.isInitialized &&
                        value.isBuffering &&
                        value.isPlaying &&
                        _error == null)
                      IgnorePointer(
                        child: Center(
                          child: Container(
                            key: const ValueKey('player_buffering'),
                            width: 48,
                            height: 48,
                            padding: const EdgeInsets.all(12),
                            decoration: const BoxDecoration(
                              color: AppTheme.onOverlayDisabled,
                              shape: BoxShape.circle,
                            ),
                            child: const CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: AppTheme.onOverlay,
                            ),
                          ),
                        ),
                      ),
                    if (value.isInitialized && _danmakuEnabled)
                      Positioned.fill(
                        child: DanmakuOverlay(
                          items: _danmaku,
                          positionMs: value.position.inMilliseconds,
                          fontSize:
                              _preferences?.danmakuScale.fontSize ??
                              DanmakuScale.medium.fontSize,
                          opacity:
                              _preferences?.danmakuOpacity.value ??
                              DanmakuOpacity.clear.value,
                        ),
                      ),
                  ],
                );
              },
            ),
          if (_autoplayMuted &&
              !_userMuted &&
              (controller?.value.isInitialized ?? false))
            Positioned(
              top: 72,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    key: const ValueKey('player_unmute_hint'),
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
                          Icons.volume_off_rounded,
                          color: AppTheme.onOverlay,
                          size: 16,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '已静音播放 · 点击开启声音',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(color: AppTheme.onOverlay),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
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
          if (_seekTargetMs != null) _buildSeekPreview(context),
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
                              widget.onControllerChanged?.call(null);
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
          if (listening && _error == null)
            Positioned.fill(
              child: _ListenModeView(
                post: widget.post,
                controller: controller,
                onTogglePlay: _togglePlay,
                onExit: () => unawaited(_setListenMode(false)),
              ),
            ),
        ],
      ),
    );
  }
}

/// 听视频模式：隐藏视频画面，用封面与音频控制替代（参考抖音「听视频」）。
class _ListenModeView extends StatelessWidget {
  const _ListenModeView({
    required this.post,
    required this.controller,
    required this.onTogglePlay,
    required this.onExit,
  });

  final VideoPost post;
  final VideoPlayerController? controller;
  final VoidCallback onTogglePlay;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = post.description.trim().isEmpty
        ? '抖音视频'
        : post.description.trim();
    return DecoratedBox(
      key: const ValueKey('listen_mode_view'),
      decoration: const BoxDecoration(color: AppTheme.mediaSurface),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Opacity(opacity: .42, child: PostCover(url: post.coverUrl)),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xCC0B0F0E),
                  Color(0xF20B0F0E),
                  Color(0xFF0B0F0E),
                ],
              ),
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final coverSize = (constraints.maxHeight * .28).clamp(
                128.0,
                220.0,
              );
              return Center(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 64, 24, 48),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SizedBox(
                      width: (constraints.maxWidth - 48).clamp(0.0, 380.0),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.overlaySurface,
                              borderRadius: BorderRadius.circular(
                                AppTheme.radiusPill,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.headphones_rounded,
                                  size: 16,
                                  color: AppTheme.onOverlay,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '正在听视频',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: AppTheme.onOverlay,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 22),
                          Container(
                            width: coverSize,
                            height: coverSize,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppTheme.onOverlay.withValues(alpha: .12),
                              border: Border.all(
                                color: AppTheme.onOverlay.withValues(
                                  alpha: .22,
                                ),
                                width: 3,
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: AppTheme.overlayScrimStrong,
                                  blurRadius: 28,
                                  offset: Offset(0, 12),
                                ),
                              ],
                            ),
                            child: ClipOval(
                              child: PostCover(url: post.coverUrl),
                            ),
                          ),
                          const SizedBox(height: 22),
                          Text(
                            title,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleLarge?.copyWith(
                              color: AppTheme.onOverlay,
                              fontWeight: FontWeight.w600,
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  post.author.nickname.isEmpty
                                      ? '抖音创作者'
                                      : '@${post.author.nickname}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: AppTheme.onOverlayVariant,
                                  ),
                                ),
                              ),
                              if (post.author.verified) ...[
                                const SizedBox(width: 4),
                                const Icon(
                                  Icons.verified,
                                  size: 15,
                                  color: AppTheme.accent,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 18),
                          Builder(
                            builder: (_) {
                              Widget controls(VideoPlayerValue value) {
                                final playing =
                                    value.isInitialized && value.isPlaying;
                                return Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton.filled(
                                      key: const ValueKey('listen_play_button'),
                                      onPressed: value.isInitialized
                                          ? onTogglePlay
                                          : null,
                                      tooltip: playing ? '暂停' : '播放',
                                      style: IconButton.styleFrom(
                                        backgroundColor: AppTheme.onOverlay,
                                        foregroundColor: AppTheme.mediaSurface,
                                        disabledBackgroundColor: AppTheme
                                            .onOverlay
                                            .withValues(alpha: .24),
                                        minimumSize: const Size(64, 64),
                                      ),
                                      iconSize: 36,
                                      icon: Icon(
                                        playing
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      value.isInitialized
                                          ? '${formatDuration(value.position)} / ${formatDuration(value.duration)}'
                                          : '正在加载音频…',
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            color: AppTheme.onOverlayVariant,
                                          ),
                                    ),
                                  ],
                                );
                              }

                              final player = controller;
                              if (player == null) {
                                return controls(
                                  const VideoPlayerValue.uninitialized(),
                                );
                              }
                              return ValueListenableBuilder<VideoPlayerValue>(
                                valueListenable: player,
                                builder: (context, value, _) => controls(value),
                              );
                            },
                          ),
                          const SizedBox(height: 8),
                          TextButton.icon(
                            key: const ValueKey('listen_exit_button'),
                            onPressed: onExit,
                            style: TextButton.styleFrom(
                              foregroundColor: AppTheme.onOverlayVariant,
                            ),
                            icon: const Icon(
                              Icons.fullscreen_rounded,
                              size: 18,
                            ),
                            label: const Text('看视频'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// 视频播放进度条：贴紧视频底边的 Material 3 细进度条。
///
/// 参考抖音底部进度线：横跨画面全宽、紧贴视频底边，保留可拖拽的小圆点。
class VideoProgressBar extends StatefulWidget {
  const VideoProgressBar({super.key, required this.controller});

  final VideoPlayerController? controller;

  @override
  State<VideoProgressBar> createState() => _VideoProgressBarState();
}

class _VideoProgressBarState extends State<VideoProgressBar> {
  double? _dragValue;
  bool _resumeAfterSeek = false;

  void _seekStart(double value) {
    final controller = widget.controller;
    if (controller == null) return;
    _resumeAfterSeek = controller.value.isPlaying;
    if (_resumeAfterSeek) controller.pause();
    setState(() => _dragValue = value);
  }

  void _seekUpdate(double value) {
    setState(() => _dragValue = value);
    unawaited(widget.controller?.seekTo(Duration(milliseconds: value.round())));
  }

  void _seekEnd(double value) {
    final controller = widget.controller;
    setState(() => _dragValue = null);
    if (controller == null) {
      _resumeAfterSeek = false;
      return;
    }
    unawaited(controller.seekTo(Duration(milliseconds: value.round())));
    if (_resumeAfterSeek) controller.play();
    _resumeAfterSeek = false;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (controller == null) return const SizedBox.shrink();
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        if (!value.isInitialized) return const SizedBox.shrink();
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
        // 视频浮层使用深色方案的强调色，轨道、滑块与状态层遵循 Material 3 比例。
        final scheme = AppTheme.colorScheme(
          AppScope.of(context).themeSeedColor,
          Brightness.dark,
        );
        return SizedBox(
          key: const ValueKey('video_progress_bar'),
          height: 24,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              trackHeight: 3,
              trackShape: const _EdgeAlignedTrackShape(bottomInset: 3),
              thumbShape: const RoundSliderThumbShape(
                enabledThumbRadius: 4.5,
                elevation: 0,
                pressedElevation: 0,
              ),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              activeTrackColor: scheme.primary,
              inactiveTrackColor: AppTheme.onOverlay.withValues(alpha: .24),
              secondaryActiveTrackColor: AppTheme.onOverlay.withValues(
                alpha: .44,
              ),
              thumbColor: scheme.primary,
              overlayColor: scheme.primary.withValues(alpha: .16),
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
      },
    );
  }
}

/// 把轨道贴到滑块底边，让进度条紧贴视频画面下沿。
class _EdgeAlignedTrackShape extends RoundedRectSliderTrackShape {
  const _EdgeAlignedTrackShape({this.bottomInset = 3});

  final double bottomInset;

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final trackHeight = sliderTheme.trackHeight ?? 4;
    final top = offset.dy + parentBox.size.height - trackHeight - bottomInset;
    return Rect.fromLTWH(offset.dx, top, parentBox.size.width, trackHeight);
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

class _DanmakuDialog extends StatefulWidget {
  const _DanmakuDialog({required this.positionLabel});

  final String positionLabel;

  @override
  State<_DanmakuDialog> createState() => _DanmakuDialogState();
}

class _DanmakuDialogState extends State<_DanmakuDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _controller.text);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('发弹幕'),
      content: TextField(
        key: const ValueKey('danmaku_input'),
        controller: _controller,
        autofocus: true,
        maxLength: 50,
        textInputAction: TextInputAction.send,
        decoration: InputDecoration(
          hintText: '此刻在想什么…',
          helperText: '将出现在 ${widget.positionLabel}',
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('danmaku_send'),
          onPressed: _submit,
          child: const Text('发送'),
        ),
      ],
    );
  }
}
