import 'package:musicflow_client/core/utils/cover_ref_security.dart';

/// 服务端部分数值字段可能返回浮点(如聚合/导入歌曲的 duration),
/// 这里统一按 num 解析后取整,避免 as int 强转抛 CastError。
int? _toInt(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

bool? _toBool(dynamic value) {
  if (value == null) return null;
  if (value is bool) return value;
  if (value is num) return value.toInt() != 0;
  if (value is String) return value == '1' || value == 'true';
  return null;
}

/// 字符串字段容错解析：非 String（如坏缓存写入的数字/Map）返回 null
/// 而不是抛 CastError 让整组歌曲解析失败。
String? _toStr(dynamic value) => value is String ? value : null;

/// 歌曲模型
class Song {
  final String id;
  final String title;
  final String? album;
  final String? albumId;
  final String? artist;
  final String? artistId;
  final int? track;
  final int? year;
  final String? genre;
  final String? coverArt;
  final int? size;
  final String? contentType;
  final String? suffix;
  final int? duration; // 秒
  final int? bitRate;
  final int? bitDepth;
  final int? samplingRate;
  final int? channelCount;
  /// 本地=文件系统路径;WebDAV=`w:<sourceId>:<href>`;平台歌曲为空/无意义。
  final String? path;
  final String? sourcePlatform; // 来源平台 slug(如 netease)
  final String? sourcePluginId; // 来源插件 id(如 go-music-dl)
  final bool? isWeb; // 是否平台(web)歌曲
  final String? rowType; // "local" | "webdav" | "web"
  final String? albumArtist; // 服务端 displayAlbumArtist
  final String? composer; // 服务端 displayComposer
  final String? comment; // 备注(文件 COMM/COMMENT 标签)
  final bool? hasLyrics; // 是否有歌词(库内只标注存在性)
  final bool? isVideo;
  final int? playCount;
  final DateTime? created;
  final bool starred;
  final int? discNumber;
  final String? type;
  /// 内容类型：`study` = 学习音频（不写音乐历史、启用学习进度与倍速），
  /// 其余/缺省为普通音乐。服务端 /rest/api/v1/study/* 返回的歌曲带此字段。
  final String? kind;
  /// 学习源 id（仅 [kind] == 'study' 时有值）。
  final String? sourceId;
  /// 学习源内的相对目录（仅 [kind] == 'study' 时有值）。
  final String? relDir;
  /// 播放来源为学习歌单时有值：播放进度额外写入「整单续播」。
  final String? playlistId;
  final String? playlistName;
  final bool isPreview;
  final String? previewSource;
  final String? previewTrackId;
  final String? previewLyricId;
  final String? previewPicId;
  final String? previewStreamUrl;
  final String? previewCoverUrl;
  final String? previewQualityLabel;
  final Map<String, String> previewRequestHeaders;

  Song({
    required this.id,
    required this.title,
    this.album,
    this.albumId,
    this.artist,
    this.artistId,
    this.track,
    this.year,
    this.genre,
    this.coverArt,
    this.size,
    this.contentType,
    this.suffix,
    this.duration,
    this.bitRate,
    this.bitDepth,
    this.samplingRate,
    this.channelCount,
    this.path,
    this.sourcePlatform,
    this.sourcePluginId,
    this.isWeb,
    this.rowType,
    this.albumArtist,
    this.composer,
    this.comment,
    this.hasLyrics,
    this.isVideo,
    this.playCount,
    this.created,
    this.starred = false,
    this.discNumber,
    this.type,
    this.kind,
    this.sourceId,
    this.relDir,
    this.playlistId,
    this.playlistName,
    this.isPreview = false,
    this.previewSource,
    this.previewTrackId,
    this.previewLyricId,
    this.previewPicId,
    this.previewStreamUrl,
    this.previewCoverUrl,
    this.previewQualityLabel,
    this.previewRequestHeaders = const {},
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Song && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;

  /// 播放器和播放队列统一使用的封面引用。
  ///
  /// 试听歌曲优先使用已解析的远程封面 URL；正式歌曲继续使用服务端
  /// coverArt ID。返回值必须是 [CoverArtImage] 可直接消费的形式：
  /// - 完整 `http(s)://` 链接 → 包装为 `trusted-url:` 引用走服务端代理；
  /// - 服务端 coverArt ID → 原样返回走 `/rest/getCoverArt`。
  /// 否则播放器/队列/试听的封面会因无法解析而显示占位图。
  String? get artworkReference {
    final previewCover = previewCoverUrl?.trim();
    final source =
        (isPreview && previewCover != null && previewCover.isNotEmpty)
        ? previewCover
        : coverArt?.trim();
    if (source == null || source.isEmpty) return null;
    return toCoverArtRef(source);
  }

  Song copyWith({
    String? id,
    String? title,
    String? album,
    String? albumId,
    String? artist,
    String? artistId,
    int? track,
    int? year,
    String? genre,
    String? coverArt,
    int? size,
    String? contentType,
    String? suffix,
    int? duration,
    int? bitRate,
    int? bitDepth,
    int? samplingRate,
    int? channelCount,
    String? path,
    String? sourcePlatform,
    String? sourcePluginId,
    bool? isWeb,
    String? rowType,
    String? albumArtist,
    String? composer,
    String? comment,
    bool? hasLyrics,
    bool? isVideo,
    int? playCount,
    DateTime? created,
    bool? starred,
    int? discNumber,
    String? type,
    String? kind,
    String? sourceId,
    String? relDir,
    String? playlistId,
    String? playlistName,
    bool? isPreview,
    String? previewSource,
    String? previewTrackId,
    String? previewLyricId,
    String? previewPicId,
    String? previewStreamUrl,
    String? previewCoverUrl,
    String? previewQualityLabel,
    Map<String, String>? previewRequestHeaders,
  }) {
    return Song(
      id: id ?? this.id,
      title: title ?? this.title,
      album: album ?? this.album,
      albumId: albumId ?? this.albumId,
      artist: artist ?? this.artist,
      artistId: artistId ?? this.artistId,
      track: track ?? this.track,
      year: year ?? this.year,
      genre: genre ?? this.genre,
      coverArt: coverArt ?? this.coverArt,
      size: size ?? this.size,
      contentType: contentType ?? this.contentType,
      suffix: suffix ?? this.suffix,
      duration: duration ?? this.duration,
      bitRate: bitRate ?? this.bitRate,
      bitDepth: bitDepth ?? this.bitDepth,
      samplingRate: samplingRate ?? this.samplingRate,
      channelCount: channelCount ?? this.channelCount,
      path: path ?? this.path,
      sourcePlatform: sourcePlatform ?? this.sourcePlatform,
      sourcePluginId: sourcePluginId ?? this.sourcePluginId,
      isWeb: isWeb ?? this.isWeb,
      rowType: rowType ?? this.rowType,
      albumArtist: albumArtist ?? this.albumArtist,
      composer: composer ?? this.composer,
      comment: comment ?? this.comment,
      hasLyrics: hasLyrics ?? this.hasLyrics,
      isVideo: isVideo ?? this.isVideo,
      playCount: playCount ?? this.playCount,
      created: created ?? this.created,
      starred: starred ?? this.starred,
      discNumber: discNumber ?? this.discNumber,
      type: type ?? this.type,
      kind: kind ?? this.kind,
      sourceId: sourceId ?? this.sourceId,
      relDir: relDir ?? this.relDir,
      playlistId: playlistId ?? this.playlistId,
      playlistName: playlistName ?? this.playlistName,
      isPreview: isPreview ?? this.isPreview,
      previewSource: previewSource ?? this.previewSource,
      previewTrackId: previewTrackId ?? this.previewTrackId,
      previewLyricId: previewLyricId ?? this.previewLyricId,
      previewPicId: previewPicId ?? this.previewPicId,
      previewStreamUrl: previewStreamUrl ?? this.previewStreamUrl,
      previewCoverUrl: previewCoverUrl ?? this.previewCoverUrl,
      previewQualityLabel: previewQualityLabel ?? this.previewQualityLabel,
      previewRequestHeaders:
          previewRequestHeaders ?? this.previewRequestHeaders,
    );
  }

  /// 从 JSON 反序列化。
  /// id/title 为必需字段，但缓存数据可能损坏（历史版本写入了坏记录）：
  /// 字符串字段一律经 _toStr 容错，坏数据退化为空串而不是让整组歌曲解析全挂。
  factory Song.fromJson(Map<String, dynamic> json) {
    return Song(
      id: _toStr(json['id']) ?? '',
      title: _toStr(json['title']) ?? '',
      album: _toStr(json['album']),
      albumId: _toStr(json['albumId']),
      artist: _toStr(json['artist']),
      artistId: _toStr(json['artistId']),
      track: _toInt(json['track']),
      year: _toInt(json['year']),
      genre: _toStr(json['genre']),
      coverArt: _toStr(json['coverArt']),
      size: _toInt(json['size']),
      contentType: _toStr(json['contentType']),
      suffix: _toStr(json['suffix']),
      duration: _toInt(json['duration']),
      bitRate: _toInt(json['bitRate']),
      bitDepth: _toInt(json['bitDepth']),
      samplingRate: _toInt(json['samplingRate']),
      channelCount: _toInt(json['channelCount']),
      path: _toStr(json['path']),
      sourcePlatform: _toStr(json['sourcePlatform']),
      sourcePluginId: _toStr(json['sourcePluginId']),
      isWeb: _toBool(json['isWeb']),
      rowType: _toStr(json['rowType']),
      // 服务端 DTO 用 displayAlbumArtist / displayComposer
      albumArtist: _toStr(json['displayAlbumArtist']),
      composer: _toStr(json['displayComposer']),
      comment: _toStr(json['comment']),
      hasLyrics: _toBool(json['hasLyrics']),
      isVideo: _toBool(json['isVideo']),
      playCount: _toInt(json['playCount']),
      created: json['created'] is String
          ? DateTime.tryParse(json['created'] as String)
          : null,
      starred: switch (json['starred']) {
        bool value => value,
        _ => json['starred'] != null,
      },
      discNumber: _toInt(json['discNumber']),
      type: _toStr(json['type']),
      kind: _toStr(json['kind']),
      sourceId: _toStr(json['sourceId']),
      relDir: _toStr(json['relDir']),
      playlistId: _toStr(json['playlistId']),
      playlistName: _toStr(json['playlistName']),
      isPreview: json['isPreview'] as bool? ?? false,
      previewSource: _toStr(json['previewSource']),
      previewTrackId: _toStr(json['previewTrackId']),
      previewLyricId: _toStr(json['previewLyricId']),
      previewPicId: json['previewPicId'] as String?,
      previewStreamUrl: json['previewStreamUrl'] as String?,
      previewCoverUrl: json['previewCoverUrl'] as String?,
      previewQualityLabel: json['previewQualityLabel'] as String?,
      previewRequestHeaders:
          (json['previewRequestHeaders'] as Map?)?.map(
            (key, value) => MapEntry(key.toString(), value.toString()),
          ) ??
          const {},
    );
  }

  /// 序列化为 JSON
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'album': album,
      'albumId': albumId,
      'artist': artist,
      'artistId': artistId,
      'track': track,
      'year': year,
      'genre': genre,
      'coverArt': coverArt,
      'size': size,
      'contentType': contentType,
      'suffix': suffix,
      'duration': duration,
      'bitRate': bitRate,
      'bitDepth': bitDepth,
      'samplingRate': samplingRate,
      'channelCount': channelCount,
      'path': path,
      'sourcePlatform': sourcePlatform,
      'sourcePluginId': sourcePluginId,
      'isWeb': isWeb,
      'rowType': rowType,
      // 与 fromJson 读键保持一致,保证本地缓存往返无损
      'displayAlbumArtist': albumArtist,
      'displayComposer': composer,
      'comment': comment,
      'hasLyrics': hasLyrics,
      'isVideo': isVideo,
      'playCount': playCount,
      'created': created?.toIso8601String(),
      'starred': starred,
      'discNumber': discNumber,
      'type': type,
      'kind': kind,
      'sourceId': sourceId,
      'relDir': relDir,
      'playlistId': playlistId,
      'playlistName': playlistName,
      'isPreview': isPreview,
      'previewSource': previewSource,
      'previewTrackId': previewTrackId,
      'previewLyricId': previewLyricId,
      'previewPicId': previewPicId,
      'previewStreamUrl': previewStreamUrl,
      'previewCoverUrl': previewCoverUrl,
      'previewQualityLabel': previewQualityLabel,
      'previewRequestHeaders': previewRequestHeaders,
    };
  }

  /// 是否为学习音频(学习源入库的歌曲)。
  bool get isStudy => kind == 'study';

  /// 获取时长字符串（格式：mm:ss）
  String get durationString {
    if (duration == null) return '--:--';
    final minutes = duration! ~/ 60;
    final seconds = duration! % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
}
