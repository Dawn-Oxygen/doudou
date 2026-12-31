class VideoAuthor {
  const VideoAuthor({
    required this.id,
    required this.nickname,
    required this.avatarUrl,
    this.uid = '',
    this.uniqueId = '',
    this.followStatus = 0,
    this.verified = false,
    this.signature = '',
    this.webUrl = '',
    this.followerCount = 0,
    this.followingCount = 0,
    this.totalLikes = 0,
    this.contentCount = 0,
  });

  final String id;
  final String nickname;
  final String avatarUrl;

  /// 数字 user_id；关注接口只接受它，写入时无需再查主页。
  final String uid;

  /// 登录用户对该作者的关注状态：0 未关注，1 已关注，2 互关。
  final int followStatus;
  final String uniqueId;
  final bool verified;
  final String signature;
  final String webUrl;
  final int followerCount;
  final int followingCount;
  final int totalLikes;
  final int contentCount;

  factory VideoAuthor.fromDouyin(Map<String, dynamic> json) {
    final stats = _map(json['stats']);
    final secUid = _text(json['sec_uid'] ?? json['sec_user_id']);
    final uid = _text(json['uid'] ?? json['user_id']);
    final authorId = secUid.isNotEmpty ? secUid : uid;
    final nickname = _text(json['nickname']);
    final webUrl = _text(json['web_url']);
    return VideoAuthor(
      id: authorId,
      uid: uid,
      nickname: nickname.isEmpty ? '抖音用户' : nickname,
      followStatus: _int(json['follow_status']),
      avatarUrl: mediaUrl(
        json['avatar_thumb'] ??
            json['avatar_medium'] ??
            json['avatar_larger'] ??
            json['avatar'],
      ),
      uniqueId: _text(json['unique_id'] ?? json['short_id']),
      verified:
          _text(json['custom_verify']).isNotEmpty ||
          _text(json['enterprise_verify_reason']).isNotEmpty,
      signature: _text(json['signature']),
      webUrl: webUrl.isNotEmpty
          ? webUrl
          : (authorId.isEmpty ? '' : 'https://www.douyin.com/user/$authorId'),
      followerCount: _int(json['follower_count'] ?? stats['follower_count']),
      followingCount: _int(json['following_count'] ?? stats['following_count']),
      totalLikes: _int(json['total_favorited'] ?? stats['total_digg']),
      contentCount: _int(json['aweme_count'] ?? stats['aweme_count']),
    );
  }

  bool get isUsable => id.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'id': id,
    'nickname': nickname,
    'avatarUrl': avatarUrl,
    'uid': uid,
    'uniqueId': uniqueId,
    'verified': verified,
    'signature': signature,
    'webUrl': webUrl,
    'followerCount': followerCount,
    'followingCount': followingCount,
    'totalLikes': totalLikes,
    'contentCount': contentCount,
  };

  factory VideoAuthor.fromSnapshot(Map<String, dynamic> json) {
    return VideoAuthor(
      id: _text(json['id']),
      nickname: _text(json['nickname']),
      avatarUrl: _text(json['avatarUrl']),
      uid: _text(json['uid']),
      uniqueId: _text(json['uniqueId']),
      verified: json['verified'] == true,
      signature: _text(json['signature']),
      webUrl: _text(json['webUrl']),
      followerCount: _int(json['followerCount']),
      followingCount: _int(json['followingCount']),
      totalLikes: _int(json['totalLikes']),
      contentCount: _int(json['contentCount']),
    );
  }
}

class VideoTag {
  const VideoTag({required this.id, required this.name});

  final String id;
  final String name;

  bool get isUsable => id.isNotEmpty && name.isNotEmpty;

  factory VideoTag.fromDouyin(Map<String, dynamic> json) {
    return VideoTag(
      id: _text(json['hashtag_id'] ?? json['cid'] ?? json['tag_id']),
      name: _text(json['hashtag_name']),
    );
  }

  Map<String, dynamic> toJson() => {'id': id, 'name': name};

  factory VideoTag.fromSnapshot(Map<String, dynamic> json) {
    return VideoTag(id: _text(json['id']), name: _text(json['name']));
  }
}

class VideoPost {
  const VideoPost({
    required this.id,
    required this.description,
    required this.author,
    required this.coverUrl,
    required this.videoUrl,
    required this.webUrl,
    required this.likeCount,
    required this.commentCount,
    required this.shareCount,
    required this.collectCount,
    required this.duration,
    this.kind = 'video',
    this.playUrls = const [],
    this.videoSources = const [],
    this.images = const [],
    this.createdAt,
    this.musicTitle = '',
    this.musicId = '',
    this.musicAuthor = '',
    this.musicCoverUrl = '',
    this.tags = const [],
    this.hashtags = const [],
    this.location = '',
    this.liked = false,
    this.saved = false,
    this.awemeType = 0,
    this.coverWidth = 0,
    this.coverHeight = 0,
  });

  final String id;
  final String description;
  final VideoAuthor author;
  final String coverUrl;
  final String videoUrl;
  final String webUrl;
  final int likeCount;
  final int commentCount;
  final int shareCount;
  final int collectCount;
  final Duration duration;
  final String kind;
  final List<String> playUrls;

  /// 按码率档位整理的清晰度列表（来自接口 `video.bit_rate`），用于下载时选择清晰度。
  final List<VideoSource> videoSources;
  final List<String> images;
  final DateTime? createdAt;
  final String musicTitle;
  final String musicId;
  final String musicAuthor;
  final String musicCoverUrl;
  final List<String> tags;
  final List<VideoTag> hashtags;
  final String location;

  /// 当前登录用户是否已点赞（接口字段 `user_digged`）。
  final bool liked;

  /// 当前登录用户是否已收藏（接口字段 `collect_stat`）。
  final bool saved;

  /// 接口返回的 `aweme_type`（0 普通视频 / 68 图文等）。
  ///
  /// 收藏接口要求传作品真实类型，不能把非图文作品一律写成 0。
  final int awemeType;

  /// 封面 / 首图的原始像素尺寸；接口未返回时为 0。
  final int coverWidth;
  final int coverHeight;

  /// 封面宽高比（宽 / 高），用于双栏瀑布流按比例预先确定卡片高度。
  double get coverAspectRatio {
    if (coverWidth > 0 && coverHeight > 0) {
      return (coverWidth / coverHeight).clamp(0.56, 1.4).toDouble();
    }
    return 0.75;
  }

  bool get isImagePost =>
      kind == 'images' || (videoUrl.isEmpty && images.isNotEmpty);

  /// 收藏接口使用的 `aweme_type`：优先服务端原值，缺省按图文/视频兜底。
  int get collectAwemeType =>
      awemeType != 0 ? awemeType : (isImagePost ? 68 : 0);

  bool get hasPlayableMedia => videoUrl.isNotEmpty || images.isNotEmpty;

  factory VideoPost.fromDouyin(Map<String, dynamic> json) {
    final video = _map(json['video']);
    final stats = _map(json['statistics']);
    final music = _map(json['music']);
    final id = _text(json['aweme_id'] ?? json['awemeId']);
    final images = (json['images'] is List ? json['images'] as List : const [])
        .map(mediaUrl)
        .where((url) => url.isNotEmpty)
        .toList(growable: false);
    final isImage = images.isNotEmpty || _int(json['aweme_type']) == 68;
    final cover = _firstUrl([
      video['cover'],
      video['origin_cover'],
      video['dynamic_cover'],
      images.isNotEmpty ? images.first : null,
    ]);
    final createdSeconds = _int(json['create_time']);
    final poi = _map(json['poi_info']);
    final tags =
        (json['text_extra'] is List ? json['text_extra'] as List : const [])
            .map((item) => _text(_map(item)['hashtag_name']))
            .where((tag) => tag.isNotEmpty)
            .toList(growable: false);
    final hashtags = <VideoTag>[];
    final seenTopics = <String>{};
    for (final raw
        in json['text_extra'] is List ? json['text_extra'] as List : const []) {
      final tag = VideoTag.fromDouyin(_map(raw));
      if (!tag.isUsable) continue;
      if (seenTopics.add(tag.id)) hashtags.add(tag);
    }
    final playUrls = _playUrls(video);
    final videoSources = _videoSources(video);
    var coverWidth = _int(video['width']);
    var coverHeight = _int(video['height']);
    final rawImages = json['images'] is List
        ? json['images'] as List
        : const [];
    if ((coverWidth <= 0 || coverHeight <= 0) && rawImages.isNotEmpty) {
      final first = _map(rawImages.first);
      coverWidth = _int(first['width']);
      coverHeight = _int(first['height']);
    }
    return VideoPost(
      id: id,
      description: _text(json['desc'] ?? json['description']),
      author: VideoAuthor.fromDouyin(_map(json['author'])),
      coverUrl: cover,
      videoUrl: playUrls.isNotEmpty ? playUrls.first : _videoUrl(video),
      playUrls: playUrls,
      videoSources: videoSources,
      kind: isImage ? 'images' : 'video',
      images: images,
      createdAt: createdSeconds > 0
          ? DateTime.fromMillisecondsSinceEpoch(createdSeconds * 1000)
          : null,
      webUrl: isImage
          ? 'https://www.douyin.com/note/$id'
          : 'https://www.douyin.com/video/$id',
      likeCount: _int(stats['digg_count']),
      commentCount: _int(stats['comment_count']),
      shareCount: _int(stats['share_count']),
      collectCount: _int(stats['collect_count']),
      duration: Duration(
        milliseconds: _int(video['duration'] ?? json['duration']),
      ),
      musicTitle: _text(music['title']),
      musicId: _text(music['id_str'] ?? music['id'] ?? music['music_id']),
      musicAuthor: _text(music['author'] ?? music['owner_nickname']),
      musicCoverUrl: _firstUrl([
        music['cover_large'],
        music['cover_medium'],
        music['cover_thumb'],
        music['cover'],
      ]),
      tags: tags,
      hashtags: hashtags,
      location: _text(poi['poi_name'] ?? _map(json['location'])['name']),
      liked: _int(json['user_digged']) == 1,
      saved: _int(json['collect_stat']) == 1,
      awemeType: _awemeTypeOf(json, isImage),
      coverWidth: coverWidth,
      coverHeight: coverHeight,
    );
  }

  /// 归一化详情/分页接口里偶尔出现的嵌套包裹。
  static VideoPost? tryParse(dynamic json) {
    if (json is! Map<String, dynamic>) return null;
    final nested =
        json['aweme_detail'] ??
        json['aweme'] ??
        json['aweme_info'] ??
        json['item'];
    if (nested is Map<String, dynamic>) return VideoPost.fromDouyin(nested);
    return VideoPost.fromDouyin(json);
  }

  String get shareText => '$description\n$webUrl';

  Map<String, dynamic> toJson() => {
    'id': id,
    'description': description,
    'author': author.toJson(),
    'coverUrl': coverUrl,
    'videoUrl': videoUrl,
    'playUrls': playUrls,
    'videoSources': videoSources
        .map((source) => source.toJson())
        .toList(growable: false),
    'webUrl': webUrl,
    'likeCount': likeCount,
    'commentCount': commentCount,
    'shareCount': shareCount,
    'collectCount': collectCount,
    'durationMs': duration.inMilliseconds,
    'kind': kind,
    'images': images,
    'createdAt': createdAt?.millisecondsSinceEpoch,
    'musicTitle': musicTitle,
    'musicId': musicId,
    'musicAuthor': musicAuthor,
    'musicCoverUrl': musicCoverUrl,
    'tags': tags,
    'hashtags': hashtags.map((tag) => tag.toJson()).toList(growable: false),
    'location': location,
    'awemeType': awemeType,
    'coverWidth': coverWidth,
    'coverHeight': coverHeight,
  };

  factory VideoPost.fromSnapshot(Map<String, dynamic> json) {
    final createdMs = _int(json['createdAt']);
    return VideoPost(
      id: _text(json['id']),
      description: _text(json['description']),
      author: VideoAuthor.fromSnapshot(_map(json['author'])),
      coverUrl: _text(json['coverUrl']),
      videoUrl: _text(json['videoUrl']),
      playUrls: (json['playUrls'] is List ? json['playUrls'] as List : const [])
          .map(_text)
          .where((url) => url.isNotEmpty)
          .toList(growable: false),
      videoSources:
          (json['videoSources'] is List
                  ? json['videoSources'] as List
                  : const [])
              .whereType<Map<String, dynamic>>()
              .map(VideoSource.fromJson)
              .where((source) => source.url.isNotEmpty)
              .toList(growable: false),
      webUrl: _text(json['webUrl']),
      likeCount: _int(json['likeCount']),
      commentCount: _int(json['commentCount']),
      shareCount: _int(json['shareCount']),
      collectCount: _int(json['collectCount']),
      duration: Duration(milliseconds: _int(json['durationMs'])),
      kind: _text(json['kind']).isEmpty ? 'video' : _text(json['kind']),
      images: (json['images'] is List ? json['images'] as List : const [])
          .map(_text)
          .where((url) => url.isNotEmpty)
          .toList(growable: false),
      createdAt: createdMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(createdMs)
          : null,
      musicTitle: _text(json['musicTitle']),
      musicId: _text(json['musicId']),
      musicAuthor: _text(json['musicAuthor']),
      musicCoverUrl: _text(json['musicCoverUrl']),
      tags: (json['tags'] is List ? json['tags'] as List : const [])
          .map(_text)
          .where((tag) => tag.isNotEmpty)
          .toList(growable: false),
      hashtags: (json['hashtags'] is List ? json['hashtags'] as List : const [])
          .map((tag) => VideoTag.fromSnapshot(_map(tag)))
          .where((tag) => tag.isUsable)
          .toList(growable: false),
      location: _text(json['location']),
      awemeType: _int(json['awemeType']),
      coverWidth: _int(json['coverWidth']),
      coverHeight: _int(json['coverHeight']),
    );
  }
}

int _awemeTypeOf(Map<String, dynamic> json, bool isImage) {
  final raw = _int(json['aweme_type'] ?? json['awemeType']);
  if (raw != 0) return raw;
  return isImage ? 68 : 0;
}

class CommentTextExtra {
  const CommentTextExtra({
    required this.start,
    required this.end,
    this.type = 0,
    this.emojiUrl = '',
    this.emojiText = '',
  });

  final int start;
  final int end;
  final int type;
  final String emojiUrl;
  final String emojiText;

  bool get isEmoji => type == 4 && emojiUrl.isNotEmpty;

  factory CommentTextExtra.fromDouyin(Map<String, dynamic> json) {
    final emoji = _map(json['emoji']);
    return CommentTextExtra(
      start: _int(json['start']),
      end: _int(json['end']),
      type: _int(json['type']),
      emojiUrl: _firstUrl([
        emoji['emoji_url'],
        emoji['url_list'],
        json['emoji_url'],
      ]),
      emojiText: _text(emoji['emoji_text']),
    );
  }
}

class PostComment {
  const PostComment({
    required this.id,
    required this.text,
    required this.author,
    required this.likeCount,
    required this.replyCount,
    required this.createdAt,
    this.parentId = '',
    this.ipLabel = '',
    this.textExtra = const [],
    this.imageUrl = '',
    this.stickerUrl = '',
    this.stickerStaticUrl = '',
    this.liked = false,
  });

  final String id;
  final String text;
  final VideoAuthor author;
  final int likeCount;
  final int replyCount;
  final DateTime? createdAt;
  final String parentId;
  final String ipLabel;
  final List<CommentTextExtra> textExtra;
  final String imageUrl;
  final String stickerUrl;
  final String stickerStaticUrl;

  /// 当前登录用户是否已给这条评论/回复点赞（接口字段 `user_digged`）。
  final bool liked;

  factory PostComment.fromDouyin(Map<String, dynamic> json) {
    final createdSeconds = _int(json['create_time']);
    final commentImage = _map(json['comment_image']);
    final sticker = json['sticker'] is Map<String, dynamic>
        ? _map(json['sticker'])
        : _map(commentImage['sticker']);
    final imageList = json['image_list'] is List
        ? json['image_list'] as List
        : const [];
    final firstImage = imageList.isEmpty ? null : _map(imageList.first);
    return PostComment(
      id: _text(json['cid'] ?? json['comment_id']),
      text: _text(json['text'] ?? json['content']),
      author: VideoAuthor.fromDouyin(_map(json['user'] ?? json['author'])),
      likeCount: _int(json['digg_count'] ?? json['like_count']),
      replyCount: _int(json['reply_comment_total'] ?? json['reply_count']),
      createdAt: createdSeconds > 0
          ? DateTime.fromMillisecondsSinceEpoch(createdSeconds * 1000)
          : null,
      parentId: _text(json['reply_id'] ?? json['parent_id']),
      ipLabel: _text(json['ip_label']),
      textExtra:
          (json['text_extra'] is List ? json['text_extra'] as List : const [])
              .map((item) => CommentTextExtra.fromDouyin(_map(item)))
              .where((extra) => extra.end > extra.start)
              .toList(growable: false),
      imageUrl:
          mediaUrl(commentImage['origin_url'] ?? commentImage['image_url'])
              .ifEmpty(
                _firstUrl([
                  firstImage?['origin_url'],
                  firstImage?['image_url'],
                  firstImage?['url_list'],
                  commentImage['url_list'],
                  json['image_url'],
                ]),
              ),
      stickerUrl: _firstUrl([
        sticker['sticker_url'],
        sticker['sticker_url_list'],
        sticker['url'],
        sticker['url_list'],
        sticker['origin_url'],
        sticker['origin_url_list'],
        commentImage['sticker_url'],
        firstImage?['sticker_url'],
        json['sticker_url'],
      ]),
      stickerStaticUrl: _firstUrl([
        sticker['static_url'],
        sticker['static_url_list'],
        commentImage['static_url'],
        json['static_url'],
      ]),
      liked: _int(json['user_digged']) != 0,
    );
  }
}

extension _StringFallback on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}

class MusicInfo {
  const MusicInfo({
    required this.id,
    required this.title,
    required this.author,
    required this.coverUrl,
    required this.duration,
    required this.webUrl,
    required this.contentCount,
    this.isOriginal = false,
  });

  final String id;
  final String title;
  final String author;
  final String coverUrl;
  final Duration duration;
  final String webUrl;
  final int contentCount;
  final bool isOriginal;

  factory MusicInfo.fromDouyin(Map<String, dynamic> json) {
    final id = _text(json['id_str'] ?? json['id'] ?? json['music_id']);
    return MusicInfo(
      id: id,
      title: _text(json['title']).isEmpty ? '未知音乐' : _text(json['title']),
      author: _text(json['author'] ?? json['owner_nickname']),
      coverUrl: _firstUrl([
        json['cover_large'],
        json['cover_medium'],
        json['cover_thumb'],
        json['cover'],
      ]),
      duration: Duration(milliseconds: _int(json['duration'])),
      webUrl: _text(json['web_url']).isEmpty
          ? 'https://www.douyin.com/music/$id'
          : _text(json['web_url']),
      contentCount: _int(json['user_count'] ?? json['content_count']),
      isOriginal: json['is_original'] == true || json['original'] == true,
    );
  }
}

String mediaUrl(dynamic value) {
  if (value is String) return value;
  if (value is Map<String, dynamic>) {
    final direct = _text(value['url']);
    if (direct.isNotEmpty) return direct;
    return mediaUrl(value['url_list'] ?? value['urls']);
  }
  if (value is List) {
    for (final item in value) {
      final url = mediaUrl(item);
      if (url.isNotEmpty) return url;
    }
  }
  return '';
}

String formatCount(int value) {
  if (value >= 100000000) {
    final text = (value / 100000000).toStringAsFixed(
      value >= 10000000000 ? 0 : 1,
    );
    return '${text.replaceAll('.0', '')}亿';
  }
  if (value >= 10000) {
    final text = (value / 10000).toStringAsFixed(value >= 100000 ? 0 : 1);
    return '${text.replaceAll('.0', '')}万';
  }
  return value.toString();
}

String formatDuration(Duration value) {
  final minutes = value.inMinutes.toString().padLeft(2, '0');
  final seconds = (value.inSeconds % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

String formatRelativeTime(DateTime? time) {
  if (time == null) return '';
  final local = time.toLocal();
  final diff = DateTime.now().difference(local);
  if (diff.inMinutes < 1) return '刚刚';
  if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
  if (diff.inDays < 1) return '${diff.inHours} 小时前';
  if (diff.inDays < 30) return '${diff.inDays} 天前';
  if (local.year == DateTime.now().year) {
    return '${local.month}月${local.day}日';
  }
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
}

/// 从“2026-11-21 18:45:22”这类接口时间中取出 HH:mm，无法解析时返回 null。
String? formatClock(String value) {
  final parts = value.trim().split(' ');
  if (parts.length != 2) return null;
  final clock = parts[1].split(':');
  if (clock.length < 2) return null;
  final hour = int.tryParse(clock[0]);
  final minute = int.tryParse(clock[1]);
  if (hour == null || minute == null) return null;
  return '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}

String _videoUrl(Map<String, dynamic> video) {
  final direct = _firstPlayableUrl([
    video['play_addr'],
    video['play_addr_h264'],
    video['play_addr_265'],
  ]);
  if (direct.isNotEmpty) return direct;
  final bitRate = video['bit_rate'];
  if (bitRate is List) {
    for (final item in bitRate) {
      final url = _preferredPlayUrl(_map(item)['play_addr']);
      if (url.isNotEmpty) return url;
    }
  }
  return mediaUrl(video['download_addr']);
}

/// 收集所有可尝试的播放地址：接口地址优先，其余作为 CDN 备选。
List<String> _playUrls(Map<String, dynamic> video) {
  final urls = <String>[];
  final seen = <String>{};
  final addresses = <dynamic>[
    video['play_addr'],
    video['play_addr_h264'],
    video['play_addr_265'],
    video['play_addr_256'],
  ];
  final bitRate = video['bit_rate'];
  if (bitRate is List) {
    for (final item in bitRate) {
      addresses.add(_map(item)['play_addr']);
    }
  }
  for (final address in addresses) {
    if (address is! Map<String, dynamic>) continue;
    final list = address['url_list'];
    if (list is! List) continue;
    for (final item in list) {
      final url = _text(item);
      if (url.isNotEmpty && seen.add(url)) urls.add(url);
    }
  }
  urls.sort((a, b) {
    final aPlay = a.contains('/aweme/v1/play/');
    final bPlay = b.contains('/aweme/v1/play/');
    if (aPlay == bPlay) return 0;
    return aPlay ? -1 : 1;
  });
  return List.unmodifiable(urls);
}

/// 视频的一档清晰度：档位名 + 可直接下载的播放地址。
class VideoSource {
  const VideoSource({required this.label, required this.url, this.bitRate = 0});

  final String label;
  final String url;
  final int bitRate;

  Map<String, dynamic> toJson() => {
    'label': label,
    'url': url,
    'bitRate': bitRate,
  };

  factory VideoSource.fromJson(Map<String, dynamic> json) => VideoSource(
    label: _text(json['label']),
    url: _text(json['url']),
    bitRate: _int(json['bitRate']),
  );
}

/// 解析 `bit_rate` 里的多档清晰度；同名档位只保留码率最高的一条。
List<VideoSource> _videoSources(Map<String, dynamic> video) {
  final bitRate = video['bit_rate'];
  if (bitRate is! List) return const [];
  final byLabel = <String, VideoSource>{};
  for (final raw in bitRate) {
    final item = _map(raw);
    final url = _preferredPlayUrl(item['play_addr']);
    if (url.isEmpty) continue;
    final rate = _int(item['bit_rate']);
    final gear = _text(item['gear_name']).toLowerCase();
    final label = _qualityLabel(gear, rate);
    final existing = byLabel[label];
    if (existing == null || rate > existing.bitRate) {
      byLabel[label] = VideoSource(label: label, url: url, bitRate: rate);
    }
  }
  final list = byLabel.values.toList()
    ..sort((a, b) => b.bitRate.compareTo(a.bitRate));
  return List.unmodifiable(list);
}

String _qualityLabel(String gear, int rate) {
  if (gear.contains('4k') || gear.contains('2160')) return '超清 4K';
  if (gear.contains('1080')) return '超清 1080P';
  if (gear.contains('720')) return '高清 720P';
  if (gear.contains('540')) return '标清 540P';
  if (gear.contains('480')) return '流畅 480P';
  return rate > 0 ? '${(rate / 1000).round()} kbps' : '默认清晰度';
}

String _firstPlayableUrl(List<dynamic> values) {
  for (final value in values) {
    final url = _preferredPlayUrl(value);
    if (url.isNotEmpty) return url;
  }
  return '';
}

/// 预签名的 CDN 直链带防盗链，缺少抖音 Referer 时会返回 403；
/// `aweme/v1/play/` 会按请求重新签发可播放地址，优先使用它。
String _preferredPlayUrl(dynamic value) {
  if (value is Map<String, dynamic>) {
    final urls = value['url_list'];
    if (urls is List) {
      for (final item in urls) {
        final url = _text(item);
        if (url.contains('/aweme/v1/play/')) return url;
      }
    }
  }
  return mediaUrl(value);
}

String _firstUrl(List<dynamic> values) {
  for (final value in values) {
    final url = mediaUrl(value);
    if (url.isNotEmpty) return url;
  }
  return '';
}

Map<String, dynamic> _map(dynamic value) {
  return value is Map<String, dynamic> ? value : <String, dynamic>{};
}

String _text(dynamic value) => value?.toString() ?? '';

int _int(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}
