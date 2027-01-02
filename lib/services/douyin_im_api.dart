import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../models/im_models.dart';
import '../models/video_post.dart';
import 'douyin_im_media.dart';
import 'douyin_web_api.dart';

/// 抖音网页私信接口异常。
class DouyinImException implements Exception {
  const DouyinImException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// 一组无 schema 的 protobuf 字段。
class _PbFields {
  _PbFields(this._values);

  final Map<int, List<Object>> _values;

  int? intOf(int field) {
    final value = _values[field]?.first;
    if (value is BigInt) return value.toInt();
    return value is int ? value : null;
  }

  BigInt? bigOf(int field) {
    final value = _values[field]?.first;
    if (value is BigInt) return value;
    return value is int ? BigInt.from(value) : null;
  }

  Uint8List? bytesOf(int field) {
    final value = _values[field]?.first;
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

  List<Object> valuesOf(int field) => _values[field] ?? const [];

  _PbFields? subOf(int field) {
    final bytes = bytesOf(field);
    return bytes == null ? null : _decodeFields(bytes);
  }
}

class _PbWriter {
  final BytesBuilder _builder = BytesBuilder(copy: false);

  void varint(BigInt value) {
    var current = value;
    if (current < BigInt.zero) current = -current;
    do {
      var byte = (current & BigInt.from(0x7F)).toInt();
      current >>= 7;
      if (current != BigInt.zero) byte |= 0x80;
      _builder.addByte(byte);
    } while (current != BigInt.zero);
  }

  void fieldBigInt(int field, BigInt value) {
    varint(BigInt.from(field) << 3);
    varint(value);
  }

  void fieldInt(int field, int value) => fieldBigInt(field, BigInt.from(value));

  void fieldBytes(int field, List<int> data) {
    varint(BigInt.from((field << 3) | 2));
    varint(BigInt.from(data.length));
    _builder.add(data);
  }

  void fieldString(int field, String value) =>
      fieldBytes(field, utf8.encode(value));

  void fieldMessage(int field, _PbWriter writer) =>
      fieldBytes(field, writer.takeBytes());

  Uint8List takeBytes() => _builder.takeBytes();
}

class _PbReader {
  _PbReader(this.data);

  final Uint8List data;
  int offset = 0;

  BigInt readVarintBig() {
    var result = BigInt.zero;
    var shift = 0;
    while (offset < data.length) {
      final byte = data[offset++];
      result |= BigInt.from(byte & 0x7F) << shift;
      if (byte & 0x80 == 0) return result;
      shift += 7;
      if (shift > 63) break;
    }
    throw const FormatException('varint overflow');
  }

  int readVarint() => readVarintBig().toInt();
}

_PbFields? _decodeFields(Uint8List data) {
  final reader = _PbReader(data);
  final values = <int, List<Object>>{};
  while (reader.offset < data.length) {
    final int key;
    try {
      key = reader.readVarint();
    } on FormatException {
      break;
    }
    final field = key >> 3;
    final wire = key & 7;
    if (field <= 0) break;
    try {
      switch (wire) {
        case 0:
          values.putIfAbsent(field, () => []).add(reader.readVarintBig());
        case 1:
          if (reader.offset + 8 > data.length) return _PbFields(values);
          values
              .putIfAbsent(field, () => [])
              .add(data.sublist(reader.offset, reader.offset + 8));
          reader.offset += 8;
        case 2:
          final length = reader.readVarint();
          if (reader.offset + length > data.length) {
            return _PbFields(values);
          }
          values
              .putIfAbsent(field, () => [])
              .add(data.sublist(reader.offset, reader.offset + length));
          reader.offset += length;
        case 5:
          if (reader.offset + 4 > data.length) return _PbFields(values);
          values
              .putIfAbsent(field, () => [])
              .add(data.sublist(reader.offset, reader.offset + 4));
          reader.offset += 4;
        default:
          return _PbFields(values);
      }
    } on FormatException {
      break;
    }
  }
  return _PbFields(values);
}

/// 抖音网页私信客户端。
///
/// 协议只用 Cookie 鉴权，不需要 a_bogus 签名；信封与命令号参考
/// xianyulolo8/douyin-spark（MIT）与 81199000/DouDuo 的实测实现。
class DouyinImApi {
  DouyinImApi(this._web, {http.Client? client})
    : _client = client ?? http.Client();

  final DouyinWebApi _web;
  final http.Client _client;
  int _seq = 10000 + Random().nextInt(50000);
  BigInt selfUid = BigInt.zero;

  static const _sendCmd = 100;
  static const _messagesCmd = 301;
  static const _infoCmd = 610;
  static const _initCmd = 2043;
  static const _readCmd = 2002;
  static const _settingCmd = 921;
  static const _createCmd = 609;

  String get _origin => _web.imOrigin;

  bool get _ready => _web.hasUserCookie;

  BigInt get myUid => selfUid;

  void _ensureLogin() {
    if (!_ready) {
      throw const DouyinImException('NO_LOGIN', '私信需要先登录抖音 Cookie');
    }
  }

  /// 拉取会话列表。`maxPages` 用于限制首屏耗时。
  Future<List<ImConversation>> loadConversations({int maxPages = 8}) =>
      _loadConversations(maxPages: maxPages);

  /// 按会话 id 查找单个会话。
  ///
  /// 发送票据可能过期或缺失，参考 douyin-spark 的做法，
  /// 可以从初始化接口重新找到会话并取回票据。
  Future<ImConversation?> conversationById(
    String id, {
    int maxPages = 8,
  }) async {
    final list = await _loadConversations(maxPages: maxPages, onlyId: id);
    return list.isEmpty ? null : list.first;
  }

  /// 主动与某位用户创建单聊会话（官方 CreateConversationV2：命令 609，
  /// `/v2/conversation/create`）。
  ///
  /// 请求体：1=会话类型（1 单聊）、2=参与者 uid（可重复，含自己与对方）、
  /// 3=持久化、4=幂等 ID；回应：1=会话（1 id / 2 short_id / 3 类型 / 4 票据）、
  /// 2=check_code、3=check_message。对方设置了私信权限等限制时
  /// 会话为空并给出 check_message，这里原样抛出给界面提示。
  Future<ImConversation> createConversation({required BigInt peerUid}) async {
    _ensureLogin();
    if (peerUid <= BigInt.zero) {
      throw const DouyinImException('TARGET', '没有获取到对方的用户 ID，暂时无法发起私信');
    }
    if (selfUid <= BigInt.zero) {
      await _loadConversations(maxPages: 1);
    }
    if (selfUid <= BigInt.zero) {
      throw const DouyinImException('SELF_UID', '没有获取到当前账号的信息，请重新加载会话后再试');
    }
    final writer = _PbWriter()
      ..fieldInt(1, 1)
      ..fieldBigInt(2, selfUid)
      ..fieldBigInt(2, peerUid);
    writer
      ..fieldInt(3, 1)
      ..fieldString(4, _uuid());
    final body = await _call(_createCmd, writer.takeBytes());
    final checkCode = body.intOf(2) ?? 0;
    final checkMessage = body.stringOf(3) ?? '';
    final raw = body.bytesOf(1);
    final fields = raw == null ? null : _decodeFields(raw);
    final id = fields?.stringOf(1) ?? '';
    if (id.isEmpty) {
      throw DouyinImException(
        'CREATE_$checkCode',
        checkMessage.isNotEmpty ? checkMessage : '抖音未能创建私信会话，请稍后重试',
      );
    }
    var conversation = ImConversation(
      id: id,
      shortId: fields?.bigOf(2) ?? BigInt.zero,
      type: fields?.intOf(3) ?? 1,
      ticket: fields?.stringOf(4) ?? '',
      peerUid: peerUid,
    );
    // 补一次会话详情拿头像/昵称与完整票据；失败时仍可用创建回执打开聊天。
    try {
      final fresh = await refresh(conversation);
      conversation = fresh.copyWith(peerUid: peerUid);
    } catch (_) {
      // 保持创建回执里的会话信息。
    }
    return conversation;
  }

  /// 同步会话设置到抖音（置顶 / 消息免打扰）。
  ///
  /// 对齐官方 SetConversationSettingHandler：命令 921，
  /// `/v1/conversation/set_setting_info`，请求体字段
  /// 1=会话 ID、2=short_id、3=类型、4=set_stick_on_top、5=set_mute。
  Future<void> setConversationSetting(
    ImConversation conversation, {
    bool? muted,
    bool? pinned,
  }) async {
    _ensureLogin();
    if (conversation.id.isEmpty) {
      throw const DouyinImException('CONVERSATION', '会话信息不完整');
    }
    if (muted == null && pinned == null) return;
    final writer = _PbWriter()
      ..fieldString(1, conversation.id)
      ..fieldBigInt(2, conversation.shortId)
      ..fieldInt(3, conversation.type);
    if (pinned != null) writer.fieldInt(4, pinned ? 1 : 0);
    if (muted != null) writer.fieldInt(5, muted ? 1 : 0);
    await _call(_settingCmd, writer.takeBytes(), requireBody: false);
  }

  /// 向抖音上报会话已读（推进服务端 read_index，其他设备也显示已读）。
  ///
  /// 与 MyDouyin `MarkChatRead` 一致：命令 2002、body 包在字段 604；
  /// body 字段 1=会话 ID、2=short_id、3=类型（1 单聊 / 2 群聊）、4=read_index、5=0。
  Future<void> markConversationRead(ImConversation conversation) async {
    _ensureLogin();
    final readIndex = conversation.lastMessage?.index ?? BigInt.zero;
    if (conversation.id.isEmpty ||
        conversation.shortId <= BigInt.zero ||
        readIndex <= BigInt.zero) {
      return;
    }
    final writer = _PbWriter()
      ..fieldString(1, conversation.id)
      ..fieldBigInt(2, conversation.shortId)
      ..fieldInt(3, conversation.type == 2 ? 2 : 1)
      ..fieldBigInt(4, readIndex)
      ..fieldInt(5, 0);
    await _call(
      _readCmd,
      writer.takeBytes(),
      bodyField: 604,
      requireBody: false,
    );
  }

  Future<List<ImConversation>> _loadConversations({
    required int maxPages,
    String? onlyId,
  }) async {
    _ensureLogin();
    final result = <ImConversation>[];
    final seen = <String>{};
    var cursor = BigInt.zero;
    for (var page = 0; page < maxPages; page++) {
      final writer = _PbWriter();
      if (cursor > BigInt.zero) writer.fieldBigInt(1, cursor);
      writer.fieldInt(2, page);
      writer.fieldInt(3, 50);
      writer.fieldInt(4, 5);
      final body = await _call(_initCmd, writer.takeBytes());
      for (final item in body.valuesOf(1)) {
        if (item is! Uint8List) continue;
        final entry = _decodeFields(item);
        final headBytes = entry?.bytesOf(1);
        if (headBytes == null) continue;
        var conversation = _parseConversation(headBytes);
        if (conversation == null || !seen.add(conversation.id)) continue;
        final messages = <ImMessage>[];
        for (final raw in entry!.valuesOf(2)) {
          if (raw is! Uint8List) continue;
          final message = _parseMessage(raw);
          if (message != null) messages.add(message);
        }
        final visible = messages.where((m) => m.visibleTo(selfUid)).toList();
        if (visible.isNotEmpty) {
          visible.sort((a, b) => a.createdMs.compareTo(b.createdMs));
          conversation = conversation.copyWith(lastMessage: visible.last);
        }
        if (conversation.type == 1) {
          conversation = conversation.withResolvedPeer(selfUid);
        }
        if (onlyId != null) {
          if (conversation.id == onlyId) return [conversation];
          continue;
        }
        result.add(conversation);
      }
      final more = body.intOf(2) ?? 0;
      cursor = body.bigOf(3) ?? BigInt.zero;
      if (more == 0 || cursor == BigInt.zero) break;
    }
    if (onlyId != null) return const [];
    result.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      final left = a.lastMessage?.createdMs ?? 0;
      final right = b.lastMessage?.createdMs ?? 0;
      return right.compareTo(left);
    });
    return result;
  }

  /// 读取某会话最近一页消息（新 → 旧）。
  Future<ImMessagePage> loadMessages(
    ImConversation conversation, {
    BigInt? before,
    int limit = 30,
  }) async {
    _ensureLogin();
    final writer = _PbWriter()
      ..fieldString(1, conversation.id)
      ..fieldInt(2, conversation.type)
      ..fieldBigInt(3, conversation.shortId)
      ..fieldInt(4, 0)
      ..fieldBigInt(5, before ?? BigInt.zero)
      ..fieldInt(6, limit);
    final body = await _call(_messagesCmd, writer.takeBytes());
    final messages = <ImMessage>[];
    for (final raw in body.valuesOf(1)) {
      if (raw is! Uint8List) continue;
      final message = _parseMessage(raw);
      if (message != null && message.visibleTo(selfUid)) messages.add(message);
    }
    final next = body.bigOf(2) ?? BigInt.zero;
    return ImMessagePage(
      messages: messages,
      hasMore: (body.intOf(3) ?? 0) != 0,
      next: next,
    );
  }

  /// 刷新单个会话，拿到最新发送票据。
  Future<ImConversation> refresh(ImConversation conversation) async {
    _ensureLogin();
    final inner = _PbWriter()
      ..fieldString(1, conversation.id)
      ..fieldBigInt(2, conversation.shortId)
      ..fieldInt(3, conversation.type);
    final wrapper = _PbWriter()..fieldMessage(1, inner);
    final body = await _call(_infoCmd, wrapper.takeBytes());
    final raw = body.bytesOf(1);
    final fresh = raw == null ? null : _parseConversation(raw);
    if (fresh == null || fresh.id != conversation.id || fresh.ticket.isEmpty) {
      throw const DouyinImException('CONVERSATION', '无法刷新会话票据，请稍后重试');
    }
    return fresh;
  }

  /// 发送一条文字私信。返回服务端消息 ID；无法确认时抛出异常。
  Future<BigInt> sendText(String text, ImConversation conversation) {
    final content = jsonEncode({
      'aweType': 700,
      'type': 0,
      'richTextInfos': <Object>[],
      'text': text,
    });
    return _sendContent(content, conversation, msgType: 7);
  }

  /// 发送一条互动/动态表情私信（续火花、比心、摇骰子等）。
  ///
  /// 与文字不同，动态表情使用消息类型 5，正文是带资源信息的 `aweType=507` JSON。
  Future<BigInt> sendDynamicEmoji(
    DouyinDynamicEmoji emoji,
    ImConversation conversation,
  ) {
    final content = jsonEncode(emoji.toMessageContent());
    return _sendContent(content, conversation, msgType: 5);
  }

  /// 发送收藏表情或热门 GIF（消息类型 5，`aweType=501`）。
  Future<BigInt> sendSticker(
    DouyinSticker sticker,
    ImConversation conversation,
  ) {
    if (!sticker.isUsable) {
      throw const DouyinImException('STICKER_INVALID', '表情数据不完整，无法发送');
    }
    return _sendContent(
      jsonEncode(sticker.toMessageContent()),
      conversation,
      msgType: 5,
    );
  }

  /// 发送图片私信：上传到 ImageX 后以消息类型 27 发送（aweType 2702，GIF 为 2703）。
  Future<BigInt> sendImage(
    ImConversation conversation,
    Uint8List bytes, {
    String fileName = 'image.jpg',
  }) async {
    final uploader = DouyinImMediaUploader(_web, client: _client);
    final content = await uploader.uploadImage(bytes, fileName: fileName);
    return _sendContent(jsonEncode(content), conversation, msgType: 27);
  }

  /// 发送视频私信：视频与封面图上传后以消息类型 30 发送。
  Future<BigInt> sendVideo(
    ImConversation conversation,
    Uint8List videoBytes, {
    required Uint8List coverBytes,
    String fileName = 'video.mp4',
    String coverName = 'cover.jpg',
  }) async {
    final uploader = DouyinImMediaUploader(_web, client: _client);
    final content = await uploader.uploadVideo(
      videoBytes,
      coverBytes: coverBytes,
      fileName: fileName,
      coverName: coverName,
    );
    return _sendContent(jsonEncode(content), conversation, msgType: 30);
  }

  /// 转发作品为私信卡片：视频用消息类型 8（`aweType=800`），图文用 77。
  ///
  /// 卡片字段对齐网页分享面板发出的内容（cover_url / content_thumb 的
  /// `{uri, url_list}`、share_id 等），参考 DouYin_Spider 的
  /// `build_share_aweme_content` / `build_share_photos_content`。
  Future<BigInt> sendAwemeShare(VideoPost post, ImConversation conversation) {
    if (post.id.isEmpty) {
      throw const DouyinImException('SHARE_INVALID', '作品标识缺失，无法转发');
    }
    final card = buildShareCard(post);
    return _sendContent(
      jsonEncode(card),
      conversation,
      msgType: post.isImagePost ? 77 : 8,
    );
  }

  /// 生成作品分享卡片的内容 JSON（可直接展示在私信里）。
  static Map<String, dynamic> buildShareCard(VideoPost post, {DateTime? now}) {
    final isImage = post.isImagePost;
    final uid = post.author.uid;
    final stamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final shareId = uid.isNotEmpty && post.id.isNotEmpty
        ? '${uid}_${stamp}_${post.id}'
        : '';
    final cover = post.coverUrl.isEmpty ? null : _shareImage(post.coverUrl);
    final card = <String, dynamic>{
      'aweType': isImage ? 0 : 800,
      'awemeType': isImage ? 68 : 0,
      'content_name': post.author.nickname,
      'content_title': post.description,
      'itemId': post.id,
      'secUID': post.author.id,
      'uid': uid,
      'share_id': shareId,
      'share_with_timestamp': 0,
      'is_aigc': false,
      'is_hot_spot_video': false,
      'is_live_photo': 0,
      'is_slides': false,
      'is_story': false,
      'is_text': 0,
      'share_info': <Object>[],
      'anchor_info': <String, Object>{},
      'poi_track_params': <String, Object>{},
      'ai_ext': '{}',
    };
    if (cover != null) {
      card['content_thumb'] = cover;
      card['cover_url'] = cover;
    }
    if (isImage) {
      card['cover_url_v2'] =
          cover ?? <String, Object>{'uri': '', 'url_list': <String>[]};
      card['image_count'] = post.images.isEmpty ? 1 : post.images.length;
      card['image_index'] = 0;
    }
    return card;
  }

  static Map<String, Object> _shareImage(String url) {
    var path = Uri.tryParse(url)?.path ?? '';
    if (path.startsWith('/obj/')) {
      path = path.substring(5);
    } else if (path.startsWith('/')) {
      path = path.substring(1);
    }
    final tilde = path.indexOf('~');
    if (tilde >= 0) path = path.substring(0, tilde);
    final dot = path.lastIndexOf('.');
    if (dot >= 0 && path.length - dot <= 5) path = path.substring(0, dot);
    return <String, Object>{
      'uri': path,
      'url_list': <String>[url],
    };
  }

  Future<BigInt> _sendContent(
    String content,
    ImConversation conversation, {
    required int msgType,
  }) async {
    _ensureLogin();
    // 参考 douyin-spark：发送依赖会话票据，票据缺失或过期时先补取。
    final target = conversation.ticket.isEmpty
        ? await _conversationWithTicket(conversation)
        : conversation;
    final clientId = _uuid();
    final now = DateTime.now();
    final stime = now.millisecondsSinceEpoch.toString();
    final message = _PbWriter()
      ..fieldString(1, target.id)
      ..fieldInt(2, target.type)
      ..fieldBigInt(3, target.shortId)
      ..fieldString(4, content);
    void ext(String key, String value) {
      final writer = _PbWriter()
        ..fieldString(1, key)
        ..fieldString(2, value);
      message.fieldMessage(5, writer);
    }

    ext('a:chat_bubble', '{"bubble_id":"-1","bubble_source":"0"}');
    ext('s:mentioned_users', '');
    ext('s:client_message_id', clientId);
    ext('s:stime', stime);
    message
      ..fieldInt(6, msgType)
      ..fieldString(7, target.ticket)
      ..fieldString(8, clientId);

    final body = await _call(_sendCmd, message.takeBytes());
    final status = body.intOf(3) ?? 0;
    if (status != 0) {
      final error = body.stringOf(4) ?? '';
      if (error.toLowerCase().contains('session')) {
        throw const DouyinImException('SESSION_EXPIRED', '登录会话已失效，请重新登录');
      }
      throw DouyinImException(
        'SEND_$status',
        error.isEmpty ? '抖音拒绝了这条私信' : error,
      );
    }
    // _call 已经把响应拆到命令体，服务端消息 ID 就是字段 1。
    final serverId = body.bigOf(1) ?? BigInt.zero;
    if (serverId > BigInt.zero) return serverId;
    // 回执可能缺少消息 ID：回读会话确认，避免把已经送达的消息当成失败。
    final confirmed = await _findSentMessage(target, clientId);
    if (confirmed > BigInt.zero) return confirmed;
    throw const DouyinImException('UNCONFIRMED', '发送结果未确认，请刷新聊天记录确认后再重试');
  }

  /// 先刷新会话详情，失败后再从初始化列表补取票据。
  Future<ImConversation> _conversationWithTicket(
    ImConversation conversation,
  ) async {
    try {
      final fresh = await refresh(conversation);
      if (fresh.ticket.isNotEmpty) {
        return fresh.copyWith(
          lastMessage: conversation.lastMessage,
          remark: conversation.remark,
          peerSecUid: conversation.peerSecUid,
        );
      }
    } catch (_) {
      // 会话详情不可用时继续走初始化列表兜底。
    }
    try {
      final found = await conversationById(conversation.id, maxPages: 20);
      if (found != null && found.ticket.isNotEmpty) {
        return found.copyWith(
          lastMessage: conversation.lastMessage,
          remark: conversation.remark,
          peerSecUid: conversation.peerSecUid,
        );
      }
    } catch (_) {
      // 统一在下方给出可操作的提示。
    }
    throw const DouyinImException('TICKET', '没有拿到发送票据，请先在抖音 App 里打开这个会话再试');
  }

  /// 回读最近消息，按 client_message_id 找到刚发出的那条。
  Future<BigInt> _findSentMessage(
    ImConversation conversation,
    String clientId,
  ) async {
    try {
      final page = await loadMessages(conversation, limit: 20);
      for (final message in page.messages) {
        if (message.clientId == clientId && message.serverId > BigInt.zero) {
          return message.serverId;
        }
      }
    } catch (_) {
      // 回读失败时保持未确认状态。
    }
    return BigInt.zero;
  }

  Future<_PbFields> _call(
    int cmd,
    Uint8List payload, {
    int? bodyField,
    bool requireBody = true,
  }) async {
    final envelope = _envelope(cmd, payload, bodyField: bodyField);
    final field = bodyField ?? cmd;
    final path = switch (cmd) {
      _sendCmd => '/v1/message/send',
      _messagesCmd => '/v1/message/get_by_conversation',
      _infoCmd => '/v2/conversation/get_info_list',
      _initCmd => '/v1/message/get_message_by_init',
      _readCmd => '/v3/conversation/mark_read',
      _settingCmd => '/v1/conversation/set_setting_info',
      _createCmd => '/v2/conversation/create',
      _ => throw DouyinImException('CMD', '未知私信命令 $cmd'),
    };
    late http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse('$_origin$path'),
            headers: {
              'User-Agent': _web.userAgent,
              'Accept': 'application/x-protobuf',
              'Content-Type': 'application/x-protobuf',
              'Origin': 'https://www.douyin.com',
              'Referer': 'https://www.douyin.com/',
              'Cookie': _web.userCookie,
              // 浏览器禁止手动设置 Cookie，Web 端由同源代理读取该头转发。
              if (kIsWeb) 'x-douyin-cookie': _web.userCookie,
            },
            body: envelope,
          )
          .timeout(const Duration(seconds: 25));
    } catch (error) {
      throw DouyinImException('NETWORK', '私信接口连接失败：$error');
    }
    if (response.statusCode == 403 || response.statusCode == 429) {
      throw const DouyinImException('RISK_CONTROL', '抖音拒绝了私信请求，请稍后重试');
    }
    if (response.statusCode != 200) {
      throw DouyinImException(
        'HTTP_${response.statusCode}',
        '私信接口请求失败（HTTP ${response.statusCode}）',
      );
    }
    if (response.bodyBytes.isEmpty) {
      if (!requireBody) return _PbFields(const {});
      throw const DouyinImException('HTTP_200', '私信接口返回空响应，登录状态可能已失效');
    }
    final top = _decodeFields(response.bodyBytes);
    if (top == null) {
      throw const DouyinImException('PROTOCOL', '私信接口返回了无法识别的内容');
    }
    final uid = top.bigOf(13) ?? BigInt.zero;
    if (uid > BigInt.zero) selfUid = uid;
    final status = top.intOf(3) ?? 0;
    if (status != 0) {
      final message = top.stringOf(4) ?? '';
      if (status == 8 || message.toLowerCase().contains('session')) {
        throw const DouyinImException('SESSION_EXPIRED', '登录会话已失效，请重新登录');
      }
      throw DouyinImException(
        'UPSTREAM_$status',
        message.isEmpty ? '私信接口返回异常' : message,
      );
    }
    return top.subOf(6)?.subOf(field) ?? _PbFields(const {});
  }

  Uint8List _envelope(int cmd, Uint8List payload, {int? bodyField}) {
    _seq += 1;
    final body = _PbWriter()..fieldBytes(bodyField ?? cmd, payload);
    final writer = _PbWriter()
      ..fieldInt(1, cmd)
      ..fieldInt(2, _seq)
      ..fieldString(3, '0.1.8')
      ..fieldString(4, '')
      ..fieldInt(5, 3)
      ..fieldInt(6, 0)
      ..fieldString(7, '0d50935:feat/pc-im-group');
    writer.fieldMessage(8, body);
    writer
      ..fieldString(9, '0')
      ..fieldString(11, 'douyin_pc')
      ..fieldString(14, '360000');
    const meta = <(String, String)>[
      ('session_aid', '6383'),
      ('session_did', '0'),
      ('app_name', 'douyin_pc'),
      ('priority_region', 'cn'),
      ('cookie_enabled', 'true'),
      ('browser_language', 'zh-CN'),
      ('browser_platform', 'Win32'),
      ('browser_name', 'Mozilla'),
      ('browser_version', 'Chrome/155.0.0.0'),
      ('browser_online', 'true'),
      ('screen_width', '1536'),
      ('screen_height', '864'),
      ('referer', 'https://www.douyin.com/'),
      ('timezone_name', 'Asia/Shanghai'),
      ('deviceId', '0'),
      ('is-retry', '0'),
    ];
    for (final entry in meta) {
      final pair = _PbWriter()
        ..fieldString(1, entry.$1)
        ..fieldString(2, entry.$2);
      writer.fieldMessage(15, pair);
    }
    writer
      ..fieldInt(18, 1)
      ..fieldString(21, 'douyin_web')
      ..fieldString(22, 'web_sdk');
    final userAgent = _PbWriter()
      ..fieldString(1, 'user_agent')
      ..fieldString(2, _web.userAgent);
    writer.fieldMessage(15, userAgent);
    return writer.takeBytes();
  }

  ImConversation? _parseConversation(Uint8List raw) {
    final fields = _decodeFields(raw);
    if (fields == null) return null;
    final id = fields.stringOf(1) ?? '';
    if (id.isEmpty) return null;
    final core = fields.subOf(50);
    final setting = fields.subOf(51);
    final participants = <ImParticipant>[];
    final page = fields.subOf(6);
    for (final value in page?.valuesOf(1) ?? const <Object>[]) {
      if (value is! Uint8List) continue;
      final participant = _decodeFields(value);
      final uid = participant?.bigOf(1) ?? BigInt.zero;
      if (uid <= BigInt.zero) continue;
      participants.add(
        ImParticipant(uid: uid, secUid: participant?.stringOf(5) ?? ''),
      );
    }
    return ImConversation(
      id: id,
      shortId: fields.bigOf(2) ?? BigInt.zero,
      type: fields.intOf(3) ?? 0,
      ticket: fields.stringOf(4) ?? '',
      name: core?.stringOf(5) ?? '',
      avatar: core?.stringOf(7) ?? '',
      badge: fields.intOf(10) ?? 0,
      readBadge: setting?.intOf(16) ?? 0,
      pinned: (setting?.intOf(7) ?? 0) != 0,
      // 与网页端 isMuted 一致：push_status=2 视为免打扰；push_status=0 时回退旧字段 mute=1。
      muted:
          (setting?.intOf(30) ?? 0) == 2 ||
          ((setting?.intOf(30) ?? 0) == 0 && (setting?.intOf(6) ?? 0) == 1),
      mode: core?.intOf(16) ?? 0,
      coreExt: _mapOf(core?.valuesOf(11)),
      settingExt: _mapOf(setting?.valuesOf(9)),
      participants: participants,
      desc: core?.stringOf(6) ?? '',
      notice: core?.stringOf(9) ?? '',
      ownerUid: core?.bigOf(12),
      secOwner: core?.stringOf(13) ?? '',
      participantsCount: fields.intOf(7) ?? 0,
    );
  }

  ImMessage? _parseMessage(Uint8List raw) {
    final fields = _decodeFields(raw);
    if (fields == null) return null;
    final ext = _mapOf(fields.valuesOf(9));
    return ImMessage(
      serverId: fields.bigOf(3) ?? BigInt.zero,
      index: fields.bigOf(4) ?? BigInt.zero,
      type: fields.intOf(6) ?? 0,
      sender: fields.bigOf(7) ?? BigInt.zero,
      content: fields.stringOf(8) ?? '',
      createdMs: fields.intOf(10) ?? 0,
      status: fields.intOf(12) ?? 0,
      secSender: fields.stringOf(14) ?? '',
      clientId: ext['s:client_message_id'] ?? '',
      ext: ext,
    );
  }

  Map<String, String> _mapOf(List<Object>? values) {
    final result = <String, String>{};
    for (final value in values ?? const <Object>[]) {
      if (value is! Uint8List) continue;
      final pair = _decodeFields(value);
      final key = pair?.stringOf(1);
      if (key == null || key.isEmpty) continue;
      result[key] = pair?.stringOf(2) ?? '';
    }
    return result;
  }

  String _uuid() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0F) | 0x40;
    bytes[8] = (bytes[8] & 0x3F) | 0x80;
    String hex(int start, int end) => bytes
        .sublist(start, end)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }

  void close() => _client.close();
}

class ImMessagePage {
  const ImMessagePage({
    required this.messages,
    required this.hasMore,
    required this.next,
  });

  final List<ImMessage> messages;
  final bool hasMore;
  final BigInt next;
}
