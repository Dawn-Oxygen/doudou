/// 直播间的公开聊天消息。
class LiveChatMessage {
  const LiveChatMessage({
    required this.id,
    required this.nickname,
    required this.content,
  });

  final String id;
  final String nickname;
  final String content;
}

/// 抖音直播间。
class LiveRoom {
  const LiveRoom({
    required this.id,
    required this.title,
    this.cover = '',
    this.nickname = '',
    this.avatar = '',
    this.webRid = '',
    this.viewers = 0,
    this.hlsUrl = '',
    this.flvUrl = '',
    this.hlsMap = const {},
    this.flvMap = const {},
    this.ownerSecUid = '',
    this.ownerUid = '',
    this.followStatus = 0,
    this.likeCount = 0,
  });

  final String id;
  final String title;
  final String cover;
  final String nickname;
  final String avatar;
  final String webRid;
  final int viewers;
  final String hlsUrl;
  final String flvUrl;
  final Map<String, String> hlsMap;
  final Map<String, String> flvMap;

  /// 主播的 sec_uid 与数字 uid；关注主播需要它们。
  final String ownerSecUid;
  final String ownerUid;

  /// 主播关注状态：0 未关注，1 已关注，2 互关（接口未返回时为 0）。
  final int followStatus;

  /// 直播间累计点赞数（接口未返回时为 0）。
  final int likeCount;

  bool get isUsable =>
      id.isNotEmpty && (hlsUrl.isNotEmpty || flvUrl.isNotEmpty);

  /// 按清晰度与协议偏好排列播放地址。
  List<String> streamUrls({String quality = 'auto', bool preferFlv = false}) {
    final flv = <String>[];
    final hls = <String>[];
    void add(List<String> target, String? url) {
      if (url == null || !url.startsWith('http') || target.contains(url)) {
        return;
      }
      target.add(url);
    }

    if (quality != 'auto') {
      add(flv, flvMap[quality]);
      add(hls, hlsMap[quality]);
    }
    add(flv, flvMap['HD1']);
    add(flv, flvUrl);
    for (final url in flvMap.values) {
      add(flv, url);
    }
    add(hls, hlsMap['HD1']);
    add(hls, hlsUrl);
    for (final url in hlsMap.values) {
      add(hls, url);
    }
    final primary = preferFlv ? flv : hls;
    final secondary = preferFlv ? hls : flv;
    final result = <String>[];
    final max = primary.length > secondary.length
        ? primary.length
        : secondary.length;
    for (var index = 0; index < max && result.length < 6; index++) {
      if (index < primary.length) add(result, primary[index]);
      if (index < secondary.length) add(result, secondary[index]);
    }
    return result;
  }

  factory LiveRoom.fromJson(Map<String, dynamic> json) {
    final owner = json['owner'];
    final ownerMap = owner is Map<String, dynamic>
        ? owner
        : const <String, dynamic>{};
    final stats = json['stats'];
    final statsMap = stats is Map<String, dynamic>
        ? stats
        : const <String, dynamic>{};
    final stream = json['stream_url'];
    final streamMap = stream is Map<String, dynamic>
        ? stream
        : const <String, dynamic>{};
    final hlsMap = _urlMap(streamMap['hls_pull_url_map']);
    final flvMap = _urlMap(streamMap['flv_pull_url']);
    return LiveRoom(
      id: _id(json['id_str']) ?? _id(json['id']) ?? '',
      title: '${json['title'] ?? ''}',
      cover:
          _firstUrl(json['cover']) ??
          _firstUrl(json['dynamic_cover']) ??
          _firstUrl(json['cover_url']) ??
          '',
      nickname: '${ownerMap['nickname'] ?? ''}',
      avatar: _firstUrl(ownerMap['avatar_thumb']) ?? '',
      webRid: '${ownerMap['web_rid'] ?? ''}',
      viewers: _int(statsMap['user_count'] ?? json['user_count']),
      hlsUrl: _pick(hlsMap) ?? '${streamMap['hls_pull_url'] ?? ''}',
      flvUrl: _pick(flvMap) ?? '${streamMap['rtmp_pull_url'] ?? ''}',
      hlsMap: hlsMap,
      flvMap: flvMap,
      ownerSecUid:
          _id(ownerMap['sec_uid']) ?? _id(ownerMap['sec_user_id']) ?? '',
      ownerUid: _id(ownerMap['id_str']) ?? _id(ownerMap['id']) ?? '',
      followStatus: _int(ownerMap['follow_status'] ?? json['follow_status']),
      likeCount: _int(statsMap['like_count'] ?? json['like_count']),
    );
  }

  static String? _id(Object? value) {
    if (value == null) return null;
    final text = '$value';
    return text.isEmpty ? null : text;
  }

  static String? _firstUrl(Object? value) {
    if (value is! Map) return null;
    final list = value['url_list'];
    if (list is List && list.isNotEmpty) {
      final first = list.first;
      if (first is String && first.isNotEmpty) return first;
    }
    return null;
  }

  static Map<String, String> _urlMap(Object? value) {
    if (value is! Map) return const {};
    final result = <String, String>{};
    for (final entry in value.entries) {
      final url = entry.value;
      if (url is String && url.startsWith('http')) {
        result['${entry.key}'] = url;
      }
    }
    return result;
  }

  static String? _pick(Map<String, String> map) {
    for (final key in const ['HD1', 'FULL_HD1', 'SD1', 'SD2', 'FULL_HD']) {
      final url = map[key];
      if (url != null && url.isNotEmpty) return url;
    }
    return map.values.isEmpty ? null : map.values.first;
  }

  static int _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? 0;
  }
}

/// 直播间礼物条目：`/webcast/gift/list/` 的精简解析。
class LiveGift {
  const LiveGift({
    required this.id,
    required this.name,
    required this.diamondCount,
    required this.iconUrl,
  });

  final String id;
  final String name;

  /// 礼物单价（抖币）。
  final int diamondCount;
  final String iconUrl;

  static LiveGift? tryParse(Object? json) {
    if (json is! Map) return null;
    final map = <String, dynamic>{
      for (final entry in json.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
    final id = '${map['id'] ?? map['gift_id'] ?? ''}';
    if (id.isEmpty || id == '0') return null;
    final icon = _iconOf(map['gift_icon'] ?? map['icon']);
    return LiveGift(
      id: id,
      name:
          '${map['name'] ?? map['gift_name'] ?? ''}'.isEmpty
          ? '礼物 $id'
          : '${map['name'] ?? map['gift_name']}',
      diamondCount: _int(map['diamond_count'] ?? map['price']),
      iconUrl: icon,
    );
  }

  static String _iconOf(Object? value) {
    if (value is Map) {
      final list = value['url_list'];
      if (list is List && list.isNotEmpty) return '${list.first}';
    }
    if (value is String) return value;
    return '';
  }

  static int _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? 0;
  }
}
