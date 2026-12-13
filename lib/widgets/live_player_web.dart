import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

import '../theme/app_theme.dart';

/// Web 端直播播放器：hls.js 解 HLS，浏览器原生 HLS 兜底。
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
  late final String _viewId =
      'dd-live-${DateTime.now().microsecondsSinceEpoch}';
  late final web.HTMLVideoElement _video;
  Timer? _loadTimer;
  Timer? _readyTimer;
  JSObject? _hls;
  bool _loading = true;
  bool _muted = false;
  String? _error;
  bool _registered = false;

  @override
  void initState() {
    super.initState();
    _video = web.document.createElement('video') as web.HTMLVideoElement
      ..autoplay = widget.autoPlay
      ..controls = false
      ..muted = false
      ..playsInline = true
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.objectFit = 'contain'
      ..style.background = '#000';
    _start();
  }

  @override
  void dispose() {
    _loadTimer?.cancel();
    _readyTimer?.cancel();
    _hls?.callMethod('destroy'.toJS);
    try {
      _video.pause();
      _video.remove();
    } catch (_) {
      // 平台视图可能已随页面销毁。
    }
    super.dispose();
  }

  void _start() {
    if (widget.urls.isEmpty) {
      setState(() {
        _loading = false;
        _error = '没有可用的直播地址';
      });
      return;
    }
    _ensureView();
    _loadScript(widget.urls.first);
    _readyTimer?.cancel();
    _readyTimer = Timer.periodic(const Duration(milliseconds: 400), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_video.readyState >= 2) {
        timer.cancel();
        setState(() {
          _loading = false;
          _error = null;
        });
      }
    });
    _loadTimer?.cancel();
    _loadTimer = Timer(const Duration(seconds: 14), () {
      if (!mounted || _video.readyState >= 2) return;
      setState(() {
        _loading = false;
        _error = '直播线路加载超时，可尝试刷新或切换到其他直播间';
      });
    });
  }

  void _ensureView() {
    if (_registered) return;
    _registered = true;
    ui_web.platformViewRegistry.registerViewFactory(_viewId, (int viewId) {
      return _video;
    });
  }

  void _loadScript(String url) {
    if (_scriptExists()) {
      _attach(url);
      return;
    }
    // 构建时把 hls.js 放在 build/web/hls.min.js，避免国内网络拉不到 CDN。
    final script = web.HTMLScriptElement()
      ..src = 'hls.min.js'
      ..async = true;
    web.document.head?.append(script);
    var attempts = 0;
    Timer.periodic(const Duration(milliseconds: 250), (tick) {
      attempts += 1;
      if (_scriptExists()) {
        tick.cancel();
        _attach(url);
      } else if (attempts > 40) {
        tick.cancel();
        _attach(url, withoutHls: true);
      }
    });
  }

  bool _scriptExists() {
    try {
      return globalContext.hasProperty('Hls'.toJS).toDart;
    } catch (_) {
      return false;
    }
  }

  void _attach(String url, {bool withoutHls = false}) {
    try {
      if (!withoutHls && _scriptExists()) {
        final constructor = globalContext.getProperty<JSFunction?>('Hls'.toJS);
        final instance = constructor?.callAsConstructor<JSObject>();
        if (instance != null) {
          _hls?.callMethod('destroy'.toJS);
          _hls = instance;
          instance.callMethod('loadSource'.toJS, url.toJS);
          instance.callMethod('attachMedia'.toJS, _video);
          if (widget.autoPlay) _play();
          return;
        }
      }
    } catch (_) {
      // 继续走浏览器原生 HLS。
    }
    _video.src = url;
    if (widget.autoPlay) {
      _play();
    }
  }

  void _play() {
    try {
      _video.play().toDart.ignore();
    } catch (_) {
      setState(() => _error = '浏览器阻止了自动播放，请点击播放');
    }
  }

  void _toggleMute() {
    setState(() => _muted = !_muted);
    _video.volume = _muted ? 0 : 1;
  }

  void _retry() {
    _hls?.callMethod('destroy'.toJS);
    _hls = null;
    _video.removeAttribute('src');
    setState(() {
      _loading = true;
      _error = null;
    });
    _start();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppTheme.mediaSurface,
      child: Stack(
        fit: StackFit.expand,
        children: [
          HtmlElementView(viewType: _viewId),
          if (_loading)
            const IgnorePointer(
              child: Center(
                child: SizedBox(
                  width: 34,
                  height: 34,
                  child: CircularProgressIndicator(
                    color: AppTheme.onOverlayVariant,
                  ),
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
          Positioned(
            right: 12,
            bottom: 12,
            child: IconButton.filledTonal(
              onPressed: _toggleMute,
              style: IconButton.styleFrom(
                backgroundColor: AppTheme.overlaySurface,
                foregroundColor: AppTheme.onOverlay,
              ),
              tooltip: _muted ? '取消静音' : '静音',
              icon: Icon(
                _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
