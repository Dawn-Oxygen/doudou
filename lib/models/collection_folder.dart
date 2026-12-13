class CollectionFolder {
  const CollectionFolder({
    required this.id,
    required this.name,
    this.postIds = const [],
  });

  final String id;
  final String name;
  final List<String> postIds;

  CollectionFolder copyWith({String? name, List<String>? postIds}) {
    return CollectionFolder(
      id: id,
      name: name ?? this.name,
      postIds: postIds ?? this.postIds,
    );
  }

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'postIds': postIds};

  factory CollectionFolder.fromJson(Map<String, dynamic> json) {
    return CollectionFolder(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      postIds: (json['postIds'] is List ? json['postIds'] as List : const [])
          .map((id) => id.toString())
          .where((id) => id.isNotEmpty)
          .toList(growable: false),
    );
  }
}
