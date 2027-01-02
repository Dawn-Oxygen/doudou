import 'package:doudou/services/douyin_web_api.dart';
import 'package:doudou/services/mobile_page_bridge.dart';
import 'package:doudou/state/app_controller.dart';
import 'package:doudou/widgets/login_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LoginFakeBridge implements DouyinMobilePageBridge {
  int presentCalls = 0;
  bool presentResult = true;
  bool exportSessionOnPresent = false;

  @override
  bool get isSupported => true;

  @override
  final ValueNotifier<bool> hostInModal = ValueNotifier(false);

  @override
  void Function(Map<String, String> cookies)? onCookiesExported;

  @override
  Future<Map<String, dynamic>> send({
    required String url,
    required String method,
    required bool write,
    String body = '',
    bool csrfDowngrade = false,
    String? verifyUrl,
    Map<String, String> cookies = const {},
  }) async => const {'http': 200, 'text': '{}'};

  @override
  Future<Map<String, dynamic>> sendLiveComment({
    required String webRid,
    required String roomId,
    required String content,
    Map<String, String> cookies = const {},
  }) async => const {'ok': true};

  @override
  Future<Map<String, dynamic>> sendLiveLike({
    required String webRid,
    required String roomId,
    int count = 1,
    Map<String, String> cookies = const {},
  }) async => const {'ok': true};

  @override
  Future<Map<String, dynamic>> sendLiveGift({
    required String webRid,
    required String roomId,
    required String giftId,
    int giftCount = 1,
    Map<String, String> cookies = const {},
  }) async => const {'ok': true};

  @override
  Future<bool> presentPage({
    String url = 'https://www.douyin.com/user/self',
    Map<String, String>? cookies,
    String title = '抖音网页登录 / 验证',
  }) async {
    presentCalls++;
    if (exportSessionOnPresent) {
      onCookiesExported?.call({
        'sessionid': 'webview-session',
        'ttwid': 'webview-ttwid',
      });
    }
    return presentResult;
  }

  @override
  Widget buildWebViewWidget() => const SizedBox.shrink();

  @override
  void dispose() => hostInModal.dispose();
}

Future<AppController> _controller({_LoginFakeBridge? bridge}) async {
  SharedPreferences.setMockInitialValues({});
  final api = DouyinWebApi(
    client: MockClient((_) async => http.Response('{}', 404)),
  );
  if (bridge != null) api.mobilePageBridge = bridge;
  final controller = AppController(api: api);
  addTearDown(controller.dispose);
  await controller.init();
  return controller;
}

Future<void> _openSheet(WidgetTester tester, AppController controller) async {
  await tester.pumpWidget(
    AppScope(
      controller: controller,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                key: const ValueKey('open_login_sheet'),
                onPressed: () => showLoginSheet(context),
                child: const Text('打开登录'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('open_login_sheet')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('手机端抖音窗口页改为打开 App 内置网页并同步登录态', (tester) async {
    final bridge = _LoginFakeBridge()
      ..presentResult = true
      ..exportSessionOnPresent = true;
    final controller = await _controller(bridge: bridge);
    await _openSheet(tester, controller);

    await tester.tap(find.text('抖音窗口'));
    await tester.pumpAndSettle();

    expect(find.text('App 内置抖音网页（推荐）'), findsOneWidget);
    expect(find.text('1. 打开内置抖音网页扫码登录'), findsOneWidget);
    expect(find.text('2. 同步窗口登录态'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('login_window_open')));
    await tester.pumpAndSettle();

    expect(bridge.presentCalls, 1);
    expect(controller.hasCookie, isTrue);
    expect(find.text('内置抖音网页登录态已同步保存'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('手机端关闭内置网页但未登录时保留登录弹窗并提示', (tester) async {
    final bridge = _LoginFakeBridge()..presentResult = false;
    final controller = await _controller(bridge: bridge);
    await _openSheet(tester, controller);

    await tester.tap(find.text('抖音窗口'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('login_window_open')));
    await tester.pumpAndSettle();

    expect(bridge.presentCalls, 1);
    expect(controller.hasCookie, isFalse);
    expect(find.text('已关闭内置抖音网页窗口。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有内置网页桥时保留桌面抖音窗口说明', (tester) async {
    final controller = await _controller();
    await _openSheet(tester, controller);

    await tester.tap(find.text('抖音窗口'));
    await tester.pumpAndSettle();

    expect(find.text('抖音官方窗口（最防风控）'), findsOneWidget);
    expect(find.text('1. 打开抖音窗口扫码'), findsOneWidget);
    expect(find.text('2. 同步窗口登录态'), findsOneWidget);
    expect(find.text('App 内置抖音网页（推荐）'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
