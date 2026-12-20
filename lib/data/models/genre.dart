/// 流派聚合条目(来自 `GET /rest/api/v1/genres`,全库按歌曲数倒序)。
class GenreItem {
  const GenreItem({
    required this.id,
    required this.name,
    required this.songCount,
  });

  final String id;
  final String name;
  final int songCount;

  factory GenreItem.fromJson(Map<String, dynamic> json) => GenreItem(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        songCount: (json['songCount'] as num?)?.toInt() ?? 0,
      );
}
