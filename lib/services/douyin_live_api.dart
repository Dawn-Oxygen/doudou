import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/live_room.dart';
import 'douyin_web_api.dart';

/// 抖音直播列表接口。
///
/// 推荐流走 live.douyin.com 的 `/webcast/feed/`，只读，不需要 a_bogus；
/// Web 端通过同源代理转发，桌面 / 移动端直连。
class DouyinLiveApi {
  DouyinLiveApi(this._web, {http.Client? client})
    : _client = client ?? http.Client();

  final DouyinWebApi _web;
  final http.Client _client;
  int _offset = 0;

  String get _origin => _web.liveOrigin;

  Future<List<LiveRoom>> feed({int count = 18, bool refresh = false}) async {
    if (refresh) _offset = 0;
    final params = <String, String>{
      'aid': '6383',
      'app_name': 'douyin_web',
      'live_id': '1',
      'device_platform': 'web',
      'language': 'zh-CN',
      'enter_from': 'web_live',
      'cookie_enabled': 'true',
      'screen_width': '1536',
      'screen_height': '864',
      'browser_language': 'zh-CN',
      'browser_platform': 'Win32',
      'browser_name': 'Chrome',
      'browser_version': '155.0.0.0',
      'webcast_sdk_version': '1.0.14',
      'count': '$count',
      'offset': '$_offset',
    };
    final cookie = _web.userCookie;
    if (cookie.isNotEmpty) {
      final match = RegExp(r'(?:^|;\s*)msToken=([^;]+)').firstMatch(cookie);
      if (match != null) params['msToken'] = match.group(1)!;
    }
    final uri = Uri.parse('$_origin/webcast/feed/')
        .replace(queryParameters: params);
    late http.Response response;
    try {
      response = await _client
          .get(
            uri,
            headers: {
              'User-Agent': _web.userAgent,
              'Accept': 'application/json, text/plain, */*',
              'Referer': 'https://live.douyin.com/',
              if (cookie.isNotEmpty) 'Cookie': cookie,
              if (cookie.isNotEmpty) 'x-douyin-cookie': cookie,
            },
          )
          .timeout(const Duration(seconds: 20));
    } catch (error) {
      throw DouyinApiException('NETWORK', '直播列表连接失败：$error');
    }
    if (response.statusCode == 403 || response.statusCode == 429) {
      throw const DouyinApiException('RISK_CONTROL', '抖音拒绝了直播请求，请稍后重试');
    }
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw DouyinApiException(
        'HTTP_${response.statusCode}',
        response.statusCode == 200
            ? '直播接口返回空响应，请稍后重试'
            : '直播接口请求失败（HTTP ${response.statusCode}）',
      );
    }
    late Map<String, dynamic> data;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('not a map');
      }
      data = decoded;
    } on FormatException {
      throw const DouyinApiException('UPSTREAM_CHANGED', '直播接口返回了无法识别的内容');
    }
    final status = data['status_code'];
    if (status is num && status != 0) {
      throw DouyinApiException(
        'UPSTREAM_$status',
        '直播接口返回异常（status_code $status）',
      );
    }
    final rows = data['data'];
    if (rows is! List) return const [];
    final rooms = <LiveRoom>[];
    for (final row in rows) {
      if (row is! Map<String, dynamic>) continue;
      final inner = row['data'];
      final source = inner is Map<String, dynamic> ? inner : row;
      final room = LiveRoom.fromJson(source);
      if (room.isUsable) rooms.add(room);
    }
    if (rooms.isNotEmpty) _offset += rooms.length;
    return rooms;
  }

  void close() => _client.close();
}
