class RemoteCollection {
  const RemoteCollection({
    required this.id,
    required this.name,
    required this.count,
    required this.coverUrl,
    this.isPublic = true,
  });

  final String id;
  final String name;
  final int count;
  final String coverUrl;

  /// 是否公开收藏夹；接口未返回可见性字段时按公开处理。
  final bool isPublic;

  bool get isUsable => id.isNotEmpty;

  factory RemoteCollection.fromDouyin(Map<String, dynamic> json) {
    final info = _map(json['collects_info'] ?? json['collect'] ?? json['info']);
    final data = {...json, ...info};
    final rawSecret = data['secret'];
    final rawStatus = data['status'];
    final bool isPublic;
    if (rawSecret != null) {
      isPublic = _int(rawSecret) == 0;
    } else if (rawStatus != null) {
      // 抖音目录里的 status：1 视为私密（与网页端 secret=1 对应）。
      isPublic = _int(rawStatus) != 1;
    } else {
      isPublic = true;
    }
    return RemoteCollection(
      id: _text(
        data['collects_id_str'] ??
            data['collects_id'] ??
            data['collect_id'] ??
            data['collection_id'] ??
            data['cid'] ??
            data['id'],
      ),
      name: _text(
        data['collects_name'] ??
            data['collect_name'] ??
            data['collection_name'] ??
            data['name'] ??
            data['title'],
      ).ifEmpty('未命名收藏夹'),
      count: _int(
        data['total_number'] ??
            data['aweme_count'] ??
            data['item_count'] ??
            data['video_count'] ??
            data['count'] ??
            data['total'],
      ),
      coverUrl: _mediaUrl(
        data['collects_cover'] ??
            data['cover'] ??
            data['cover_url'] ??
            data['aweme_cover'] ??
            data['first_aweme_cover'],
      ),
      isPublic: isPublic,
    );
  }
}

extension _StringFallback on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}

String _mediaUrl(dynamic value) {
  if (value is String) return value;
  if (value is Map<String, dynamic>) {
    final direct = _text(value['url']);
    if (direct.isNotEmpty) return direct;
    return _mediaUrl(value['url_list'] ?? value['urls']);
  }
  if (value is List) {
    for (final item in value) {
      final url = _mediaUrl(item);
      if (url.isNotEmpty) return url;
    }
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
