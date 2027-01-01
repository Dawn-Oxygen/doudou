import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'app_routes.dart';
import 'models/app_preferences.dart';
import 'screens/home_screen.dart';
import 'screens/live_screen.dart';
import 'screens/messages_screen.dart';
import 'screens/profile_screen.dart';
import 'services/video_orientation.dart';
import 'state/app_controller.dart';
import 'theme/app_theme.dart';
import 'widgets/common.dart';

class DoudouApp extends StatelessWidget {
  const DoudouApp({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      controller: controller,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          controller.themeModeNotifier,
          controller.preferencesNotifier,
          controller.dynamicSeedNotifier,
        ]),
        builder: (context, _) => MaterialApp(
          title: '抖抖',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(seedColor: controller.themeSeedColor),
          darkTheme: AppTheme.dark(seedColor: controller.themeSeedColor),
          themeMode: controller.themeMode,
          navigatorKey: appNavigatorKey,
          navigatorObservers: [appRouteObserver],
          scrollBehavior: const _DesktopDragScrollBehavior(),
          builder: (context, child) {
            final content = MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: _PreferenceTextScaler(
                  MediaQuery.textScalerOf(context),
                  controller.preferences.textScale,
                ),
              ),
              child: child ?? const SizedBox.shrink(),
            );
            final bridge = controller.inAppPageBridge;
            if (bridge == null || !bridge.isSupported) return content;
            return ListenableBuilder(
              listenable: bridge.hostInModal,
              builder: (context, _) => Stack(
                children: [
                  // 常驻挂在窗口里避免 WebView 定时器休眠，尺寸非零且几乎透明；
                  // 弹窗展示登录/验证时临时从背景层撤下。
                  if (!bridge.hostInModal.value)
                    Positioned(
                      left: 0,
                      bottom: 0,
                      width: defaultTargetPlatform == TargetPlatform.iOS
                          ? 1280
                          : 360,
                      height: defaultTargetPlatform == TargetPlatform.iOS
                          ? 800
                          : 640,
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: 0.01,
                          child: bridge.buildWebViewWidget(),
                        ),
                      ),
                    ),
                  content,
                ],
              ),
            );
          },
          home: const DoudouHomeShell(),
        ),
      ),
    );
  }
}

class _PreferenceTextScaler extends TextScaler {
  const _PreferenceTextScaler(this.systemScaler, this.multiplier);

  final TextScaler systemScaler;
  final double multiplier;

  @override
  double scale(double fontSize) => systemScaler.scale(fontSize) * multiplier;

  @override
  double get textScaleFactor => scale(14) / 14;
}

/// 桌面端默认只响应触摸拖动，允许鼠标与触控板拖动滚动。
class _DesktopDragScrollBehavior extends MaterialScrollBehavior {
  const _DesktopDragScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };
}

class DoudouHomeShell extends StatelessWidget {
  const DoudouHomeShell({super.key});

  static const _titles = ['首页', '直播', '消息', '我的'];

  static const _icons = <(IconData, IconData)>[
    (Icons.home_outlined, Icons.home_rounded),
    (Icons.live_tv_outlined, Icons.live_tv_rounded),
    (Icons.chat_bubble_outline_rounded, Icons.chat_bubble_rounded),
    (Icons.person_outline_rounded, Icons.person_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final index = controller.navigationIndex;
    final isHome = index == 0;
    final feedLayout = controller.preferences.homeLayout == HomeLayout.feed;
    final immersive =
        isHome && controller.preferences.immersiveMode && feedLayout;
    final body = IndexedStack(
      index: index,
      children: const [HomeScreen(), MessagesScreen(), ProfileScreen()],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        // 首页横屏看视频：沉浸模式或横屏视口都收起导航，把画面完整让给视频。
        final hideNavigation =
            immersive ||
            (isHome &&
                (controller.videoLandscape ||
                    (feedLayout && isCompactLandscape(constraints.biggest))));
        if (!wide) {
          return Scaffold(
            backgroundColor: isHome ? AppTheme.mediaSurface : null,
            body: body,
            bottomNavigationBar: hideNavigation
                ? null
                : _BottomNavigation(index: index),
          );
        }
        final extended = constraints.maxWidth >= 1240;
        return Scaffold(
          backgroundColor: isHome ? AppTheme.mediaSurface : null,
          body: Row(
            children: [
              if (!hideNavigation)
                SafeArea(
                  right: false,
                  child: NavigationRail(
                    extended: extended,
                    selectedIndex: _railIndex(index),
                    labelType: extended
                        ? NavigationRailLabelType.none
                        : NavigationRailLabelType.all,
                    onDestinationSelected: (destination) {
                      if (destination == 1) {
                        showLiveScreen(context);
                        return;
                      }
                      controller.setNavigationIndex(
                        _indexFromRail(destination),
                      );
                    },
                    leading: Padding(
                      padding: const EdgeInsets.only(bottom: 12, top: 8),
                      child: extended
                          ? const AppRailLogo()
                          : const SizedBox(height: 8),
                    ),
                    destinations: [
                      for (var i = 0; i < _titles.length; i++)
                        NavigationRailDestination(
                          icon: _railIcon(i, controller.unreadTotal),
                          selectedIcon: _railIcon(
                            i,
                            controller.unreadTotal,
                            selected: true,
                          ),
                          label: Text(_titles[i]),
                        ),
                    ],
                  ),
                ),
              if (!hideNavigation)
                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              Expanded(child: body),
            ],
          ),
        );
      },
    );
  }

  Widget _railIcon(int destination, int unread, {bool selected = false}) {
    final icon = Icon(
      selected ? _icons[destination].$2 : _icons[destination].$1,
    );
    if (destination != 2 || unread <= 0) return icon;
    return Badge.count(count: unread, child: icon);
  }

  int _railIndex(int index) => switch (index) {
    0 => 0,
    1 => 2,
    2 => 3,
    _ => 0,
  };

  int _indexFromRail(int destination) => switch (destination) {
    0 => 0,
    2 => 1,
    3 => 2,
    _ => 0,
  };
}

class AppRailLogo extends StatelessWidget {
  const AppRailLogo({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppLogo();
  }
}

class _BottomNavigation extends StatelessWidget {
  const _BottomNavigation({required this.index});

  final int index;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final isHome = index == 0;
    // 只有首页全屏视频流是深色底；双栏瀑布流跟随当前主题的浅色表面。
    final darkHome =
        isHome && controller.preferences.homeLayout == HomeLayout.feed;
    final theme = darkHome
        ? AppTheme.dark(seedColor: controller.themeSeedColor)
        : Theme.of(context);
    return Theme(
      data: theme.copyWith(
        navigationBarTheme: theme.navigationBarTheme.copyWith(
          height: 80,
          backgroundColor: darkHome
              ? AppTheme.darkSurface
              : theme.colorScheme.surfaceContainer,
          surfaceTintColor: AppTheme.transparent,
          elevation: 0,
        ),
      ),
      child: NavigationBar(
        selectedIndex: switch (index) {
          0 => 0,
          1 => 1,
          _ => 2,
        },
        onDestinationSelected: (destination) {
          controller.setNavigationIndex(switch (destination) {
            0 => 0,
            1 => 1,
            _ => 2,
          });
        },
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: '首页',
          ),
          NavigationDestination(
            icon: Badge.count(
              count: controller.unreadTotal,
              isLabelVisible: controller.unreadTotal > 0,
              child: const Icon(Icons.chat_bubble_outline_rounded),
            ),
            selectedIcon: Badge.count(
              count: controller.unreadTotal,
              isLabelVisible: controller.unreadTotal > 0,
              child: const Icon(Icons.chat_bubble_rounded),
            ),
            label: '消息',
          ),
          const NavigationDestination(
            icon: Icon(Icons.person_outline_rounded),
            selectedIcon: Icon(Icons.person_rounded),
            label: '我的',
          ),
        ],
      ),
    );
  }
}
