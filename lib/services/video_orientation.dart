import 'package:flutter/services.dart';

/// 横屏看视频时的系统 UI 与屏幕方向控制。
///
/// 移动端锁定横向并进入沉浸式；桌面 / Web 不支持方向锁定时忽略异常，
/// 界面仍按窗口尺寸自适应。
Future<void> applyVideoLandscape(bool enabled) async {
  try {
    if (enabled) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
  } catch (_) {
    // Web 与桌面端可能不支持方向锁定，保持当前窗口即可。
  }
}

/// 是否为手机横屏这类「矮宽」视口。
///
/// 这种视口高度通常只有 360~430dp，纵向排布的叠加控件会挡住画面，
/// 需要切到紧凑布局（隐藏底部导航、缩短操作列、限制文案宽度）。
bool isCompactLandscape(Size size) =>
    size.width > size.height && size.height < 560;
