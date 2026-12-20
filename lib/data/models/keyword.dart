/// 关键词漫游模型(内置插件 keyword-roam)。
///
/// 对应接口:
/// - `GET /rest/api/v1/keywords` → `{success, items: [KeywordItem], disabled?}`
/// - `GET /rest/api/v1/keywords/:id/playlists` →
///   `{success, keyword, total, page, pageSize, items: [KeywordPlaylistItem]}`
///
/// 关键词只是「虚拟标签」:服务端不落歌曲标签,命中歌单实时按 `playlists.name`
/// 匹配(原文 `|` 分隔多个别名表示 OR,首词为显示名),这里仅做字段解析。

/// 关键词条目(按配置顺序,含 0 计数)。
class KeywordItem {
  const KeywordItem({
    required this.id,
    required this.raw,
    required this.name,
    required this.playlistCount,
    required this.songCount,
    this.coverArt,
    required this.roamPlaylistId,
  });

  /// 关键词 id(`kw-xxxxxxxxxx`)。
  final String id;

  /// 配置原文(如 `流行|POP`)。
  final String raw;

  /// 显示名(原文首词,如 `流行`)。
  final String name;

  /// 命中歌单数(按当前用户可见范围)。
  final int playlistCount;

  /// 命中歌曲数(去重,按当前用户可见范围)。
  final int songCount;

  /// 当日封面引用(`pl-<playlistId>` / 封面文件名 / null)。
  final String? coverArt;

  /// 当日动态漫游歌单 id(`pl-kw-xxxxxxxxxx`)。
  final String roamPlaylistId;

  factory KeywordItem.fromJson(Map<String, dynamic> json) {
    final cover = json['coverArt'];
    return KeywordItem(
      id: json['id'] as String? ?? '',
      raw: json['raw'] as String? ?? '',
      name: json['name'] as String? ?? '',
      playlistCount: (json['playlistCount'] as num?)?.toInt() ?? 0,
      songCount: (json['songCount'] as num?)?.toInt() ?? 0,
      coverArt: cover is String && cover.isNotEmpty ? cover : null,
      roamPlaylistId: json['roamPlaylistId'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'raw': raw,
        'name': name,
        'playlistCount': playlistCount,
        'songCount': songCount,
        if (coverArt != null) 'coverArt': coverArt,
        'roamPlaylistId': roamPlaylistId,
      };
}

/// 关键词命中歌单条目(只含歌单字段,不含歌曲)。
class KeywordPlaylistItem {
  const KeywordPlaylistItem({
    required this.id,
    required this.name,
    this.coverArt,
    required this.songCount,
    this.duration = 0,
    this.public = false,
  });

  final String id;
  final String name;

  /// 封面引用(`pl-<id>`),可直接交给 CoverArtImage。
  final String? coverArt;
  final int songCount;
  final int duration;
  final bool public;

  factory KeywordPlaylistItem.fromJson(Map<String, dynamic> json) {
    final cover = json['coverArt'];
    return KeywordPlaylistItem(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      coverArt: cover is String && cover.isNotEmpty ? cover : null,
      songCount: (json['songCount'] as num?)?.toInt() ?? 0,
      duration: (json['duration'] as num?)?.toInt() ?? 0,
      public: json['public'] as bool? ?? false,
    );
  }
}

/// 某关键词命中歌单分页结果。
class KeywordPlaylistsPage {
  const KeywordPlaylistsPage({
    this.keyword,
    required this.total,
    required this.page,
    required this.pageSize,
    required this.items,
  });

  const KeywordPlaylistsPage.empty()
      : keyword = null,
        total = 0,
        page = 1,
        pageSize = 0,
        items = const <KeywordPlaylistItem>[];

  /// 响应内附带的当前关键词元信息(名称/计数/当日起漫游歌单 id 等)。
  final KeywordItem? keyword;
  final int total;
  final int page;
  final int pageSize;
  final List<KeywordPlaylistItem> items;

  factory KeywordPlaylistsPage.fromJson(Map<String, dynamic> json) {
    final kw = json['keyword'];
    final rawItems = json['items'];
    return KeywordPlaylistsPage(
      keyword: kw is Map<String, dynamic> ? KeywordItem.fromJson(kw) : null,
      total: (json['total'] as num?)?.toInt() ?? 0,
      page: (json['page'] as num?)?.toInt() ?? 1,
      pageSize: (json['pageSize'] as num?)?.toInt() ?? 0,
      items: rawItems is List
          ? rawItems
              .whereType<Map<String, dynamic>>()
              .map(KeywordPlaylistItem.fromJson)
              .toList()
          : const <KeywordPlaylistItem>[],
    );
  }
}
