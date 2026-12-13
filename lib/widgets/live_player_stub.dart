import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 在不支持视频播放的平台上展示提示。
class LivePlayer extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return Center(
      child: Text(
        '当前平台不支持直播播放，请在浏览器中打开直播间。',
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: AppTheme.onOverlayVariant),
        textAlign: TextAlign.center,
      ),
    );
  }
}
