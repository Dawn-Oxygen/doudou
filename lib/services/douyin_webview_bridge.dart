import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../app_routes.dart';
import 'mobile_page_bridge.dart';

/// 内置抖音 WebView 的桌面 Safari UA（与 WebKit 内核一致，避免伪造 UA 被风控拒绝）。
const String kWebViewDesktopSafariUA =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
    'AppleWebKit/605.1.15 (KHTML, like Gecko) '
    'Version/18.0 Safari/605.1.15';

const String _channelName = 'DoudouPageBridge';
const String _loginPageUrl = 'https://www.douyin.com/user/self';

/// 构造在页面主环境执行的异步任务脚本；结果通过 JS Channel 回传，兼容两端同步 evaluate 差异。
@visibleForTesting
String buildInAppPageTaskJs({
  required int requestId,
  required String targetUrl,
  required String method,
  required String body,
  required bool csrfDowngrade,
}) {
  final args = jsonEncode([requestId, targetUrl, method, body, csrfDowngrade]);
  final channelJs = jsonEncode(_channelName);
  return '''
(() => {
  const [reqId, targetUrl, method, body, csrfDowngrade] = $args;
  const post = (payload) => {
    try {
      window[$channelJs].postMessage(JSON.stringify({ id: reqId, data: payload }));
    } catch (_) {}
  };
  let finished = false;
  const finish = (value) => {
    if (finished) return;
    finished = true;
    clearTimeout(guardTimer);
    post(value);
  };
  const guardTimer = setTimeout(() => finish({ timeout: true, networkError: true }), 55000);
  (async () => {
    const sleep = (ms) => new Promise(r => setTimeout(r, ms));
    const startAt = Date.now();
    let readySince = 0;
    for (;;) {
      const status = (window.ucSecureConsumerSDK &&
        typeof window.ucSecureConsumerSDK.getStatus === 'function')
        ? window.ucSecureConsumerSDK.getStatus() : null;
      const hasModernSdk = typeof window.DTraitSDK !== 'undefined' &&
        (typeof window.securitySDK === 'object' || typeof window.ucSecureConsumerSDK === 'object');
      const sdkReady = !status || status.state === 'ready';
      const ready = location.hostname.endsWith('douyin.com') &&
        document.readyState === 'complete' &&
        typeof window.bdms === 'object' && hasModernSdk && sdkReady &&
        window.innerWidth > 0 && window.innerHeight > 0;
      if (ready) {
        if (!readySince) readySince = Date.now();
        if (Date.now() - readySince >= 500) break;
      } else {
        readySince = 0;
      }
      if (Date.now() - startAt >= 16000) {
        return { notReady: true, http: 0, text: '' };
      }
      await sleep(120);
    }

    if (!window.__doudouPointerSeen) {
      window.__doudouPointerSeen = true;
      try {
        document.dispatchEvent(new MouseEvent('mousemove', {
          clientX: Math.round(window.innerWidth / 2),
          clientY: Math.round(window.innerHeight / 2),
          bubbles: true,
        }));
      } catch (_) {}
      await sleep(300);
    }
    document.querySelectorAll('video,audio').forEach((m) => {
      m.muted = true;
      try { m.pause(); } catch (_) {}
    });

    const visible = (el) => {
      if (!el) return false;
      const r = el.getBoundingClientRect();
      const st = getComputedStyle(el);
      return r.width > 0 && r.height > 0 && st.visibility !== 'hidden' && st.display !== 'none';
    };
    const hasCaptcha = () => {
      if ([...document.querySelectorAll(
        '.captcha_verify_container, .vc-captcha-verify-container, #secsdk-captcha-drag-wrapper, iframe[src*="/verifycenter/captcha/v2"], #vc_captcha_wrapper'
      )].some(visible)) return true;
      return [...document.querySelectorAll(
        '#uc-second-verify *, .second-verify-mask, [class*="second_verify_mask"], .face_auth_mask, .vc-second-valid-container, .vc-second-valid-mask'
      )].some(visible);
    };
    if (hasCaptcha()) return { verify: true, http: 200, text: '' };

    const headers = { 'content-type': 'application/x-www-form-urlencoded; charset=UTF-8' };
    if (csrfDowngrade) headers['x-secsdk-csrf-token'] = 'DOWNGRADE';
    const init = { method, credentials: 'include', headers };
    if (method !== 'GET' && method !== 'HEAD') init.body = body;

    try {
      const fetchPromise = fetch(targetUrl, init).then(async (r) => {
        const text = await r.text();
        let code = null;
        try { code = JSON.parse(text).status_code; } catch (_) {}
        return {
          http: r.status,
          code,
          text,
          verify: false,
          passport: r.headers.get('x-tt-verify-passport-decision') || '',
          bdturing: r.headers.get('x-vc-bdturing-parameters') || '',
        };
      });
      const timeoutPromise = new Promise((resolve) => {
        setTimeout(() => resolve({ timeout: true, http: 0, text: '' }), 30000);
      });
      const out = await Promise.race([fetchPromise, timeoutPromise]);
      if (out.timeout || hasCaptcha()) {
        if (hasCaptcha() && !out.timeout) out.verify = true;
      }
      return out;
    } catch (e) {
      return { networkError: true, http: 0, text: String((e && e.message) || e), verify: false };
    }
  })().then(finish, (e) => finish({ networkError: true, http: 0, text: String(e) }));
  return true;
})()''';
}

/// 把两端 `runJavaScript` 经 Channel 回传的原始 JSON 文本解析为 Map。
@visibleForTesting
Map<String, dynamic> decodeChannelMessage(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is Map<String, dynamic>) return decoded;
  if (decoded is Map) {
    return decoded.map((key, value) => MapEntry('$key', value));
  }
  throw const FormatException('无效的页面桥消息');
}

/// App 内置隐藏 WKWebView / Android WebView 页面签名桥。
class InAppWebViewBridge implements DouyinMobilePageBridge {
  InAppWebViewBridge();

  static bool get isSupportedPlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  WebViewController? _controller;
  WebViewCookieManager? _cookieManager;
  Future<void>? _setupFuture;

  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  int _nextRequestId = 1;
  Future<void> _tail = Future<void>.value();

  bool _pageFinished = false;
  Completer<void>? _navigationCompleter;
  String? _lastLoadedUrl;
  String? _seededSession;
  bool _disposed = false;

  final ValueNotifier<bool> _hostInModal = ValueNotifier(false);

  @override
  void Function(Map<String, String> cookies)? onCookiesExported;

  @override
  bool get isSupported => isSupportedPlatform;

  @override
  ValueListenable<bool> get hostInModal => _hostInModal;

  WebViewController get _web {
    _controller ??= WebViewController();
    return _controller!;
  }

  WebViewCookieManager get _cookies {
    _cookieManager ??= WebViewCookieManager();
    return _cookieManager!;
  }

  @override
  Widget buildWebViewWidget() {
    return WebViewWidget(
      key: const ValueKey('in_app_douyin_webview'),
      controller: _web,
    );
  }

  Future<void> _ensureSetup() {
    return _setupFuture ??= () async {
      final web = _web;
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await web.setUserAgent(kWebViewDesktopSafariUA);
      }
      await web.setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            _pageFinished = false;
          },
          onPageFinished: (url) {
            _lastLoadedUrl = url;
            _pageFinished = true;
            final completer = _navigationCompleter;
            if (completer != null && !completer.isCompleted) {
              completer.complete();
            }
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == false) return;
            final completer = _navigationCompleter;
            if (completer != null && !completer.isCompleted) {
              completer.complete();
            }
          },
        ),
      );
      await web.addJavaScriptChannel(
        _channelName,
        onMessageReceived: (message) {
          try {
            final decoded = decodeChannelMessage(message.message);
            final id = int.tryParse('${decoded['id']}');
            final data = decoded['data'];
            if (id == null || data is! Map) return;
            final completer = _pending.remove(id);
            if (completer != null && !completer.isCompleted) {
              completer.complete(data.map((k, v) => MapEntry('$k', v)));
            }
          } catch (_) {
            // 非本桥消息忽略。
          }
        },
      );
    }();
  }

  Future<T> _serialize<T>(Future<T> Function() task) {
    final completer = Completer<void>();
    final previous = _tail;
    _tail = completer.future;
    return previous.catchError((_) {}).then((_) => task()).whenComplete(() {
      if (!completer.isCompleted) completer.complete();
    });
  }

  Future<Map<String, dynamic>> _runTask(
    String targetUrl,
    String method,
    String body, {
    required bool csrfDowngrade,
    Duration timeout = const Duration(seconds: 62),
  }) async {
    final id = _nextRequestId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    final js = buildInAppPageTaskJs(
      requestId: id,
      targetUrl: targetUrl,
      method: method,
      body: body,
      csrfDowngrade: csrfDowngrade,
    );
    try {
      await _web.runJavaScript(js);
      return await completer.future.timeout(timeout);
    } finally {
      _pending.remove(id);
    }
  }

  Future<Map<String, String>> _readWebCookieMap() async {
    final list = await _cookies.getCookies(
      domain: Uri.parse('https://www.douyin.com/'),
    );
    final map = <String, String>{};
    for (final cookie in list) {
      if (cookie.name.isNotEmpty && cookie.value.isNotEmpty) {
        map[cookie.name] = cookie.value;
      }
    }
    return map;
  }

  static bool _validCookie(String name, String value) {
    if (name.trim().isEmpty || value.isEmpty) return false;
    if (name.contains('=')) return false;
    return !RegExp(r'[\s;]').hasMatch(name) &&
        !RegExp(r'[\r\n;]').hasMatch(value);
  }

  Future<void> _seedCookies(Map<String, String> cookies) async {
    for (final entry in cookies.entries) {
      if (!_validCookie(entry.key, entry.value)) continue;
      try {
        await _cookies.setCookie(
          WebViewCookie(
            name: entry.key,
            value: entry.value,
            domain: '.douyin.com',
            path: '/',
          ),
        );
      } catch (_) {
        // 单个 Cookie 写入失败不阻塞其余项。
      }
    }
  }

  Future<void> _loadPage(String url, {bool force = false}) async {
    if (_disposed) return;
    if (!force && _pageFinished) return;
    final completer = Completer<void>();
    _navigationCompleter = completer;
    _pageFinished = false;
    try {
      await _web.loadRequest(Uri.parse(url));
      await completer.future.timeout(const Duration(seconds: 30));
    } on TimeoutException {
      // 部分页面主文档已完成但子资源拖住 load 事件，后续 JS 就绪检查兜底。
    } finally {
      if (identical(_navigationCompleter, completer)) {
        _navigationCompleter = null;
      }
    }
  }

  Future<void> _preparePageForWrite(Map<String, String> clientCookies) async {
    await _ensureSetup();
    final clientSession =
        clientCookies['sessionid'] ?? clientCookies['sessionid_ss'] ?? '';
    var webCookies = await _readWebCookieMap();
    var webSession =
        webCookies['sessionid'] ?? webCookies['sessionid_ss'] ?? '';

    var reloaded = false;
    if (clientSession.isNotEmpty && webSession != clientSession) {
      await _seedCookies(clientCookies);
      _seededSession = clientSession;
      webCookies = await _readWebCookieMap();
      webSession = webCookies['sessionid'] ?? webCookies['sessionid_ss'] ?? '';
      reloaded = true;
    } else if (clientSession.isNotEmpty && _seededSession != clientSession) {
      // 同一 session 之前已注入过则不重复覆盖，保留页面自己续期后的 Cookie。
      _seededSession = clientSession;
    }

    final last = _lastLoadedUrl ?? '';
    final onDouyinPage = last.contains('douyin.com/');
    if (reloaded || !onDouyinPage || !_pageFinished) {
      await _loadPage(_loginPageUrl, force: true);
    }
  }

  @override
  Future<Map<String, dynamic>> send({
    required String url,
    required String method,
    required bool write,
    String body = '',
    bool csrfDowngrade = false,
    String? verifyUrl,
    Map<String, String> cookies = const {},
  }) {
    return _serialize(() async {
      await _preparePageForWrite(cookies);
      try {
        final result = await _runTask(
          url,
          method,
          body,
          csrfDowngrade: csrfDowngrade,
        );
        if (result['timeout'] == true) {
          throw TimeoutException('内置抖音网页请求超时');
        }
        return result;
      } on TimeoutException {
        return {'http': 0, 'networkError': true, 'timeout': true};
      } on FormatException catch (error) {
        throw StateError('内置网页桥返回格式异常：${error.message}');
      }
    });
  }

  @override
  Future<bool> presentPage({
    String url = _loginPageUrl,
    Map<String, String>? cookies,
    String title = '抖音网页登录 / 验证',
  }) {
    return _serialize(() async {
      final navigator = appNavigatorKey.currentState;
      if (navigator == null || _disposed) return false;
      await _ensureSetup();

      if (cookies != null && cookies.isNotEmpty) {
        final webCookies = await _readWebCookieMap();
        final webSession =
            webCookies['sessionid'] ?? webCookies['sessionid_ss'] ?? '';
        final clientSession =
            cookies['sessionid'] ?? cookies['sessionid_ss'] ?? '';
        if (webSession.isEmpty && clientSession.isNotEmpty) {
          await _seedCookies(cookies);
          _seededSession = clientSession;
        }
      }

      _hostInModal.value = true;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      try {
        if (!navigator.mounted) return false;
        final routeFuture = navigator.push<bool>(
          MaterialPageRoute<bool>(
            builder: (_) => _InAppWebViewPage(controller: _web, title: title),
          ),
        );
        await _loadPage(url, force: true);
        final completed = await routeFuture;
        final exported = await _readWebCookieMap();
        _seededSession =
            exported['sessionid'] ?? exported['sessionid_ss'] ?? _seededSession;
        onCookiesExported?.call(exported);
        return completed ?? false;
      } finally {
        // 等弹出路由完全退场，避免退场动画与背景层同时挂载同一 WebViewController。
        await Future<void>.delayed(const Duration(milliseconds: 260));
        _hostInModal.value = false;
      }
    });
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('bridge disposed'));
      }
    }
    _pending.clear();
    _hostInModal.dispose();
  }
}

class _InAppWebViewPage extends StatelessWidget {
  const _InAppWebViewPage({required this.controller, required this.title});

  final WebViewController controller;
  final String title;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          IconButton(
            tooltip: '刷新页面',
            onPressed: () => controller.reload(),
            icon: const Icon(Icons.refresh_rounded),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('完成'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          Material(
            color: scheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.verified_user_outlined,
                    size: 18,
                    color: scheme.onSecondaryContainer,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '请在此页面内完成登录或滑块验证；完成后点击右上角「完成」，即可安全点赞、收藏与评论。',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: scheme.onSecondaryContainer),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(child: WebViewWidget(controller: controller)),
        ],
      ),
    );
  }
}
