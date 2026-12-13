import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/live_room.dart';
import 'douyin_web_api.dart';

/// 直播聊天轮询客户端。
///
/// 协议与 Amor5207/douyin-tv 的 LiveDanmakuClient 一致：
/// GET `/webcast/im/fetch/`，用 cursor + internal_ext 续拉，protobuf 解析
/// `WebcastChatMessage` / `WebcastScreenChatMessage`。只读公开聊天。
class DouyinLiveChat {
  DouyinLiveChat(this._web, {http.Client? client})
    : _client = client ?? http.Client();

  final DouyinWebApi _web;
  final http.Client _client;
  StreamController<LiveChatMessage>? _controller;
  Timer? _timer;
  bool _running = false;
  bool _polling = false;
  String _cursor = '';
  String _internalExt = '';
  String _roomId = '';
  String _webRid = '';
  final Map<String, String> _route = <String, String>{};
  final Set<String> _seen = <String>{};
  final Random _random = Random.secure();

  String get _origin => _web.liveOrigin;

  Stream<LiveChatMessage> start(LiveRoom room) {
    stop();
    _roomId = room.id;
    _webRid = room.webRid;
    _cursor = '';
    _internalExt = '';
    _route.clear();
    _seen.clear();
    _running = true;
    final controller = StreamController<LiveChatMessage>.broadcast();
    _controller = controller;
    unawaited(_bootstrap());
    return controller.stream;
  }

  Future<void> _bootstrap() async {
    try {
      await _web.warmUp();
    } catch (_) {
      // 聊天接口也可以靠代理注入的 ttwid 工作。
    }
    if (_running) unawaited(_poll());
  }

  Future<void> _poll() async {
    if (!_running || _polling || _roomId.isEmpty) return;
    _polling = true;
    var delay = 1600;
    try {
      final params = <String, String>{
        'resp_content_type': 'protobuf',
        'aid': '6383',
        'app_name': 'douyin_web',
        'live_id': '1',
        'device_platform': 'web',
        'language': 'zh-CN',
        'enter_from': 'web_live',
        'cookie_enabled': 'true',
        'screen_width': '1920',
        'screen_height': '1080',
        'browser_language': 'zh-CN',
        'browser_platform': 'Win32',
        'browser_name': 'Mozilla',
        'browser_version': '5.0 (Windows NT 10.0; Win64; x64)',
        'browser_online': 'true',
        'tz_name': 'Asia/Shanghai',
        'host': 'https://live.douyin.com',
        'version_code': '180800',
        'webcast_sdk_version': '1.0.15',
        'update_version_code': '1.0.15',
        'compress': 'gzip',
        'did_rule': '3',
        'endpoint': 'live_pc',
        'support_wrds': '1',
        'im_path': '/webcast/im/fetch/',
        'identity': 'audience',
        'need_persist_msg_count': _cursor.isEmpty ? '15' : '0',
        'insert_task_id': '',
        'live_reason': '',
        'room_id': _roomId,
        'web_rid': _webRid,
        'user_unique_id': _uniqueId(),
        'heartbeatDuration': '0',
        if (_cursor.isNotEmpty) 'cursor': _cursor,
        if (_internalExt.isNotEmpty) 'internal_ext': _internalExt,
      };
      for (final option in _route.entries) {
        params.putIfAbsent(option.key, () => option.value);
      }
      final uri = Uri.parse('$_origin/webcast/im/fetch/')
          .replace(queryParameters: params);
      final cookie = _web.sessionCookie;
      final response = await _client
          .get(
            uri,
            headers: {
              'User-Agent': _web.userAgent,
              'Referer': _webRid.isEmpty
                  ? 'https://live.douyin.com/'
                  : 'https://live.douyin.com/$_webRid',
              'Origin': 'https://live.douyin.com',
              'Accept': 'application/x-protobuf, application/octet-stream, */*',
              'Accept-Encoding': 'identity',
              if (cookie.isNotEmpty) 'Cookie': cookie,
              if (cookie.isNotEmpty) 'x-douyin-cookie': cookie,
            },
          )
          .timeout(const Duration(seconds: 20));
      if (!_running) return;
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        return;
      }
      final batch = parse(response.bodyBytes);
      if (batch.cursor.isNotEmpty) _cursor = batch.cursor;
      if (batch.internalExt.isNotEmpty) _internalExt = batch.internalExt;
      if (batch.route.isNotEmpty) {
        _route
          ..clear()
          ..addAll(batch.route);
      }
      if (batch.nextPoll > 0) {
        delay = batch.nextPoll.clamp(800, 3000).toInt();
      }
      _dispatch(batch.messages);
    } catch (_) {
      // 直播聊天只是附加信息，失败时静默重试。
    } finally {
      _polling = false;
    }
    if (!_running) return;
    _timer?.cancel();
    _timer = Timer(Duration(milliseconds: delay), _poll);
  }

  void _dispatch(List<LiveChatMessage> messages) {
    final controller = _controller;
    if (controller == null || controller.isClosed) return;
    for (final message in messages) {
      if (message.id.isNotEmpty && !_seen.add(message.id)) continue;
      if (_seen.length > 300) _seen.remove(_seen.first);
      controller.add(message);
    }
  }

  /// 解析一次 `/webcast/im/fetch/` 响应，供轮询与测试共用。
  static LiveChatBatch parse(Uint8List bytes) {
    final top = _decode(bytes);
    if (top == null) return const LiveChatBatch();
    final messages = <LiveChatMessage>[];
    for (final raw in top.valuesOf(1)) {
      if (raw is! Uint8List) continue;
      final wrapper = _decode(raw);
      final method = wrapper?.stringOf(1) ?? '';
      final isChat = method == 'WebcastChatMessage';
      final isScreen = method == 'WebcastScreenChatMessage';
      if (!isChat && !isScreen) continue;
      var payload = wrapper?.bytesOf(2);
      if (payload == null || payload.isEmpty) payload = wrapper?.bytesOf(3);
      if (payload == null || payload.isEmpty) continue;
      final contentFields = _decode(payload);
      var content = contentFields?.stringOf(3) ?? '';
      if (content.isEmpty && isScreen) {
        content = contentFields?.stringOf(4) ?? '';
      }
      if (content.isEmpty) continue;
      final id = wrapper?.bigOf(3)?.toString() ?? '';
      final user = contentFields?.subOf(2);
      var nickname = user?.stringOf(3) ?? '';
      if (nickname.isEmpty) nickname = user?.stringOf(4) ?? '';
      messages.add(
        LiveChatMessage(
          id: id,
          nickname: nickname.isEmpty ? '观众' : nickname,
          content: content,
        ),
      );
    }
    final route = <String, String>{};
    for (final option in top.valuesOf(7)) {
      if (option is! Uint8List) continue;
      final pair = _decode(option);
      final key = pair?.stringOf(1) ?? '';
      if (!RegExp(r'^[a-zA-Z0-9_]{1,40}$').hasMatch(key)) continue;
      route[key] = pair?.stringOf(2) ?? '';
    }
    return LiveChatBatch(
      messages: messages,
      cursor: top.stringOf(2) ?? '',
      internalExt: top.stringOf(5) ?? '',
      nextPoll: top.intOf(3) ?? 0,
      route: route,
    );
  }

  String _uniqueId() {
    final buffer = StringBuffer('7');
    for (var i = 0; i < 18; i++) {
      buffer.write(_random.nextInt(10));
    }
    return buffer.toString();
  }

  void stop() {
    _running = false;
    _timer?.cancel();
    _timer = null;
    final controller = _controller;
    _controller = null;
    if (controller != null && !controller.isClosed) controller.close();
  }

  void close() {
    stop();
    _client.close();
  }
}

class LiveChatBatch {
  const LiveChatBatch({
    this.messages = const [],
    this.cursor = '',
    this.internalExt = '',
    this.nextPoll = 0,
    this.route = const {},
  });

  final List<LiveChatMessage> messages;
  final String cursor;
  final String internalExt;
  final int nextPoll;
  final Map<String, String> route;
}

class _Fields {
  _Fields(this.values);

  final Map<int, List<Object>> values;

  List<Object> valuesOf(int field) => values[field] ?? const [];

  int? intOf(int field) {
    final value = values[field]?.first;
    if (value is BigInt) return value.toInt();
    return value is int ? value : null;
  }

  BigInt? bigOf(int field) {
    final value = values[field]?.first;
    if (value is BigInt) return value;
    return value is int ? BigInt.from(value) : null;
  }

  Uint8List? bytesOf(int field) {
    final value = values[field]?.first;
    return value is Uint8List ? value : null;
  }

  String? stringOf(int field) {
    final value = bytesOf(field);
    if (value == null) return null;
    try {
      return utf8.decode(value);
    } on FormatException {
      return null;
    }
  }

  _Fields? subOf(int field) {
    final value = bytesOf(field);
    return value == null ? null : _decode(value);
  }
}

_Fields? _decode(Uint8List data) {
  final values = <int, List<Object>>{};
  var offset = 0;
  BigInt readVarint() {
    var result = BigInt.zero;
    var shift = 0;
    while (offset < data.length) {
      final byte = data[offset++];
      result |= BigInt.from(byte & 0x7F) << shift;
      if (byte & 0x80 == 0) return result;
      shift += 7;
      if (shift > 63) break;
    }
    throw const FormatException('varint');
  }

  while (offset < data.length) {
    final int key;
    try {
      key = readVarint().toInt();
    } on FormatException {
      break;
    }
    final field = key >> 3;
    final wire = key & 7;
    if (field <= 0) break;
    try {
      switch (wire) {
        case 0:
          values.putIfAbsent(field, () => []).add(readVarint());
        case 1:
          if (offset + 8 > data.length) return _Fields(values);
          values
              .putIfAbsent(field, () => [])
              .add(data.sublist(offset, offset + 8));
          offset += 8;
        case 2:
          final length = readVarint().toInt();
          if (offset + length > data.length) return _Fields(values);
          values
              .putIfAbsent(field, () => [])
              .add(data.sublist(offset, offset + length));
          offset += length;
        case 5:
          if (offset + 4 > data.length) return _Fields(values);
          values
              .putIfAbsent(field, () => [])
              .add(data.sublist(offset, offset + 4));
          offset += 4;
        default:
          return _Fields(values);
      }
    } on FormatException {
      break;
    }
  }
  return values.isEmpty && data.isNotEmpty ? null : _Fields(values);
}
