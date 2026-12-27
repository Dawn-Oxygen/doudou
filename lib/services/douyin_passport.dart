import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import 'douyin_dtrait.dart';
import 'douyin_signature.dart';
import 'douyin_web_api.dart';

/// 扫码登录二维码。
class PassportQr {
  const PassportQr({
    required this.token,
    required this.imageBytes,
    this.expireAt = 0,
  });

  final String token;
  final Uint8List imageBytes;
  final int expireAt;
}

enum PassportQrState { waiting, scanned, confirmed, expired }

/// 一次扫码状态轮询的结果。
class PassportPoll {
  const PassportPoll({
    required this.state,
    this.message = '',
    this.redirectUrl = '',
    this.qr,
  });

  final PassportQrState state;
  final String message;
  final String redirectUrl;
  final PassportQr? qr;

  bool get isDone => state == PassportQrState.confirmed;
}

/// 抖音网页扫码登录。
///
/// 参数与签名口径移植自 Amor5207/douyin-tv 的 passport 流程；
/// 二维码由 passport 接口下发，确认后沿 redirect 链收集 Cookie。
class DouyinPassport {
  DouyinPassport(this._web, {http.Client? client})
    : _client = client ?? http.Client();

  final DouyinWebApi _web;
  final http.Client _client;
  final DouyinSigner _signer = DouyinSigner();
  final Map<String, String> _cookies = {};
  final Random _random = Random.secure();

  static const _host = 'https://www.douyin.com';
  static const _appKey = '163e7ce78d58971a41f5b969996d85c2';
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const _sdkInfoTemplate =
      '{"hardwareConcurrency":12,"webdriver":false,"chromedriver":false,'
      '"shelldriver":false,"plugins":5,"innerHeight":770,"innerWidth":1272,'
      '"outerHeight":0,"outerWidth":0,"webgl":{"vendor":"Google Inc. (Microsoft)",'
      '"renderer":"ANGLE (Microsoft, Microsoft Basic Render Driver (0x0000008C) '
      'Direct3D11 vs_5_0 ps_5_0, D3D11)"},"automation":{"s":"00000000",'
      '"c":"0001","p":"0000000","s1":"00000000","c1":"0000","p1":"0"},'
      '"performance":{"timeOrigin":1794654461688.7,"usedJSHeapSize":149136654,'
      '"navigationTiming":{"decodedBodySize":919703,"entryType":"navigation",'
      '"initiatorType":"navigation","name":"https://www.douyin.com/",'
      '"renderBlockingStatus":"non-blocking","serverTiming":'
      '"cdn-cache,edge,origin,inner,tt_agw","guleStart":843.5,"guleDuration":12.5}},'
      '"browser":{"t":"2859744564971","bit_protocol":"false","bit_helper":false}}';

  String _traceId = '';
  String _verifyPortrait = '';
  String? _dtrait;
  String _verifyFp = '';

  String get _origin => _web.passportOrigin;

  /// 创建二维码并返回可展示的图片字节。
  Future<PassportQr> createQr() async {
    await _web.warmUp();
    _cookies
      ..clear()
      ..addAll(_parseCookie(_web.sessionCookie));
    // 登录前先登记本次登录使用的 P-256 公钥 Cookie，服务端据此签发票据。
    _cookies.addAll(_web.ticketGuard.prepareLogin());
    _traceId = _hex(4);
    _verifyPortrait = '${_uuid()}.login';
    _verifyFp = _generateVerifyFp();
    _dtrait = DouyinDtrait.build();
    try {
      await _prepareStrategy();
    } catch (_) {
      // 策略接口只是预热，失败不阻塞二维码获取。
    }
    final params = _base(step: _Step.qr);
    final query = _signedQuery(params, const {});
    final response = await _request(
      'GET',
      '/passport/web/get_qrcode/?$query',
      headers: _passportHeaders('/passport/web/get_qrcode/', post: false),
    );
    _absorb(response);
    final data = _dataOf(response);
    final token = '${data['token'] ?? ''}';
    final image = '${data['qrcode'] ?? ''}';
    if (token.isEmpty || image.isEmpty) {
      final description = '${data['description'] ?? ''}';
      final errorCode = data['error_code'] ?? '';
      throw DouyinApiException(
        'QR_FAILED',
        description.isNotEmpty
            ? description
            : '二维码获取失败${'$errorCode'.isEmpty ? '' : '（错误码 $errorCode）'}',
      );
    }
    Uint8List bytes;
    try {
      bytes = base64Decode(image.replaceAll(RegExp(r'\s+'), ''));
    } on FormatException {
      throw const DouyinApiException('QR_FAILED', '二维码图片解析失败，请重试');
    }
    return PassportQr(
      token: token,
      imageBytes: bytes,
      expireAt: _intOf(data['expire_time']),
    );
  }

  /// 轮询扫码状态。
  Future<PassportPoll> check(String token) async {
    final params = _base(step: _Step.status);
    final body = <String, String>{
      'need_logo': 'false',
      'is_frontier': 'false',
      'token': token,
      'is_new_login': '1',
      'next': _host,
      'need_short_url': 'true',
    };
    final query = _signedQuery(params, body);
    final form = body.entries
        .map((entry) => '${_enc(entry.key)}=${_enc(entry.value)}')
        .join('&');
    final response = await _request(
      'POST',
      '/passport/web/check_qrconnect/?$query',
      body: form,
      headers: _passportHeaders('/passport/web/check_qrconnect/', post: true),
    );
    _absorb(response);
    final location = response.headers['location'] ?? '';
    if (location.isNotEmpty) {
      return PassportPoll(
        state: PassportQrState.confirmed,
        redirectUrl: location,
      );
    }
    final data = _dataOf(response);
    final status = '${data['status'] ?? data['status_code'] ?? ''}';
    final redirect = _firstUrl(data);
    if (redirect.isNotEmpty) {
      return PassportPoll(
        state: PassportQrState.confirmed,
        redirectUrl: redirect,
      );
    }
    if (status == '2' || status == 'scanned' || status == 'scan') {
      return const PassportPoll(
        state: PassportQrState.scanned,
        message: '已扫码，请在手机上确认登录',
      );
    }
    if (status == '3' || status == 'confirmed' || status == 'confirm') {
      return const PassportPoll(
        state: PassportQrState.confirmed,
        message: '登录成功，正在同步账号…',
      );
    }
    if (status == '4' ||
        status == '5' ||
        status == 'expired' ||
        status == 'refused') {
      return const PassportPoll(
        state: PassportQrState.expired,
        message: '二维码已过期，请刷新',
      );
    }
    final qrToken = '${data['token'] ?? ''}';
    final qrImage = '${data['qrcode'] ?? ''}';
    if (qrToken.isNotEmpty && qrImage.isNotEmpty) {
      try {
        return PassportPoll(
          state: PassportQrState.expired,
          message: '二维码已过期，已自动刷新',
          qr: PassportQr(
            token: qrToken,
            imageBytes: base64Decode(qrImage.replaceAll(RegExp(r'\s+'), '')),
            expireAt: _intOf(data['expire_time']),
          ),
        );
      } on FormatException {
        // 继续按等待处理。
      }
    }
    return PassportPoll(
      state: PassportQrState.waiting,
      message: '${data['description'] ?? '等待扫码…'}',
    );
  }

  /// 沿登录 redirect 链收集 Cookie，返回可保存的 Cookie 字符串。
  Future<String> complete(String redirectUrl) async {
    var current = redirectUrl.isEmpty ? '$_origin/' : redirectUrl;
    if (current.startsWith('/')) current = '$_origin$current';
    for (var hop = 0; hop < 6; hop++) {
      final uri = Uri.tryParse(current);
      if (uri == null || !uri.hasScheme) break;
      final response = await _request(
        'GET',
        uri.toString().startsWith(_origin)
            ? uri.toString().substring(_origin.length)
            : uri.toString(),
        headers: {
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Referer': '$_host/',
        },
      );
      _absorb(response);
      final location = response.headers['location'] ?? '';
      if (response.statusCode >= 300 &&
          response.statusCode < 400 &&
          location.isNotEmpty) {
        current = uri.resolve(location).toString();
        continue;
      }
      break;
    }
    if (!_cookies.containsKey('sessionid')) {
      // 新会话的 ttwid / msToken 通常在首页跳转后才落下来。
      try {
        final home = await _request(
          'GET',
          '/',
          headers: {
            'Accept': 'text/html,application/xhtml+xml',
            'Referer': '$_host/',
          },
        );
        _absorb(home);
      } catch (_) {
        // 首页补齐失败时仍以 redirect 链拿到的 Cookie 为准。
      }
    }
    if (!_cookies.containsKey('sessionid')) {
      throw const DouyinApiException(
        'LOGIN_FAILED',
        '扫码已确认，但没有获取到登录 Cookie，请重试或改用粘贴 Cookie',
      );
    }
    // 登录成功后把服务端票据与 sessionid 指纹绑定，后续接口请求才能签名。
    _web.ticketGuard.bindSession(_cookieHeader);
    return _cookies.entries
        .where((entry) => entry.value.isNotEmpty)
        .map((entry) => '${entry.key}=${entry.value}')
        .join('; ');
  }

  Future<void> _prepareStrategy() async {
    final params = _base(step: _Step.strategy);
    final query = _signedQuery(params, const {});
    await _request(
      'GET',
      '/passport/general/login_guiding_strategy/?$query',
      headers: _passportHeaders(
        '/passport/general/login_guiding_strategy/',
        post: false,
        includePortrait: false,
      ),
    );
  }

  Future<http.Response> _request(
    String method,
    String path, {
    String? body,
    Map<String, String> headers = const {},
  }) async {
    final target = _proxyPath(path.startsWith('http') ? path : '$_origin$path');
    final request = http.Request(method, Uri.parse(target))
      ..followRedirects = false
      ..headers.addAll(headers);
    if (method == 'POST') {
      request.headers['Content-Type'] = 'application/x-www-form-urlencoded';
      request.body = body ?? '';
    }
    final cookie = _cookieHeader;
    if (cookie.isNotEmpty) {
      request.headers[kIsWeb ? 'x-douyin-cookie' : 'Cookie'] = cookie;
    }
    try {
      final streamed = await _client
          .send(request)
          .timeout(const Duration(seconds: 20));
      return await http.Response.fromStream(streamed);
    } catch (error) {
      throw DouyinApiException('NETWORK', '登录接口连接失败：$error');
    }
  }

  Map<String, String> _passportHeaders(
    String path, {
    required bool post,
    bool includePortrait = true,
  }) {
    final dtrait = _dtrait;
    final csrf = _cookies['passport_csrf_token'] ?? '';
    return {
      'Accept': 'application/json, text/javascript',
      'Accept-Language': 'zh-CN,zh;q=0.9',
      'Accept-Encoding': 'identity',
      'Origin': _host,
      'Referer': '$_host/',
      'User-Agent': _userAgent,
      'web-sdk-version': '1',
      'x-tt-passport-aid-sign': _aidSign(path),
      'x-tt-passport-trace-id': _traceId,
      if (includePortrait) 'x-tt-passport-verify-portrait': _verifyPortrait,
      'x-tt-session-dtrait': ?dtrait,
      if (csrf.isNotEmpty) 'x-tt-passport-csrf-token': csrf,
      if (post) 'x-secsdk-csrf-token': 'DOWNGRADE',
    };
  }

  Map<String, String> _base({required _Step step}) {
    final params = <String, String>{
      'passport_jssdk_version': '3.4.13',
      'passport_jssdk_type': 'normal',
      'is_from_ttaccountsdk': '1',
      'aid': '6383',
      'language': 'zh',
      'account_app_language': 'zh-CN',
      'ts': _dayTs(),
    };
    if (step == _Step.qr) {
      params.addAll({
        'next': _host,
        'need_short_url': 'true',
        'need_logo': 'false',
        'is_new_login': '1',
      });
    }
    if (step != _Step.strategy) {
      params.addAll({
        'is_from_iesaccountsaas': '1',
        'p_ui': '2.4.15',
        'p_ca': '4.0.26',
        'p_ca_real': '1.0.0.1013',
        'fp': _verifyFp,
        'verifyFp': _verifyFp,
      });
    }
    final pTs = DateTime.now().millisecondsSinceEpoch.toString();
    params.addAll({
      'account_sdk_source': 'web',
      'account_sdk_source_info': _x5(_accountSdkInfo()),
      'p_js_v': '3.4.13',
      'p_js_t': 'pro',
      'p_zt': '3.3.34-beta.10',
      'p_ver': '1.1.4-beta.5',
      'p_ver_real': '0',
      'request_host': 'https%3A%2F%2Fwww.douyin.com',
      'p_bd': '1.0.1.19-fix.01',
      'p_ts': pTs,
      'p_no': _pNo(pTs, '4.0.26'),
      'biz_trace_id': _traceId,
      'device_platform': 'web_app',
    });
    return params;
  }

  String _signedQuery(Map<String, String> params, Map<String, String> body) {
    final keys = params.keys.toList()..sort();
    final first = keys.take(10).toList();
    final raw = StringBuffer();
    for (final key in first) {
      if (raw.isNotEmpty) raw.write('&');
      raw
        ..write(key)
        ..write('=')
        ..write(params[key]);
    }
    final bodyKeys = body.keys.toList()..sort();
    raw
      ..write('&')
      ..write(bodyKeys.map((key) => '$key=${body[key]}').join('&'))
      ..write('&app_key=')
      ..write(_appKey);
    params['sign'] = crypto.sha256
        .convert(utf8.encode(raw.toString()))
        .toString();
    params['qs'] = _x5(first.join(','));
    final rawQuery = params.entries
        .map((entry) => '${_enc(entry.key)}=${_enc(entry.value)}')
        .join('&');
    final form = body.entries
        .map((entry) => '${_enc(entry.key)}=${_enc(entry.value)}')
        .join('&');
    final bogus = _signer.signForm(rawQuery, form, _userAgent);
    return '$rawQuery&a_bogus=${_enc(bogus)}';
  }

  void _absorb(http.Response response) {
    final custom = response.headers['x-douyin-cookies'];
    if (custom != null && custom.isNotEmpty) {
      try {
        final decoded = jsonDecode(utf8.decode(base64Decode(custom)));
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final name = '${entry.key}';
            final value = '${entry.value}';
            if (name.isEmpty || value.isEmpty) continue;
            _cookies[name] = value;
          }
        }
      } on FormatException {
        // 忽略无法解析的代理 Cookie 回执。
      }
    }
    final raw = response.headers['set-cookie'];
    if (raw != null && raw.isNotEmpty) {
      final pattern = RegExp(r'(?:^|,\s*)([A-Za-z0-9_\-]+)=([^;,\s]*)');
      const attributes = {
        'path',
        'domain',
        'expires',
        'max-age',
        'samesite',
        'secure',
        'httponly',
        'version',
        'comment',
      };
      for (final match in pattern.allMatches(raw)) {
        final name = match.group(1) ?? '';
        final value = match.group(2) ?? '';
        if (name.isEmpty || attributes.contains(name.toLowerCase())) continue;
        if (value.isEmpty || value == 'deleted') {
          _cookies.remove(name);
        } else {
          _cookies[name] = Uri.decodeComponent(value);
        }
      }
    }
    // 票据可能在响应头里，也可能随 Set-Cookie 下发；扫码阶段两者都捕获。
    _web.ticketGuard.capture(response.headers, _cookies, allowCookie: true);
  }

  /// Web 端把抖音域名映射回同源代理路径，避免浏览器跨域。
  String _proxyPath(String url) {
    if (!kIsWeb || !_web.usesSameOriginProxy) return url;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return url;
    if (uri.host == 'douyin.com' || uri.host.endsWith('.douyin.com')) {
      return '$_origin${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';
    }
    return url;
  }

  String get _cookieHeader => _cookies.entries
      .where((entry) => entry.value.isNotEmpty)
      .map((entry) => '${entry.key}=${entry.value}')
      .join('; ');

  Map<String, dynamic> _dataOf(http.Response response) {
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      return const {};
    }
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) return const {};
      final data = decoded['data'];
      if (data is Map<String, dynamic>) {
        return {...decoded, ...data};
      }
      return decoded;
    } on FormatException {
      return const {};
    }
  }

  String _firstUrl(Map<String, dynamic> data) {
    for (final key in const ['redirect_url', 'redirect_uri', 'login_url']) {
      final value = '${data[key] ?? ''}';
      if (value.startsWith('//')) return 'https:$value';
      if (value.startsWith('https://') || value.startsWith('/')) return value;
    }
    return '';
  }

  static Map<String, String> _parseCookie(String raw) {
    final result = <String, String>{};
    for (final part in raw.split(';')) {
      final index = part.indexOf('=');
      if (index <= 0) continue;
      final key = part.substring(0, index).trim();
      final value = part.substring(index + 1).trim();
      if (key.isEmpty || value.isEmpty) continue;
      result[key] = value;
    }
    return result;
  }

  String _generateVerifyFp() {
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    String segment(int length) => List.generate(
      length,
      (_) => chars[_random.nextInt(chars.length)],
    ).join();
    return 'verify_${segment(8)}_${segment(8)}_${segment(4)}_${segment(4)}_${segment(11)}';
  }

  String _accountSdkInfo() {
    final origin = (DateTime.now().millisecondsSinceEpoch - 1250.3)
        .toStringAsFixed(1);
    return _sdkInfoTemplate.replaceFirst(
      RegExp(r'"timeOrigin":[0-9.]+'),
      '"timeOrigin":$origin',
    );
  }

  static String _pNo(String pTs, String pCa) {
    final raw =
        'p_bd=1.0.1.19-fix.01&p_ca=$pCa&p_ts=$pTs&p_ver=1.1.4-beta.5'
        '&p_zt=3.3.34-beta.10&passport_jssdk_version=3.4.13';
    return crypto.sha256.convert(utf8.encode(raw)).toString();
  }

  static String _dayTs() {
    final now = DateTime.now().toUtc();
    final noon = DateTime.utc(now.year, now.month, now.day, 12);
    return '${noon.millisecondsSinceEpoch ~/ 1000}';
  }

  static String _aidSign(String path) {
    final ts = _dayTs();
    final prk = crypto.Hmac(
      crypto.sha256,
      utf8.encode(_appKey),
    ).convert(utf8.encode(ts)).bytes;
    final okm = _hkdf(prk, 32);
    return crypto.Hmac(
      crypto.sha256,
      okm,
    ).convert(utf8.encode('aid=6383&path=$path&ts=$ts')).toString();
  }

  static List<int> _hkdf(List<int> prk, int length) {
    final output = <int>[];
    var block = <int>[];
    var counter = 1;
    while (output.length < length) {
      block = crypto.Hmac(
        crypto.sha256,
        prk,
      ).convert([...block, counter]).bytes;
      output.addAll(block);
      counter += 1;
    }
    return output.take(length).toList();
  }

  static String _x5(String value) {
    final bytes = utf8.encode(value);
    final buffer = StringBuffer();
    for (final byte in bytes) {
      buffer.write(((byte ^ 0x05) & 0xFF).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  static String _enc(String value) => Uri.encodeComponent(value);

  String _hex(int bytes) {
    final buffer = StringBuffer();
    for (var i = 0; i < bytes; i++) {
      buffer.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  String _uuid() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0F) | 0x40;
    bytes[8] = (bytes[8] & 0x3F) | 0x80;
    String hexPart(int start, int end) => bytes
        .sublist(start, end)
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hexPart(0, 4)}-${hexPart(4, 6)}-${hexPart(6, 8)}-'
        '${hexPart(8, 10)}-${hexPart(10, 16)}';
  }

  static int _intOf(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? 0;
  }

  void close() => _client.close();
}

enum _Step { strategy, qr, status }
