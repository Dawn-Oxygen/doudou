import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// App 内置抖音页面签名桥：在移动端的隐藏 WebView 里由抖音官方脚本签名并发起请求。
///
/// 接口与平台插件解耦，便于单元测试注入假实现，也避免 Web 端编译进插件代码。
abstract class DouyinMobilePageBridge {
  bool get isSupported;

  /// 当前 WebView 是否已移到弹出的登录/验证页面中展示（隐藏宿主层据此暂停挂载）。
  ValueListenable<bool> get hostInModal;

  /// 登录或验证弹窗关闭时，把 WebView 里的最新 Cookie 交回 App 持久化。
  void Function(Map<String, String> cookies)? onCookiesExported;

  Future<Map<String, dynamic>> send({
    required String url,
    required String method,
    required bool write,
    String body = '',
    bool csrfDowngrade = false,
    String? verifyUrl,
    Map<String, String> cookies = const {},
  });

  /// 在直播间房间页发言：`/webcast/room/chat/` 只接受 `live.douyin.com/{webRid}`
  /// 房间页脚本的同源签名，桥会临时导航到房间页、等页面脚本就绪后发一次请求，
  /// 结束后回到普通抖音页，保证后续写请求仍能在 www.douyin.com 签名。
  ///
  /// 返回结构与页面桥 `/__douyin/page/live_comment` 一致：
  /// 成功 `{ok: true, message: {id, nickname, content}}`，
  /// 失败 `{ok: false, code, message}`。
  Future<Map<String, dynamic>> sendLiveComment({
    required String webRid,
    required String roomId,
    required String content,
    Map<String, String> cookies = const {},
  });

  /// 给直播间点赞：同样需要房间页同源签名（`/webcast/room/like/`），
  /// 桥会临时导航到房间页、等页面脚本就绪后发一次请求并回到普通抖音页。
  ///
  /// 返回结构与 `/__douyin/page/live_like` 一致：
  /// 成功 `{ok: true}`，失败 `{ok: false, code, message}`。
  Future<Map<String, dynamic>> sendLiveLike({
    required String webRid,
    required String roomId,
    int count = 1,
    Map<String, String> cookies = const {},
  });

  /// 给主播送礼物：需要房间页同源签名（`/webcast/room/send_gift/`）。
  /// 涉及真实抖币消费，调用方必须先完成强确认。
  ///
  /// 返回结构与 `/__douyin/page/live_gift` 一致：
  /// 成功 `{ok: true}`，失败 `{ok: false, code, message}`。
  Future<Map<String, dynamic>> sendLiveGift({
    required String webRid,
    required String roomId,
    required String giftId,
    int giftCount = 1,
    Map<String, String> cookies = const {},
  });

  /// 弹出可见的内置抖音 WebView 供用户登录或完成滑块验证。
  /// 返回用户是否点了「完成」（而非直接关闭取消）。
  Future<bool> presentPage({
    String url = 'https://www.douyin.com/user/self',
    Map<String, String>? cookies,
    String title = '抖音网页登录 / 验证',
  });

  Widget buildWebViewWidget();

  void dispose();
}
