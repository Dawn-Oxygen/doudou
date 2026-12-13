/// 视频弹幕。
///
/// `offsetTime` 是弹幕出现的时间点（毫秒），`diggCount` 为点赞数。
class Danmaku {
  const Danmaku({
    required this.id,
    required this.text,
    required this.offsetTime,
    this.diggCount = 0,
    this.score = 0,
  });

  final String id;
  final String text;

  /// 弹幕在视频中出现的时间点，单位毫秒。
  final int offsetTime;
  final int diggCount;
  final double score;

  static Danmaku? tryParse(dynamic raw) {
    final map = raw is Map<String, dynamic> ? raw : const <String, dynamic>{};
    final text = (map['text'] ?? '').toString().trim();
    if (text.isEmpty) return null;
    return Danmaku(
      id: (map['danmaku_id'] ?? '').toString(),
      text: text,
      offsetTime: _toInt(map['offset_time']),
      diggCount: _toInt(map['digg_count']),
      score: _toDouble(map['score']),
    );
  }

  static int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? 0;
  }

  static double _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse('${value ?? ''}') ?? 0;
  }
}

/// 一次弹幕拉取的结果。
class DanmakuPage {
  const DanmakuPage({required this.items, required this.total});

  final List<Danmaku> items;

  /// 接口上报的弹幕总量，可能大于本次返回的条数。
  final int total;

  bool get isEmpty => items.isEmpty;
}

/// 搜索联想词。
class SearchSuggestion {
  const SearchSuggestion({required this.keyword, this.position = 0});

  final String keyword;
  final int position;

  static SearchSuggestion? tryParse(dynamic raw) {
    final map = raw is Map<String, dynamic> ? raw : const <String, dynamic>{};
    final keyword = (map['content'] ?? map['keyword'] ?? '').toString().trim();
    if (keyword.isEmpty) return null;
    return SearchSuggestion(
      keyword: keyword,
      position: Danmaku._toInt(map['pos']),
    );
  }
}

/// 抖音表情（评论区常用）。
class DouyinEmoji {
  const DouyinEmoji({
    required this.name,
    required this.url,
    this.originUri = '',
  });

  /// 形如 `[微笑]` 的文本形式，可直接插入评论输入框。
  final String name;
  final String url;
  final String originUri;

  /// 互动类表情（动作、手势、礼物、表情包等）。
  ///
  /// 抖音官方表情库里除黄脸表情外的都是互动/表情包类表情，
  /// 这里用黄脸表情黑名单反推，接口新增互动表情时会自动归入。
  bool get isSpecial => !_faceNames.contains(name);

  /// 黄脸表情名单；其余图片一律视为互动表情。
  static const _faceNames = <String>{
    '[微笑]',
    '[色]',
    '[发呆]',
    '[酷拽]',
    '[抠鼻]',
    '[流泪]',
    '[捂脸]',
    '[发怒]',
    '[呲牙]',
    '[尬笑]',
    '[害羞]',
    '[调皮]',
    '[舔屏]',
    '[看]',
    '[尴尬流汗]',
    '[星星眼]',
    '[杀马特]',
    '[黄脸干杯]',
    '[热化了]',
    '[黄脸祈祷]',
    '[懵]',
    '[无语流汗]',
    '[哭哭]',
    '[灵机一动]',
    '[打脸]',
    '[大笑]',
    '[机智]',
    '[闭嘴]',
    '[哈欠]',
    '[震惊]',
    '[晕]',
    '[衰]',
    '[困]',
    '[疑问]',
    '[泣不成声]',
    '[大金牙]',
    '[偷笑]',
    '[石化]',
    '[思考]',
    '[吐血]',
    '[可怜]',
    '[嘘]',
    '[撇嘴]',
    '[笑哭]',
    '[奸笑]',
    '[得意]',
    '[憨笑]',
    '[坏笑]',
    '[抓狂]',
    '[泪奔]',
    '[钱]',
    '[恐惧]',
    '[愉快]',
    '[快哭了]',
    '[翻白眼]',
    '[我想静静]',
    '[委屈]',
    '[鄙视]',
    '[绝望的凝视]',
    '[不失礼貌的微笑]',
    '[裂开]',
    '[吐舌]',
    '[呆无辜]',
    '[白眼]',
    '[黑脸]',
    '[冷漠]',
    '[皱眉]',
    '[擦汗]',
    '[红脸]',
    '[做鬼脸]',
    '[如花]',
    '[吐]',
    '[惊喜]',
    '[惊恐]',
    '[囧]',
    '[难过]',
    '[斜眼]',
    '[阴险]',
    '[悠闲]',
    '[咒骂]',
    '[敢怒不敢言]',
    '[求求了]',
    '[眼含热泪]',
    '[叹气]',
    '[好开心]',
    '[不是吧]',
    '[噢买尬]',
    '[宕机]',
    '[苦涩]',
    '[逞强落泪]',
    '[求机位-黄脸]',
    '[求机位3]',
    '[愤怒]',
    '[大哭]',
    '[吐彩虹]',
    '[嘿哈]',
  };

  static DouyinEmoji? tryParse(dynamic raw) {
    final map = raw is Map<String, dynamic> ? raw : const <String, dynamic>{};
    final name = (map['display_name'] ?? '').toString().trim();
    if (name.isEmpty) return null;
    final emojiUrl = map['emoji_url'];
    final urlList = emojiUrl is Map<String, dynamic>
        ? emojiUrl['url_list']
        : null;
    final url = urlList is List && urlList.isNotEmpty
        ? urlList.first.toString()
        : '';
    if (url.isEmpty) return null;
    return DouyinEmoji(
      name: name,
      url: url,
      originUri: (map['origin_uri'] ?? '').toString(),
    );
  }
}
