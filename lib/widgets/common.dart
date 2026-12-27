import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../services/avatar_cache.dart';
import '../theme/app_theme.dart';

/// 单独的应用图标：与各平台启动图标共用着色、圆角和单线 D 几何。
class AppIcon extends StatelessWidget {
  const AppIcon({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppLogo.backgroundColor,
        borderRadius: BorderRadius.circular(size * AppLogo.cornerRatio),
      ),
      child: CustomPaint(
        size: Size.square(size),
        painter: const MonogramD(color: AppLogo.foregroundColor),
      ),
    );
  }
}

class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.compact = false, this.light = false});

  /// 与系统应用图标一致的背景色与前景色。
  static const backgroundColor = Color(0xFFDAE2F9);
  static const foregroundColor = Color(0xFF405F90);

  /// 背景圆角占边长的比例，与各平台图标保持一致。
  static const cornerRatio = 0.225;

  final bool compact;
  final bool light;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final titleColor = light ? AppTheme.onOverlay : scheme.onSurface;
    final size = compact ? 34.0 : 40.0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIcon(size: size),
        if (!compact) ...[
          const SizedBox(width: 10),
          Text(
            '抖抖',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: titleColor,
              fontWeight: FontWeight.w500,
              letterSpacing: 1.2,
            ),
          ),
        ],
      ],
    );
  }
}

/// MD3 风格的单线 D 标志：统一笔画粗细、圆角端点。
///
/// 应用内标志和各平台静态图标必须共用这一套几何参数。
class MonogramD extends CustomPainter {
  const MonogramD({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    // 与静态图标一致：D 字向右做 1.5% 的视觉校正。
    canvas.translate(s * 0.015, 0);
    final h = s * 0.54;
    final t = h * 0.16;
    final r = h / 2;
    final x0 = s / 2 - (t + r) / 2;
    final xs = x0 + t;
    final cy = s / 2;
    final y0 = cy - r;
    final y1 = cy + r;
    final corner = math.min(t * 0.28, h * 0.05);

    // 用 evenOdd 填充挖空内孔，不依赖 Path.combine 布尔运算：
    // Web 渲染器上 difference 会失效，导致整个 D 变成实心。
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..moveTo(x0 + corner, y0)
      ..lineTo(xs, y0)
      ..arcToPoint(Offset(xs, y1), radius: Radius.circular(r))
      ..lineTo(x0 + corner, y1)
      ..arcToPoint(Offset(x0, y1 - corner), radius: Radius.circular(corner))
      ..lineTo(x0, y0 + corner)
      ..arcToPoint(Offset(x0 + corner, y0), radius: Radius.circular(corner))
      ..close()
      ..moveTo(xs, y0 + t)
      ..arcToPoint(Offset(xs, y1 - t), radius: Radius.circular(r - t))
      ..close();

    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant MonogramD oldDelegate) =>
      oldDelegate.color != color;
}

class NetworkAvatar extends StatefulWidget {
  const NetworkAvatar({super.key, required this.url, this.size = 44});

  final String url;
  final double size;

  @override
  State<NetworkAvatar> createState() => _NetworkAvatarState();
}

class _NetworkAvatarState extends State<NetworkAvatar> {
  static const _maxAttempts = 3;
  int _attempt = 0;
  bool _retryScheduled = false;

  @override
  void didUpdateWidget(covariant NetworkAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _attempt = 0;
      _retryScheduled = false;
    }
  }

  /// 失败后换一个带重试参数的地址，绕过失败的缓存条目再试。
  String get _imageUrl {
    if (_attempt == 0) return widget.url;
    final uri = Uri.tryParse(widget.url);
    if (uri == null) return widget.url;
    return uri
        .replace(
          queryParameters: {...uri.queryParameters, 'retry': '$_attempt'},
        )
        .toString();
  }

  void _scheduleRetry() {
    if (_retryScheduled || _attempt >= _maxAttempts - 1) return;
    _retryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _retryScheduled = false;
      setState(() => _attempt += 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fallback = Center(
      child: Icon(
        Icons.person_rounded,
        size: widget.size * .6,
        color: colors.onSurfaceVariant,
      ),
    );
    return ClipOval(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: ColoredBox(
          color: colors.surfaceContainerHighest,
          child: widget.url.isEmpty
              ? fallback
              : CachedNetworkImage(
                  key: ValueKey('${widget.url}#$_attempt'),
                  imageUrl: _imageUrl,
                  cacheManager: AvatarCache.instance,
                  cacheKey: AvatarCache.keyFor(widget.url, attempt: _attempt),
                  fit: BoxFit.cover,
                  fadeInDuration: const Duration(milliseconds: 180),
                  // 原生端起 Referer 规避 CDN 热链校验；Web 端由浏览器直接加载。
                  httpHeaders: kIsWeb
                      ? null
                      : const {'Referer': 'https://www.douyin.com/'},
                  placeholder: (_, _) => const SizedBox.shrink(),
                  errorWidget: (_, _, _) {
                    _scheduleRetry();
                    return fallback;
                  },
                ),
        ),
      ),
    );
  }
}

class PostCover extends StatelessWidget {
  const PostCover({super.key, required this.url, this.fit = BoxFit.cover});

  final String url;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (url.isEmpty) {
      return ColoredBox(
        color: colors.surfaceContainerHighest,
        child: Center(
          child: Icon(
            Icons.play_circle_outline,
            color: colors.onSurfaceVariant,
            size: 42,
          ),
        ),
      );
    }
    return CachedNetworkImage(
      imageUrl: url,
      fit: fit,
      placeholder: (_, _) => Container(
        color: colors.surfaceContainerHighest,
        child: Center(
          child: SizedBox(
            width: 26,
            height: 26,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      ),
      errorWidget: (_, _, _) => Container(
        color: colors.surfaceContainerHighest,
        child: Center(
          child: Icon(
            Icons.broken_image_outlined,
            color: colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

void showAppSnackBar(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
