import 'dart:convert';

/// 私信会话里的一位成员。
class ImParticipant {
  const ImParticipant({required this.uid, this.secUid = ''});

  final BigInt uid;
  final String secUid;
}

/// 抖音网页私信会话。
///
/// 字段含义参考 xianyulolo8/douyin-spark 与 81199000/DouDuo 的实测结论：
/// 会话 id 形如 `0:1:<uidA>:<uidB>`（单聊）或 `0:2:<id>`（群聊）。
class ImConversation {
  ImConversation({
    required this.id,
    required this.shortId,
    required this.type,
    this.ticket = '',
    this.name = '',
    this.remark = '',
    this.avatar = '',
    this.badge = 0,
    this.readBadge = 0,
    this.pinned = false,
    this.muted = false,
    this.mode = 0,
    this.coreExt = const {},
    this.settingExt = const {},
    this.participants = const [],
    this.lastMessage,
    BigInt? peerUid,
    this.peerSecUid = '',
    this.desc = '',
    this.notice = '',
    BigInt? ownerUid,
    this.secOwner = '',
    this.participantsCount = 0,
  }) : peerUid = peerUid ?? BigInt.zero,
       ownerUid = ownerUid ?? BigInt.zero;

  final String id;
  final BigInt shortId;

  /// 1 单聊 / 2 群聊。
  final int type;
  final String ticket;
  final String name;

  /// 抖音好友备注；单聊优先展示备注名。
  final String remark;
  final String avatar;
  final int badge;
  final int readBadge;
  final bool pinned;
  final bool muted;
  final int mode;
  final Map<String, String> coreExt;
  final Map<String, String> settingExt;
  final List<ImParticipant> participants;
  final ImMessage? lastMessage;
  final BigInt peerUid;
  final String peerSecUid;

  /// 群简介与群公告（仅群聊）。
  final String desc;
  final String notice;

  /// 群主 uid 与 sec_uid。
  final BigInt ownerUid;
  final String secOwner;

  /// 接口返回的群成员总数；未返回时为 0。
  final int participantsCount;

  bool get isGroup => type == 2;

  /// 群成员总数，接口未给总数时退回当前已加载人数。
  int get memberCount => participantsCount > participants.length
      ? participantsCount
      : participants.length;

  /// 列表与聊天页使用的头像；群聊优先用 `a:ab_avatar`（与网页端一致）。
  String get displayAvatar {
    final ab = coreExt['a:ab_avatar'] ?? '';
    return ab.isNotEmpty ? ab : avatar;
  }

  int get unread => (badge - readBadge).clamp(0, 9999);

  /// 官方私信列表会折叠的会话：折叠箱、非本应用可见、陌生人且只有系统提示。
  bool get hiddenInMainList {
    if (isFolded) return true;
    final apps = coreExt['a:visible_app_id'] ?? '';
    if (apps.isNotEmpty &&
        !apps.split(',').map((item) => item.trim()).contains('6383')) {
      return true;
    }
    if (type == 1 && mode != 0 && (lastMessage?.isSystem ?? true)) return true;
    return false;
  }

  /// 被用户折叠的群聊/会话。
  bool get isFolded => settingExt['a:s_is_folded'] == '1';

  String get displayName {
    if (remark.isNotEmpty) return remark;
    if (name.isNotEmpty) return name;
    if (isGroup) return '群聊';
    if (lastMessage != null && !lastMessage!.isSystem) {
      return lastMessage!.senderName.isEmpty ? '私信' : lastMessage!.senderName;
    }
    return '私信';
  }

  String get preview => lastMessage?.preview ?? '还没有消息';

  ImConversation copyWith({
    String? ticket,
    String? name,
    String? remark,
    String? avatar,
    int? badge,
    int? readBadge,
    bool? pinned,
    bool? muted,
    ImMessage? lastMessage,
    BigInt? peerUid,
    String? peerSecUid,
    String? desc,
    String? notice,
    BigInt? ownerUid,
    String? secOwner,
    int? participantsCount,
  }) {
    return ImConversation(
      id: id,
      shortId: shortId,
      type: type,
      ticket: ticket ?? this.ticket,
      name: name ?? this.name,
      remark: remark ?? this.remark,
      avatar: avatar ?? this.avatar,
      badge: badge ?? this.badge,
      readBadge: readBadge ?? this.readBadge,
      pinned: pinned ?? this.pinned,
      muted: muted ?? this.muted,
      mode: mode,
      coreExt: coreExt,
      settingExt: settingExt,
      participants: participants,
      lastMessage: lastMessage ?? this.lastMessage,
      peerUid: peerUid ?? this.peerUid,
      peerSecUid: peerSecUid ?? this.peerSecUid,
      desc: desc ?? this.desc,
      notice: notice ?? this.notice,
      ownerUid: ownerUid ?? this.ownerUid,
      secOwner: secOwner ?? this.secOwner,
      participantsCount: participantsCount ?? this.participantsCount,
    );
  }

  /// 单聊补全对方 uid / sec_uid。
  ///
  /// 会话本身只带群头像，单聊头像需要根据对方 sec_uid 再拉用户资料；
  /// 优先取会话参与者列表，其次取最后一条对方消息里的 sec_sender。
  ImConversation withResolvedPeer(BigInt selfUid) {
    if (type != 1) return this;
    final parts = id
        .split(':')
        .map(BigInt.tryParse)
        .whereType<BigInt>()
        .toList();
    if (parts.length < 4) return this;
    final a = parts[2];
    final b = parts[3];
    final peer = selfUid == BigInt.zero ? a : (a == selfUid ? b : a);
    if (peer <= BigInt.zero) return this;
    var sec = peerSecUid;
    if (sec.isEmpty) {
      for (final participant in participants) {
        if (participant.uid == peer && participant.secUid.isNotEmpty) {
          sec = participant.secUid;
          break;
        }
      }
    }
    final last = lastMessage;
    if (sec.isEmpty &&
        last != null &&
        last.sender == peer &&
        last.secSender.isNotEmpty) {
      sec = last.secSender;
    }
    return copyWith(peerUid: peer, peerSecUid: sec);
  }
}

/// 私信消息正文的展示分类。
sealed class ImMessageBody {
  const ImMessageBody();

  String get preview;
}

class ImTextBody extends ImMessageBody {
  const ImTextBody(this.text);

  final String text;

  @override
  String get preview => text;
}

class ImStickerBody extends ImMessageBody {
  const ImStickerBody({this.url = '', this.width = 0, this.height = 0});

  final String url;
  final int width;
  final int height;

  @override
  String get preview => '[表情]';
}

class ImImageBody extends ImMessageBody {
  const ImImageBody({this.url = '', this.width = 0, this.height = 0});

  final String url;
  final int width;
  final int height;

  @override
  String get preview => '[图片]';
}

class ImVideoBody extends ImMessageBody {
  const ImVideoBody({this.itemId = '', this.cover = '', this.title = ''});

  final String itemId;
  final String cover;
  final String title;

  @override
  String get preview => title.isEmpty ? '[视频]' : '[视频] $title';
}

class ImSystemBody extends ImMessageBody {
  const ImSystemBody(this.text);

  final String text;

  @override
  String get preview => text;
}

class ImUnsupportedBody extends ImMessageBody {
  const ImUnsupportedBody(this.aweType);

  final int aweType;

  @override
  String get preview => '[消息]';
}

/// 抖音私信互动/动态表情（续火花、比心、摇骰子、猜拳等）。
///
/// 来自 `im/strategy/config` 的 `interactive_resources`，发送时不是文字，
/// 而是消息类型 5、内容 `aweType=507` 的表情消息；字段结构参考
/// Rockedw/douyin-web-api-sdk 的动态表情模板。
class DouyinDynamicEmoji {
  const DouyinDynamicEmoji({
    required this.displayName,
    this.staticUrl = '',
    this.staticType = '',
    this.animateUrl = '',
    this.animateType = '',
    this.width = 100,
    this.height = 100,
    this.resourceType = 0,
    this.version = 0,
    this.bizType = 0,
    this.lightInteraction = '',
    this.category = '',
    this.visibleStartTime = 0,
    this.visibleEndTime = 0,
  });

  final String displayName;
  final String staticUrl;
  final String staticType;
  final String animateUrl;
  final String animateType;
  final int width;
  final int height;
  final int resourceType;
  final int version;
  final int bizType;
  final String lightInteraction;
  final String category;

  /// 秒级时间戳；0 表示不限制。
  final int visibleStartTime;
  final int visibleEndTime;

  bool get isUsable =>
      displayName.isNotEmpty && (staticUrl.isNotEmpty || animateUrl.isNotEmpty);

  String get previewUrl => animateUrl.isNotEmpty ? animateUrl : staticUrl;

  bool isAvailableAt(DateTime now) {
    final seconds = now.millisecondsSinceEpoch ~/ 1000;
    if (visibleStartTime > 0 && seconds < visibleStartTime) return false;
    if (visibleEndTime > 0 && seconds > visibleEndTime) return false;
    return true;
  }

  /// 生成发送到 `/v1/message/send` 的 content JSON。
  Map<String, Object?> toMessageContent() {
    final primary = animateUrl.isNotEmpty ? animateUrl : staticUrl;
    final urls = <String>[];
    if (staticUrl.isNotEmpty) urls.add(staticUrl);
    if (animateUrl.isNotEmpty && animateUrl != staticUrl) urls.add(animateUrl);
    if (urls.isEmpty && primary.isNotEmpty) urls.add(primary);
    final imageType = animateType.isNotEmpty
        ? animateType
        : (staticType.isNotEmpty ? staticType : 'png');
    return {
      'display_name': displayName,
      'height': height,
      'width': width,
      'image_id': 0,
      'image_type': imageType,
      'package_id': 0,
      'show_notice': false,
      'resource_type': resourceType,
      'updateConversationTime': true,
      'url': {
        'height': 0,
        'data_size': 0,
        'uri': primary,
        'url_list': urls,
        'width': 0,
      },
      'createdAt': 0,
      'is_card': false,
      'msgHint': '',
      'aweType': 507,
      'version': version,
      'biz_type': bizType,
      if (lightInteraction.isNotEmpty)
        'extra': {'light_interaction': lightInteraction},
    };
  }

  static DouyinDynamicEmoji? tryParse(dynamic raw, {String category = ''}) {
    final map = _mapOf(raw);
    final name = _string(map['display_name'])?.trim() ?? '';
    if (name.isEmpty) return null;
    final staticUrl = _string(map['static_url']) ?? '';
    final animateUrl = _string(map['animate_url']) ?? '';
    if (staticUrl.isEmpty && animateUrl.isEmpty) return null;
    final extra = _mapOf(map['extra']);
    final light =
        _string(extra['light_interaction']) ??
        _string(map['light_interaction']) ??
        '';
    final width = _int(map['width']);
    final height = _int(map['height']);
    return DouyinDynamicEmoji(
      displayName: name,
      staticUrl: staticUrl,
      staticType: _string(map['static_type']) ?? '',
      animateUrl: animateUrl,
      animateType: _string(map['animate_type']) ?? '',
      width: width > 0 ? width : 100,
      height: height > 0 ? height : 100,
      resourceType: _int(map['resource_type']),
      version: _int(map['version']),
      bizType: _int(map['biz_type']),
      lightInteraction: light,
      category: category,
      visibleStartTime: _int(map['visible_start_time']),
      visibleEndTime: _int(map['visible_end_time']),
    );
  }

  /// 从策略配置接口返回中解析所有分类的动态表情。
  static List<DouyinDynamicEmoji> parseConfig(dynamic raw) {
    final root = _mapOf(raw);
    final configs = root['interactive_resource_config'];
    if (configs is! Map) return const [];
    final result = <DouyinDynamicEmoji>[];
    final seen = <String>{};
    for (final entry in configs.entries) {
      final category = '${entry.key}';
      final config = _mapOf(entry.value);
      final resources = config['interactive_resources'];
      if (resources is! List) continue;
      for (final item in resources) {
        final emoji = DouyinDynamicEmoji.tryParse(item, category: category);
        if (emoji == null || !seen.add(emoji.displayName)) continue;
        result.add(emoji);
      }
    }
    return result;
  }
}

/// 私信「收藏表情 / GIF 表情」分页。
class DouyinStickerPage {
  const DouyinStickerPage({
    required this.items,
    required this.nextCursor,
    required this.hasMore,
  });

  final List<DouyinSticker> items;
  final int nextCursor;
  final bool hasMore;
}

/// 私信里的收藏表情（`aweType=501`）或热门 GIF（`single_hey_can_id`）。
///
/// 字段参考 MyDouyin `internal/dy/im_sticker.go`：收藏来自
/// `im/resource/list/aggregation/`，GIF 来自 `im/resources/emoticon/trending`；
/// 发送时都是消息类型 5、内容里带 `url`（`{uri, url_list}`）与 `aweType=501`。
class DouyinSticker {
  const DouyinSticker({
    required this.name,
    required this.kind,
    this.id,
    this.gifId,
    this.packageId,
    this.idStr = '',
    this.animateType = '',
    this.resourceType = 0,
    this.width = 0,
    this.height = 0,
    this.animatedUri = '',
    this.animatedUrls = const [],
    this.staticUri = '',
    this.staticUrls = const [],
    this.outcomes = const [],
  });

  final String name;
  final DouyinStickerKind kind;

  /// 服务端原始 ID（可能是数字或字符串），发送时原样回传。
  final Object? id;
  final Object? gifId;
  final Object? packageId;
  final String idStr;
  final String animateType;
  final int resourceType;
  final int width;
  final int height;
  final String animatedUri;
  final List<String> animatedUrls;
  final String staticUri;
  final List<String> staticUrls;

  /// 互动表情（骰子 / 猜拳）可能一次返回多个结果图。
  final List<String> outcomes;

  bool get isUsable => name.isNotEmpty && previewUrl.isNotEmpty;

  String get previewUrl {
    for (final url in [...animatedUrls, ...staticUrls]) {
      if (url.startsWith('http')) return url;
    }
    for (final uri in [animatedUri, staticUri]) {
      if (uri.startsWith('http')) return uri;
    }
    return outcomes.isNotEmpty ? outcomes.first : '';
  }

  /// 生成 `/v1/message/send`（消息类型 5）的 content JSON。
  Map<String, Object?> toMessageContent() {
    final useAnimated = animatedUrls.isNotEmpty || animatedUri.isNotEmpty;
    final uri = useAnimated ? animatedUri : staticUri;
    final urls = useAnimated ? animatedUrls : staticUrls;
    final rawId = kind == DouyinStickerKind.gif ? (gifId ?? id) : id;
    final imageId = rawId is num || rawId is String ? rawId : 0;
    return {
      'display_name': name,
      'height': height,
      'width': width,
      'image_id': imageId,
      'image_type': animateType,
      'package_id': _stickerIdValue(packageId),
      'show_notice': false,
      'resource_type': resourceType,
      'updateConversationTime': true,
      'createdAt': 0,
      'is_card': false,
      'msgHint': '',
      'aweType': 501,
      'url': {'uri': uri, 'url_list': urls},
    };
  }

  static Object? _stickerIdValue(Object? value) {
    if (value is num || value is String) return value;
    return 0;
  }

  static DouyinSticker? tryParse(
    dynamic raw, {
    required DouyinStickerKind kind,
  }) {
    final map = _mapOf(raw);
    final name = (_string(map['display_name']) ?? _string(map['name']) ?? '')
        .trim();
    if (name.isEmpty) return null;
    final animated = _stickerUrlOf(map['animate_url']);
    final stat = _stickerUrlOf(map['static_url']);
    if (animated.urls.isEmpty &&
        animated.uri.isEmpty &&
        stat.urls.isEmpty &&
        stat.uri.isEmpty) {
      return null;
    }
    final outcomes = <String>[];
    final rawOutcomes = map['static_url_list'];
    if (rawOutcomes is List) {
      for (final item in rawOutcomes) {
        final urls = _stickerUrlOf(item);
        final url = urls.urls.isNotEmpty ? urls.urls.first : urls.uri;
        if (url.isNotEmpty) outcomes.add(url);
      }
    }
    var idStr = _string(map['id_str']) ?? '';
    if (idStr.isEmpty) idStr = _text(map['id']);
    return DouyinSticker(
      name: name,
      kind: kind,
      id: map['id'],
      gifId: map['single_hey_can_id'],
      packageId: map['origin_package_id'],
      idStr: idStr,
      animateType: _string(map['animate_type']) ?? '',
      resourceType: _int(map['resource_type']),
      width: _int(map['width']),
      height: _int(map['height']),
      animatedUri: animated.uri,
      animatedUrls: animated.urls,
      staticUri: stat.uri,
      staticUrls: stat.urls,
      outcomes: outcomes,
    );
  }

  /// 兼容两种表情地址写法：纯字符串，或 `{uri, url_list}`。
  static _StickerUrl _stickerUrlOf(Object? raw) {
    if (raw is String && raw.isNotEmpty) {
      return _StickerUrl(uri: raw, urls: [raw]);
    }
    if (raw is Map) {
      final uri = _text(raw['uri']);
      final urls = <String>[];
      final list = raw['url_list'];
      if (list is List) {
        for (final item in list) {
          if (item is String && item.isNotEmpty) urls.add(item);
        }
      }
      if (uri.isNotEmpty && urls.isEmpty) urls.add(uri);
      return _StickerUrl(uri: uri, urls: urls);
    }
    return const _StickerUrl();
  }
}

class _StickerUrl {
  const _StickerUrl({this.uri = '', this.urls = const []});

  final String uri;
  final List<String> urls;
}

enum DouyinStickerKind { favorite, gif }

/// 抖音私信消息。
class ImMessage {
  ImMessage({
    required this.serverId,
    required this.type,
    required this.sender,
    required this.createdMs,
    required this.content,
    this.secSender = '',
    BigInt? index,
    this.status = 0,
    this.clientId = '',
    this.ext = const {},
    this.senderName = '',
  }) : index = index ?? BigInt.zero;

  final BigInt serverId;

  /// 7 = 普通消息，content 里的 aweType 区分文字 / 表情 / 卡片。
  final int type;
  final BigInt sender;
  final int createdMs;
  final String content;
  final String secSender;
  final BigInt index;
  final int status;
  final String clientId;
  final Map<String, String> ext;
  final String senderName;

  bool get isSystem =>
      type == 1 || type == 1006 || ext['a:is_server'] == 'true';

  bool visibleTo(BigInt me) {
    if (status == 1 || type >= 50000) return false;
    if (me <= BigInt.zero) return true;
    final mine = '$me';
    final visible = ext['s:visible'] ?? '';
    if (visible.isNotEmpty) {
      return visible.split(',').contains(mine);
    }
    final invisible = ext['s:invisible'] ?? '';
    if (invisible.isNotEmpty) {
      return !invisible.split(',').contains(mine);
    }
    return true;
  }

  String get id => serverId > BigInt.zero ? '$serverId' : clientId;

  DateTime get createdAt => DateTime.fromMillisecondsSinceEpoch(
    createdMs == 0 ? DateTime.now().millisecondsSinceEpoch : createdMs,
  );

  Map<String, dynamic> get json {
    if (content.isEmpty) return const {};
    try {
      final decoded = jsonDecode(content);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } on FormatException {
      return const {};
    }
  }

  String? get text {
    final value = json['text'];
    return value is String ? value : null;
  }

  ImMessageBody get body {
    final data = json;
    final aweType = _int(data['aweType']);
    String urlOf(String key) {
      final raw = data[key];
      if (raw is Map) {
        final list = raw['url_list'];
        if (list is List && list.isNotEmpty) return '${list.first}';
      }
      return '';
    }

    int intOf(String key) => _int(data[key]);

    if (isSystem) {
      final text =
          _string(data['text']) ??
          _string(data['tips']) ??
          _string(data['hint_content']) ??
          '';
      return ImSystemBody(text.isEmpty ? '[系统消息]' : text);
    }
    if ((type == 7 || aweType == 700 || aweType == 0) &&
        data['text'] is String) {
      return ImTextBody(data['text'] as String);
    }
    if (aweType >= 500 && aweType <= 599) {
      return ImStickerBody(
        url: urlOf('url'),
        width: intOf('width'),
        height: intOf('height'),
      );
    }
    if (aweType >= 800 && aweType <= 803 || aweType == 10500) {
      return ImVideoBody(
        itemId: _string(data['itemId']) ?? '',
        cover: urlOf('cover_url').isEmpty
            ? urlOf('content_thumb')
            : urlOf('cover_url'),
        title: _string(data['content_title']) ?? '',
      );
    }
    if (aweType >= 2701 && aweType <= 2704) {
      final resource = data['resource_url'];
      var url = '';
      if (resource is Map) {
        for (final key in [
          'origin_url_list',
          'large_url_list',
          'medium_url_list',
          'url_list',
        ]) {
          final list = resource[key];
          if (list is List && list.isNotEmpty) {
            url = '${list.first}';
            break;
          }
        }
      }
      return ImImageBody(
        url: url,
        width: intOf('cover_width'),
        height: intOf('cover_height'),
      );
    }
    if (aweType == 100140) {
      final resources = data['locale_resources'];
      if (resources is List && resources.isNotEmpty) {
        final first = resources.first;
        if (first is Map) {
          final text = _string(first['text']) ?? '';
          if (text.isNotEmpty) return ImSystemBody(text);
        }
      }
      return const ImSystemBody('[群通知]');
    }
    final itemId = _string(data['itemId']) ?? '';
    if (itemId.isNotEmpty) {
      return ImVideoBody(
        itemId: itemId,
        cover: urlOf('cover_url').isEmpty
            ? urlOf('content_thumb')
            : urlOf('cover_url'),
        title: _string(data['content_title']) ?? '',
      );
    }
    final description =
        _string(data['description']) ?? _string(data['push_detail']);
    if (description != null && description.isNotEmpty) {
      return ImSystemBody(description);
    }
    final text = _string(data['text']);
    if (text != null && text.isNotEmpty) return ImTextBody(text);
    final tip = _string(data['tips']) ?? _string(data['hint_content']);
    if (tip != null && tip.isNotEmpty) return ImSystemBody(tip);
    // 续火花等特殊表情可能使用未知 aweType，但内容里仍带表情图片。
    final stickerUrl = urlOf('url');
    if (stickerUrl.isNotEmpty) {
      return ImStickerBody(
        url: stickerUrl,
        width: intOf('width'),
        height: intOf('height'),
      );
    }
    return ImUnsupportedBody(aweType);
  }

  String get preview => body.preview;

  ImMessage copyWith({String? senderName}) => ImMessage(
    serverId: serverId,
    type: type,
    sender: sender,
    createdMs: createdMs,
    content: content,
    secSender: secSender,
    index: index,
    status: status,
    clientId: clientId,
    ext: ext,
    senderName: senderName ?? this.senderName,
  );
}

/// 私信联系人资料。
///
/// 官方私信页通过 `im/user/info` 批量读取，其中 `remark_name` 是用户设置的备注。
class ImUserInfo {
  const ImUserInfo({
    required this.uid,
    required this.secUid,
    this.nickname = '',
    this.remarkName = '',
    this.avatar = '',
    this.followStatus = 0,
  });

  final String uid;
  final String secUid;
  final String nickname;
  final String remarkName;
  final String avatar;
  final int followStatus;

  bool get isUsable => uid.isNotEmpty || secUid.isNotEmpty;

  /// 有备注时优先显示备注，其次昵称。
  String get displayName => remarkName.isNotEmpty ? remarkName : nickname;

  static ImUserInfo? tryParse(Object? raw) {
    final map = _mapOf(raw);
    final uid = _text(map['uid'] ?? map['user_id']);
    final secUid = _string(map['sec_uid']) ?? '';
    if (uid.isEmpty && secUid.isEmpty) return null;
    return ImUserInfo(
      uid: uid,
      secUid: secUid,
      nickname: _string(map['nickname']) ?? '',
      remarkName: _string(map['remark_name']) ?? '',
      avatar: _avatarUrlOf(map),
      followStatus: _int(map['follow_status']),
    );
  }
}

/// 从通知块中提取作品 ID：兼容直接字段、嵌套 aweme 对象与 schema/网页链接。
String _noticeAwemeIdFrom(Map<String, dynamic> block) {
  String clean(Object? value) {
    final text = _text(value);
    return text == '0' ? '' : text;
  }

  for (final key in const ['aweme_id', 'item_id', 'video_id']) {
    final direct = clean(block[key]);
    if (direct.isNotEmpty) return direct;
  }
  for (final nestedKey in const [
    'aweme',
    'comment',
    'level1_comment',
    'reply_comment',
  ]) {
    final nested = _mapOf(block[nestedKey]);
    for (final key in const ['aweme_id', 'item_id', 'video_id']) {
      final value = clean(nested[key]);
      if (value.isNotEmpty) return value;
    }
  }
  for (final key in const [
    'schema_url',
    'work_url',
    'web_url',
    'share_url',
    'share_info',
  ]) {
    final raw = _text(block[key]);
    if (raw.isEmpty) continue;
    final parsed = Uri.tryParse(raw);
    final query = parsed?.queryParameters ?? const <String, String>{};
    for (final key in const ['aweme_id', 'item_id', 'video_id']) {
      final value = clean(query[key]);
      if (value.isNotEmpty) return value;
    }
    if (raw.contains('aweme/detail/') ||
        raw.contains('/video/') ||
        raw.contains('/note/')) {
      final match = RegExp(r'(\d{5,})').firstMatch(raw);
      if (match != null) return match.group(1)!;
    }
  }
  return '';
}

/// 通知中心的一条消息。
class DouyinNotice {
  const DouyinNotice({
    required this.id,
    required this.title,
    required this.content,
    required this.type,
    this.avatar = '',
    this.createdAt,
    this.userId = '',
    this.secUid = '',
    this.actorName = '',
    this.awemeId = '',
  });

  final String id;
  final String title;
  final String content;
  final int type;
  final String avatar;
  final DateTime? createdAt;
  final String userId;

  /// 触发通知的用户 sec_uid，用于点击通知进入作者主页。
  final String secUid;
  final String actorName;

  /// 评论 / @我 类通知可以顺手打开对应作品的评论区。
  bool get opensComments => type == 31 || type == 45;

  /// 通知关联的作品 ID；有点赞/评论类通知时可用于直接跳转到对应作品。
  final String awemeId;

  /// 解析 `notice_list_v2` 里的一条通知。
  ///
  /// 抖音把不同类型的数据放在不同子对象中：
  /// 41 点赞在 `digg`，31 评论在 `comment`，33 关注在 `follow`，45 @我在 `at`；
  /// 通用文案只放在 `general_notice`，且互动通知里通常为空，需要按类型拼装。
  factory DouyinNotice.fromJson(Map<String, dynamic> json) {
    final general = _mapOf(json['general_notice']);
    final digg = _mapOf(json['digg']);
    final comment = _mapOf(json['comment']);
    final follow = _mapOf(json['follow']);
    final at = _mapOf(json['at']);
    final type = _int(json['type']);

    var actor = const <String, dynamic>{};
    var title = _string(general['title']) ?? '';
    var content = _string(general['content']) ?? '';

    switch (type) {
      case 41:
        final fromUsers = digg['from_user'];
        if (fromUsers is List && fromUsers.isNotEmpty) {
          actor = _mapOf(fromUsers.first);
        }
        final likedComment = _mapOf(digg['comment']);
        if (content.isEmpty) {
          content = _firstText([digg['content'], likedComment['text']]);
        }
        if (title.isEmpty) {
          final merge = _int(digg['merge_count']) > 0
              ? _int(digg['merge_count'])
              : (fromUsers is List && fromUsers.isNotEmpty
                    ? fromUsers.length
                    : 1);
          final action = merge > 1 ? '等$merge人赞了你的评论' : '赞了你的评论';
          final name = _string(actor['nickname']) ?? '';
          title = name.isEmpty ? action : '$name $action';
        }
        break;
      case 31:
        final nested = _mapOf(comment['comment']);
        actor = _mapOf(nested['user']);
        if (content.isEmpty) {
          content = _firstText([
            nested['text'],
            _mapOf(comment['aweme'])['desc'],
          ]);
        }
        if (title.isEmpty) {
          title = _actorTitle(
            actor,
            comment['reply_comment'] is Map ? '回复了你的评论' : '评论了你的作品',
          );
        }
        break;
      case 33:
        actor = _mapOf(follow['from_user']);
        final followText = _string(follow['content']) ?? '';
        if (content.isEmpty && followText != '关注了你') content = followText;
        if (title.isEmpty) title = _actorTitle(actor, '关注了你');
        break;
      case 45:
        actor = _mapOf(at['user_info']);
        if (content.isEmpty) content = _string(at['content']) ?? '';
        if (title.isEmpty) title = _actorTitle(actor, '在评论中提到了你');
        break;
      default:
        actor = _mapOf(json['user']);
        if (content.isEmpty) {
          content = _firstText([
            digg['content'],
            _mapOf(digg['comment'])['text'],
            _mapOf(comment['comment'])['text'],
            follow['content'],
            at['content'],
          ]);
        }
        if (title.isEmpty) title = '抖音通知';
    }

    final timestamp = _int(json['create_time']);
    final nid = json['nid_str'];
    final id = nid is String && nid.isNotEmpty
        ? nid
        : _text(json['nid'] ?? json['notice_id'] ?? json['id']);
    // @我 通知的作品 ID 常放在 at 块的 schema_url（aweme://aweme/detail/<id>?cid=...）
    // 或 at.aweme_id / at.aweme.aweme_id 中，不再只查顶层与评论块。
    final atBlock = _mapOf(at);
    final awemeBlocks = switch (type) {
      45 => [
        atBlock,
        json,
        digg,
        comment,
        _mapOf(comment['comment']),
        _mapOf(comment['level1_comment']),
        _mapOf(comment['reply_comment']),
        general,
      ],
      31 => [
        comment,
        _mapOf(comment['comment']),
        _mapOf(comment['level1_comment']),
        _mapOf(comment['reply_comment']),
        json,
        digg,
        atBlock,
        general,
      ],
      41 => [digg, _mapOf(digg['comment']), json, comment, atBlock, general],
      _ => [json, digg, comment, atBlock, general],
    };
    var awemeId = '';
    for (final block in awemeBlocks) {
      awemeId = _noticeAwemeIdFrom(block);
      if (awemeId.isNotEmpty) break;
    }
    return DouyinNotice(
      id: id,
      title: title,
      content: content,
      type: type,
      avatar: _avatarUrlOf(actor),
      createdAt: timestamp > 0
          ? DateTime.fromMillisecondsSinceEpoch(timestamp * 1000)
          : null,
      userId: _text(actor['uid'] ?? actor['user_id']),
      secUid: _text(actor['sec_uid'] ?? actor['sec_user_id']),
      actorName: _string(actor['nickname']) ?? '',
      awemeId: awemeId,
    );
  }
}

/// 一页通知：`max_time` 作为下一页的翻页游标。
class NoticePage {
  const NoticePage({
    required this.items,
    required this.maxTime,
    required this.hasMore,
  });

  final List<DouyinNotice> items;
  final int maxTime;
  final bool hasMore;
}

String _actorTitle(Map<String, dynamic> actor, String action) {
  final name = _string(actor['nickname']) ?? '';
  return name.isEmpty ? '有人$action' : '$name $action';
}

String _avatarUrlOf(Map<String, dynamic> user) {
  for (final key in const [
    'avatar_thumb',
    'avatar_168x168',
    'avatar_larger',
    'avatar_300x300',
  ]) {
    final raw = user[key];
    if (raw is Map) {
      final list = raw['url_list'];
      if (list is List && list.isNotEmpty) return '${list.first}';
    }
  }
  return '';
}

Map<String, dynamic> _mapOf(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return value.map((key, item) => MapEntry('$key', item));
  }
  return const <String, dynamic>{};
}

String _firstText(Iterable<Object?> values) {
  for (final value in values) {
    final text = _string(value);
    if (text != null && text.isNotEmpty) return text;
  }
  return '';
}

String _text(Object? value) {
  if (value is String) return value;
  if (value is num) return '$value';
  return '';
}

int _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse('${value ?? ''}') ?? 0;
}

String? _string(Object? value) => value is String ? value : null;

/// 把消息整理为「最新在前」并去重。
///
/// 服务端分页没有保证顺序，聊天页使用倒序列表，因此必须先统一排序，
/// 否则打开会话时底部可能停留在多天前的消息上。
List<ImMessage> mergeMessagesNewestFirst(Iterable<ImMessage> messages) {
  final seen = <String>{};
  final result = <ImMessage>[];
  for (final message in messages) {
    final id = message.id;
    if (id.isNotEmpty && !seen.add(id)) continue;
    result.add(message);
  }
  result.sort((a, b) {
    final left = a.index;
    final right = b.index;
    if (left > BigInt.zero && right > BigInt.zero && left != right) {
      return right.compareTo(left);
    }
    final byTime = b.createdMs.compareTo(a.createdMs);
    return byTime != 0 ? byTime : right.compareTo(left);
  });
  return result;
}
