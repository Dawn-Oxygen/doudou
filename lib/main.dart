import 'package:flutter/material.dart';

import 'app.dart';
import 'services/douyin_web_api.dart';
import 'services/douyin_webview_bridge.dart';
import 'state/app_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (InAppWebViewBridge.isSupportedPlatform) {
    DouyinWebApi.mobileBridgeFactory = InAppWebViewBridge.new;
  }
  final controller = AppController();
  await controller.init();
  if (InAppWebViewBridge.isSupportedPlatform) {
    // 提前创建并挂载隐藏 WebView 宿主，保证点赞时官方脚本已就绪。
    controller.inAppPageBridge;
  }
  runApp(DoudouApp(controller: controller));
}
