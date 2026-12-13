import 'video_post.dart';

/// 抖音话题（challenge）的公开资料，匿名会话即可读取。
class TopicInfo {
  const TopicInfo({
    required this.id,
    required this.name,
    required this.description,
    required this.viewCount,
    required this.userCount,
    required this.coverUrl,
    required this.webUrl,
  });

  final String id;
  final String name;
  final String description;
  final int viewCount;
  final int userCount;
  final String coverUrl;
  final String webUrl;

  bool get isUsable => id.isNotEmpty && name.isNotEmpty;

  factory TopicInfo.fromDouyin(Map<String, dynamic> json) {
    final id = _text(
      json['cid'] ?? json['ch_id'] ?? json['challenge_id'] ?? json['id_str'],
    );
    return TopicInfo(
      id: id,
      name: _text(json['cha_name'] ?? json['challenge_name'] ?? json['title']),
      description: _text(json['desc'] ?? json['description']),
      viewCount: _int(json['view_count']),
      userCount: _int(json['user_count']),
      coverUrl: mediaUrl(
        json['hashtag_profile'] ?? json['banner_list'] ?? json['cover'],
      ),
      webUrl: id.isEmpty ? '' : 'https://www.douyin.com/hashtag/$id',
    );
  }
}

String _text(dynamic value) => value?.toString() ?? '';

int _int(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}
