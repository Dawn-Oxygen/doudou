import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../theme/app_theme.dart';

/// 移动端 / 桌面端直播播放器：优先使用平台原生 HLS 解码。
class LivePlayer extends StatefulWidget {
  const LivePlayer({
    super.key,
    required this.urls,
    this.autoPlay = true,
    this.onError,
  });

  final List<String> urls;
  final bool autoPlay;
  final ValueChanged<String>? onError;

  @override
  State<LivePlayer> createState() => _LivePlayerState();
}

class _LivePlayerState extends State<LivePlayer> {
  VideoPlayerController? _controller;
  int _index = 0;
  bool _started = false;
  bool _loading = true;
  String? _error;
  bool _muted = false;
  bool _controlsVisible = true;
  Timer? _hideTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _start();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (widget.urls.isEmpty) {
      setState(() {
        _loading = false;
        _error = '没有可用的直播地址';
      });
      return;
    }
    final url = widget.urls[_index.clamp(0, widget.urls.length - 1)];
    final controller = VideoPlayerController.networkUrl(Uri.parse(url));
    _controller = controller;
    try {
      await controller.initialize();
      if (!mounted || _controller != controller) {
        await controller.dispose();
        return;
      }
      await controller.setLooping(false);
      if (widget.autoPlay) await controller.play();
      setState(() {
        _loading = false;
        _error = null;
      });
      _scheduleHide();
    } catch (error) {
      if (!mounted || _controller != controller) return;
      await controller.dispose();
      _controller = null;
      if (_index + 1 < widget.urls.length) {
        _index += 1;
        await _start();
        return;
      }
      setState(() {
        _loading = false;
        _error = '直播画面加载失败，可能是清晰度线路暂不可用';
      });
      widget.onError?.call('$error');
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _controlsVisible = false);
    });
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHide();
  }

  void _togglePlay() {
    final controller = _controller;
    if (controller == null) return;
    setState(() {
      if (controller.value.isPlaying) {
        controller.pause();
      } else {
        unawaited(controller.play());
      }
    });
    _scheduleHide();
  }

  void _toggleMute() {
    final controller = _controller;
    if (controller == null) return;
    setState(() => _muted = !_muted);
    unawaited(controller.setVolume(_muted ? 0 : 1));
    _scheduleHide();
  }

  void _retry() {
    _hideTimer?.cancel();
    _controller?.dispose();
    _controller = null;
    setState(() {
      _loading = true;
      _error = null;
      _index = 0;
    });
    _start();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return ColoredBox(
      color: AppTheme.mediaSurface,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (controller != null && controller.value.isInitialized)
            GestureDetector(
              onTap: _toggleControls,
              child: FittedBox(
                fit: BoxFit.contain,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: controller.value.size.width,
                  height: controller.value.size.height,
                  child: VideoPlayer(controller),
                ),
              ),
            ),
          if (_loading)
            const Center(
              child: SizedBox(
                width: 34,
                height: 34,
                child: CircularProgressIndicator(
                  color: AppTheme.onOverlayVariant,
                ),
              ),
            ),
          if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.live_tv_rounded,
                      color: AppTheme.onOverlayDisabled,
                      size: 44,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: AppTheme.onOverlayVariant),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.tonalIcon(
                      onPressed: _retry,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('重新连接'),
                    ),
                  ],
                ),
              ),
            ),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 220),
            opacity: _controlsVisible ? 1 : 0,
            child: IgnorePointer(
              ignoring: !_controlsVisible,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [AppTheme.transparent, AppTheme.overlayScrim],
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton.filledTonal(
                        onPressed: _togglePlay,
                        style: IconButton.styleFrom(
                          backgroundColor: AppTheme.overlaySurface,
                          foregroundColor: AppTheme.onOverlay,
                        ),
                        icon: Icon(
                          controller?.value.isPlaying == true
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        onPressed: _toggleMute,
                        style: IconButton.styleFrom(
                          backgroundColor: AppTheme.overlaySurface,
                          foregroundColor: AppTheme.onOverlay,
                        ),
                        icon: Icon(
                          _muted
                              ? Icons.volume_off_rounded
                              : Icons.volume_up_rounded,
                        ),
                      ),
                      const Spacer(),
                      if (controller != null)
                        Text(
                          '直播中',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(color: AppTheme.onOverlayVariant),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
