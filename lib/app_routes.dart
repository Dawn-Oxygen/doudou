import 'package:flutter/widgets.dart';

/// 全局 Navigator Key：供内置抖音 WebView 登录/验证页在任意业务页面之上弹出。
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// 全局页面路由观察器。
///
/// 首页与视频流页面通过它感知自身被新页面（作者主页、搜索、设置等）覆盖，
/// 覆盖期间暂停视频，返回后恢复播放。
final RouteObserver<PageRoute<dynamic>> appRouteObserver =
    RouteObserver<PageRoute<dynamic>>();
