import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:musicflow_client/core/utils/logger.dart';

import 'package:musicflow_client/data/models/album.dart';
import 'package:musicflow_client/data/models/artist.dart';
import 'package:musicflow_client/data/models/playlist.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/data/repositories/music_repository.dart';
import 'package:musicflow_client/data/sources/json_file_store.dart';

/// 元数据缓存仓库（基于 JsonFileStore：每键独立 JSON 文件、原子写）。
///
/// 历史：曾基于 SharedPreferences 存储。Windows 的 shared_preferences 每次
/// 写任意键都会把整个 prefs map 全量 jsonEncode + 同步重写整个文件；一条
/// 全库歌曲缓存曾膨胀到 87MB，任何一次缓存写入/播放会话落盘都会全量重写
/// 93MB——平台线程被烧满，滚动假死（Android 是原生 KV 增量提交所以无感）。
/// 现迁出至独立文件存储，写入成本只与本键大小相关。
///
/// PF-3：大 payload 的编解码与模型重建统一移出主线程，避免冷启动读全库
/// 缓存（15 万首 ≈ 75MB，decode ≈ 1.5s + fromJson ≈ 0.4s）时 UI 长卡顿：
/// - 读：缓存文件超过 [isolateReadThresholdBytes] 时，isolate 内直接读文件
///   （只跨 isolate 传路径，不把大文本先读进主线程再拷贝过去）并完成
///   `jsonDecode + 逐条 fromJson`，结果（模型列表）通过 Isolate.exit 零拷贝
///   转回主线程；小缓存维持主线程解析，避免 isolate 调度开销。
/// - 写：条目数达到 [isolateWriteThresholdItems] 时把 `toJson + jsonEncode`
///   一起放进 isolate（只跨 isolate 传模型列表，不再在主线程先建整份 Map）。
class MetadataCacheRepository {
  static const _tag = 'META_CACHE';
  static const String _prefix = 'metadata_cache_v1';
  static const String _lastLibraryKey = 'metadata_cache_v1_last_library';

  /// 读取阈值：缓存文件字节数超过 1 MiB 才走 isolate（UTF-8 下字节数 ≥
  /// 字符数，按字节判定只会更保守地提前进 isolate，不改变阈值量级）。
  static const int isolateReadThresholdBytes = 1024 * 1024;

  /// 写入阈值：条目数达到 1000 条才走 isolate。
  static const int isolateWriteThresholdItems = 1000;

  String _key(String libraryId, String scope) =>
      '${_prefix}_${libraryId}_$scope';

  /// 记录最近使用的库 ID。冷启动时活跃库尚未从 drift 就绪（libraryId 为 null），
  /// 缓存先行需据此定位上次会话的元数据缓存。
  Future<void> setLastLibraryId(String libraryId) async {
    if (libraryId.isEmpty) return;
    await JsonFileStore.instance.writeString(_lastLibraryKey, libraryId);
  }

  /// 读取最近使用的库 ID（冷启动缓存先行用），无则返回 null。
  Future<String?> getLastLibraryId() async {
    final value = await JsonFileStore.instance.readString(_lastLibraryKey);
    if (value == null || value.isEmpty) return null;
    return value;
  }

  /// 编码+落盘。payload 只传原始模型/轻量 record，`toJson + jsonEncode`
  /// 在 isolate 内一起完成（小 payload 留在主线程避免调度开销）。
  Future<void> _saveEncoded<T>(
    String libraryId,
    String scope,
    T payload,
    int itemCount,
    String Function(T payload, int cachedAt) encode,
  ) async {
    final cachedAt = DateTime.now().millisecondsSinceEpoch;
    final encoded = itemCount >= isolateWriteThresholdItems
        ? await Isolate.run(() => encode(payload, cachedAt))
        : encode(payload, cachedAt);
    await JsonFileStore.instance.writeString(_key(libraryId, scope), encoded);
    Logger.debugWithTag(_tag, 'cache saved libraryId=$libraryId scope=$scope');
  }

  /// 读盘 + 解析。大缓存把「读文件 + decode + 模型重建」整体放进 isolate
  /// （只跨 isolate 传路径，不再把整份大文本拷回主线程）；小缓存直接在
  /// 主线程读 + 解析。JSON 损坏时只告警并返回 null（与历史行为一致）。
  Future<T?> _readParsed<T>(
    String libraryId,
    String scope,
    _CacheDecodeResult<T> Function(String raw) parse,
  ) async {
    final stat = await JsonFileStore.instance.resolveFileStat(
      _key(libraryId, scope),
    );
    if (stat == null) {
      Logger.debugWithTag(_tag, 'cache miss libraryId=$libraryId scope=$scope');
      return null;
    }
    Logger.debugWithTag(_tag, 'cache hit libraryId=$libraryId scope=$scope');
    final _CacheDecodeResult<T> result;
    if (stat.bytes > isolateReadThresholdBytes) {
      final path = stat.path;
      result = await Isolate.run(() => _parseCacheFile(path, parse));
    } else {
      final raw = await JsonFileStore.instance.readString(
        _key(libraryId, scope),
      );
      if (raw == null || raw.isEmpty) {
        Logger.debugWithTag(
          _tag,
          'cache miss libraryId=$libraryId scope=$scope',
        );
        return null;
      }
      result = parse(raw);
    }
    if (result.corrupted) {
      Logger.warnWithTag(
        _tag,
        'cache parse failed libraryId=$libraryId scope=$scope',
      );
      return null;
    }
    return result.value;
  }

  Future<void> cacheRandomSongs(String libraryId, List<Song> songs) async {
    await _saveEncoded<List<Song>>(
      libraryId,
      'home_random_songs',
      songs,
      songs.length,
      _encodeSongsCache,
    );
    await setLastLibraryId(libraryId);
  }

  Future<List<Song>?> getRandomSongs(String libraryId) async {
    final cached = await _readParsed(
      libraryId,
      'home_random_songs',
      _parseRandomSongsCache,
    );
    final songs = cached?.songs;
    if (songs == null || songs.isEmpty) return null;
    return songs;
  }

  /// 读取随机歌曲缓存及其写入时间。冷启动时用于缓存先行：
  /// 命中缓存立即返回，同时据此判断是否需要后台拉取最新。
  Future<({List<Song> songs, DateTime cachedAt})?> getRandomSongsWithMeta(
    String libraryId,
  ) async {
    final cached = await _readParsed(
      libraryId,
      'home_random_songs',
      _parseRandomSongsCache,
    );
    if (cached == null || cached.songs.isEmpty) return null;
    return cached;
  }

  Future<void> cacheRecentAlbums(String libraryId, List<Album> albums) async {
    await _saveEncoded<List<Album>>(
      libraryId,
      'home_recent_albums',
      albums,
      albums.length,
      _encodeAlbumsCache,
    );
  }

  Future<List<Album>?> getRecentAlbums(String libraryId) async {
    return _readParsed<List<Album>?>(
      libraryId,
      'home_recent_albums',
      _parseRecentAlbumsCache,
    );
  }

  Future<void> cacheFrequentAlbums(String libraryId, List<Album> albums) async {
    await _saveEncoded<List<Album>>(
      libraryId,
      'home_frequent_albums',
      albums,
      albums.length,
      _encodeAlbumsCache,
    );
  }

  Future<List<Album>?> getFrequentAlbums(String libraryId) async {
    return _readParsed<List<Album>?>(
      libraryId,
      'home_frequent_albums',
      _parseFrequentAlbumsCache,
    );
  }

  Future<void> cacheAllSongs(String libraryId, List<Song> songs) async {
    await _saveEncoded<List<Song>>(
      libraryId,
      'all_songs',
      songs,
      songs.length,
      _encodeSongsCache,
    );
  }

  Future<List<Song>?> getAllSongs(String libraryId) async {
    return _readParsed<List<Song>?>(
      libraryId,
      'all_songs',
      _parseAllSongsCache,
    );
  }

  Future<void> cacheAllAlbums(String libraryId, List<Album> albums) async {
    await _saveEncoded<List<Album>>(
      libraryId,
      'all_albums',
      albums,
      albums.length,
      _encodeAlbumsCache,
    );
  }

  Future<List<Album>?> getAllAlbums(String libraryId) async {
    return _readParsed<List<Album>?>(
      libraryId,
      'all_albums',
      _parseAllAlbumsCache,
    );
  }

  Future<void> cacheAlbumDetail(String libraryId, AlbumDetail detail) async {
    await _saveEncoded<({Album album, List<Song> songs})>(
      libraryId,
      'album_detail_${detail.album.id}',
      (album: detail.album, songs: detail.songs),
      detail.songs.length + 1,
      _encodeAlbumDetailCache,
    );
  }

  Future<AlbumDetail?> getAlbumDetail(String libraryId, String albumId) async {
    final detail = await _readParsed<AlbumDetail?>(
      libraryId,
      'album_detail_$albumId',
      _parseAlbumDetailCache,
    );
    return detail;
  }

  Future<void> cachePlaylists(
    String libraryId,
    List<Playlist> playlists,
  ) async {
    await _saveEncoded<List<Playlist>>(
      libraryId,
      'playlists',
      playlists,
      playlists.length,
      _encodePlaylistsCache,
    );
  }

  Future<List<Playlist>?> getPlaylists(String libraryId) async {
    return _readParsed<List<Playlist>?>(
      libraryId,
      'playlists',
      _parsePlaylistsCache,
    );
  }

  /// 最近更新歌单的专用缓存 scope（服务端分页 size=50 的结果）。
  ///
  /// 与全量 'playlists' scope 分开存：recentPlaylistsProvider 现在只拉前
  /// 50 条,若仍写 'playlists' 会把 playlistsProvider 的全量兜底缓存
  /// （可达数百条）覆盖瘦身,造成「全部歌单」冷启动兜底退化。
  Future<void> cacheRecentPlaylists(
    String libraryId,
    List<Playlist> playlists,
  ) async {
    await _saveEncoded<List<Playlist>>(
      libraryId,
      'recent_playlists',
      playlists,
      playlists.length,
      _encodePlaylistsCache,
    );
  }

  Future<List<Playlist>?> getRecentPlaylists(String libraryId) async {
    return _readParsed<List<Playlist>?>(
      libraryId,
      'recent_playlists',
      _parseRecentPlaylistsCache,
    );
  }

  Future<void> cachePlaylistDetail(String libraryId, Playlist playlist) async {
    await _saveEncoded<Playlist>(
      libraryId,
      'playlist_detail_${playlist.id}',
      playlist,
      (playlist.songs?.length ?? 1),
      _encodePlaylistDetailCache,
    );
  }

  Future<Playlist?> getPlaylistDetail(
    String libraryId,
    String playlistId,
  ) async {
    return _readParsed<Playlist?>(
      libraryId,
      'playlist_detail_$playlistId',
      _parsePlaylistDetailCache,
    );
  }

  /// Applies a confirmed remote song removal to both playlist cache views.
  ///
  /// This prevents a failed refresh from restoring the pre-mutation ordering,
  /// which would make later index-based removals unsafe.
  Future<void> cachePlaylistSongRemoval({
    required String libraryId,
    required Playlist playlist,
    required Set<int> removedIndexes,
  }) async {
    final songs = playlist.songs;
    if (songs == null || removedIndexes.isEmpty) return;

    final validIndexes = removedIndexes
        .where((index) => index >= 0 && index < songs.length)
        .toSet();
    if (validIndexes.isEmpty) return;

    var removedDuration = 0;
    final remainingSongs = <Song>[];
    for (var index = 0; index < songs.length; index++) {
      final song = songs[index];
      if (validIndexes.contains(index)) {
        removedDuration += song.duration ?? 0;
      } else {
        remainingSongs.add(song);
      }
    }
    final nextDuration = playlist.duration - removedDuration;
    final changed = DateTime.now();
    final updatedDetail = Playlist(
      id: playlist.id,
      name: playlist.name,
      comment: playlist.comment,
      owner: playlist.owner,
      public: playlist.public,
      songCount: remainingSongs.length,
      duration: nextDuration < 0 ? 0 : nextDuration,
      created: playlist.created,
      changed: changed,
      coverArt: playlist.coverArt,
      songs: remainingSongs,
    );
    await cachePlaylistDetail(libraryId, updatedDetail);

    final cachedPlaylists = await getPlaylists(libraryId);
    if (cachedPlaylists == null) return;
    final playlistIndex = cachedPlaylists.indexWhere(
      (cached) => cached.id == playlist.id,
    );
    if (playlistIndex < 0) return;

    cachedPlaylists[playlistIndex] = Playlist(
      id: updatedDetail.id,
      name: updatedDetail.name,
      comment: updatedDetail.comment,
      owner: updatedDetail.owner,
      public: updatedDetail.public,
      songCount: updatedDetail.songCount,
      duration: updatedDetail.duration,
      created: updatedDetail.created,
      changed: updatedDetail.changed,
      coverArt: updatedDetail.coverArt,
    );
    await cachePlaylists(libraryId, cachedPlaylists);
  }

  /// Clears playlist caches when a post-mutation cache repair cannot finish.
  Future<void> clearPlaylistCaches(String libraryId, String playlistId) async {
    await JsonFileStore.instance.remove(
      _key(libraryId, 'playlist_detail_$playlistId'),
    );
    await JsonFileStore.instance.remove(_key(libraryId, 'playlists'));
    Logger.warnWithTag(
      _tag,
      'playlist caches cleared libraryId=$libraryId playlistId=$playlistId',
    );
  }

  // -------------------------------------------------------------------------
  // Newest Albums
  // -------------------------------------------------------------------------

  Future<void> cacheNewestAlbums(String libraryId, List<Album> albums) async {
    await _saveEncoded<List<Album>>(
      libraryId,
      'newest_albums',
      albums,
      albums.length,
      _encodeAlbumsCache,
    );
  }

  Future<List<Album>?> getNewestAlbums(String libraryId) async {
    return _readParsed<List<Album>?>(
      libraryId,
      'newest_albums',
      _parseNewestAlbumsCache,
    );
  }

  // -------------------------------------------------------------------------
  // All Artists
  // -------------------------------------------------------------------------

  Future<void> cacheAllArtists(String libraryId, List<Artist> artists) async {
    await _saveEncoded<List<Artist>>(
      libraryId,
      'all_artists',
      artists,
      artists.length,
      _encodeArtistsCache,
    );
  }

  Future<List<Artist>?> getAllArtists(String libraryId) async {
    return _readParsed<List<Artist>?>(
      libraryId,
      'all_artists',
      _parseAllArtistsCache,
    );
  }

  // -------------------------------------------------------------------------
  // Artist Detail
  // -------------------------------------------------------------------------

  Future<void> cacheArtistDetail(
    String libraryId,
    Artist artist,
    List<Album> albums,
    List<Song> songs,
  ) async {
    await _saveEncoded<({Artist artist, List<Album> albums, List<Song> songs})>(
      libraryId,
      'artist_detail_${artist.id}',
      (artist: artist, albums: albums, songs: songs),
      albums.length + songs.length + 1,
      _encodeArtistDetailCache,
    );
  }

  Future<ArtistDetailCache?> getArtistDetail(
    String libraryId,
    String artistId,
  ) async {
    return _readParsed<ArtistDetailCache?>(
      libraryId,
      'artist_detail_$artistId',
      _parseArtistDetailCache,
    );
  }

  // -------------------------------------------------------------------------
  // Starred
  // -------------------------------------------------------------------------

  Future<void> cacheStarred(
    String libraryId, {
    required List<Artist> artists,
    required List<Album> albums,
    required List<Song> songs,
  }) async {
    await _saveEncoded<
      ({List<Artist> artists, List<Album> albums, List<Song> songs})
    >(
      libraryId,
      'starred',
      (artists: artists, albums: albums, songs: songs),
      artists.length + albums.length + songs.length,
      _encodeStarredCache,
    );
  }

  Future<StarredCache?> getStarred(String libraryId) async {
    return _readParsed<StarredCache?>(libraryId, 'starred', _parseStarredCache);
  }
}

/// Artist detail cache DTO
class ArtistDetailCache {
  final Artist artist;
  final List<Album> albums;
  final List<Song> songs;

  ArtistDetailCache({
    required this.artist,
    required this.albums,
    this.songs = const [],
  });
}

/// Starred cache DTO
class StarredCache {
  final List<Artist> artists;
  final List<Album> albums;
  final List<Song> songs;

  StarredCache({
    required this.artists,
    required this.albums,
    required this.songs,
  });
}

// ---------------------------------------------------------------------------
// isolate 侧编解码入口（顶层函数：不捕获 `this`，可安全跨 isolate 调用）
// ---------------------------------------------------------------------------

/// 缓存解析结果：区分「JSON 损坏（告警并返回 null）」与「结构缺字段
/// （合法 null，不告警）」；条目级的严格/容忍语义由各 parse 函数保持原样。
class _CacheDecodeResult<T> {
  final T? value;
  final bool corrupted;

  const _CacheDecodeResult.ok(this.value) : corrupted = false;

  const _CacheDecodeResult.corrupted() : value = null, corrupted = true;
}

Map<String, dynamic>? _tryDecodeCacheObject(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    return Map<String, dynamic>.from(decoded);
  } catch (_) {
    return null;
  }
}

/// isolate 侧读取入口：只传文件路径，「读文件 + decode + 解析」都在
/// isolate 内完成，避免大文本跨 isolate 拷贝；结果经 Isolate.exit 零拷贝
/// 转回主线程。读文件失败与 JSON 损坏同等对待（corrupted → 主线程统一
/// 告警并返回 null），解析函数本身保持原有严格/容忍语义。
_CacheDecodeResult<T> _parseCacheFile<T>(
  String path,
  _CacheDecodeResult<T> Function(String raw) parse,
) {
  final String raw;
  try {
    raw = File(path).readAsStringSync();
  } catch (_) {
    return _CacheDecodeResult<T>.corrupted();
  }
  return parse(raw);
}

/// 通用容忍性解析：跳过损坏/不兼容的单个条目，一条坏数据不再让整组
/// 缓存读取失败（getRandomSongs/getRecentAlbums/getRecentPlaylists/getStarred
/// 等路径共用）。
List<T> _parseCacheList<T>(
  List? rawList,
  T Function(Map<String, dynamic>) fromJson,
) {
  final out = <T>[];
  for (final e in rawList ?? const []) {
    if (e is! Map || e.isEmpty) continue;
    try {
      out.add(fromJson(Map<String, dynamic>.from(e)));
    } catch (_) {
      // 跳过损坏条目，不阻断整体读取。
      continue;
    }
  }
  return out;
}

_CacheDecodeResult<({List<Song> songs, DateTime cachedAt})>
_parseRandomSongsCache(String raw) {
  final map = _tryDecodeCacheObject(raw);
  if (map == null) return const _CacheDecodeResult.corrupted();
  final cachedAtMs = map['cachedAt'] as num?;
  final cachedAt = DateTime.fromMillisecondsSinceEpoch(
    cachedAtMs?.toInt() ?? 0,
  );
  final songs = _parseCacheList<Song>(
    (map['songs'] as List?) ?? const [],
    Song.fromJson,
  );
  return _CacheDecodeResult.ok((songs: songs, cachedAt: cachedAt));
}

_CacheDecodeResult<List<Album>?> _parseRecentAlbumsCache(String raw) {
  final map = _tryDecodeCacheObject(raw);
  if (map == null) return const _CacheDecodeResult.corrupted();
  return _CacheDecodeResult.ok(
    _parseCacheList<Album>(map['albums'] as List?, Album.fromJson),
  );
}

_CacheDecodeResult<List<Album>?> _parseFrequentAlbumsCache(String raw) {
  final map = _tryDecodeCacheObject(raw);
  if (map == null) return const _CacheDecodeResult.corrupted();
  final list = map['albums'] as List?;
  if (list == null) return const _CacheDecodeResult.ok(null);
  return _CacheDecodeResult.ok(
    list.map((e) => Album.fromJson(e as Map<String, dynamic>)).toList(),
  );
}

_CacheDecodeResult<List<Song>?> _parseAllSongsCache(String raw) {
  final map = _tryDecodeCacheObject(raw);
  if (map == null) return const _CacheDecodeResult.corrupted();
  final list = map['songs'] as List?;
  if (list == null) return const _CacheDecodeResult.ok(null);
  return _CacheDecodeResult.ok(
    list.map((e) => Song.fromJson(e as Map<String, dynamic>)).toList(),
  );
}

_CacheDecodeResult<List<Album>?> _parseAllAlbumsCache(String raw) {
  final map = _tryDecodeCacheObject(raw);
  if (map == null) return const _CacheDecodeResult.corrupted();
  final list = map['albums'] as List?;
  if (list == null) return const _CacheDecodeResult.ok(null);
  return _CacheDecodeResult.ok(
    list.map((e) => Album.fromJson(e as Map<String, dynamic>)).toList(),
  );
}

_CacheDecodeResult<AlbumDetail?> _parseAlbumDetailCache(String raw) {
  final map = _tryDecodeCacheObject(raw);
  if (map == null) return const _CacheDecodeResult.corrupted();
  final albumMap = map['album'] as Map<String, dynamic>?;
  final songsList = map['songs'] as List?;
  if (albumMap == null || songsList == null) {
    return const _CacheDecodeResult.ok(null);
  }
  return _CacheDecodeResult.ok(
    AlbumDetail(
      album: Album.fromJson(albumMap),
      songs: songsList
          .map((e) => Song.fromJson(e as Map<String, dynamic>))
          .toList(),
    ),
  );
}

_CacheDecodeResult<List<Playlist>?> _parsePlaylistsCache(String raw) {
  final map = _tryDecodeCacheObject(raw);
  if (map == null) return const _CacheDecodeResult.corrupted();
  final list = map['playlists'] as List?;
  if (list == null) return const _CacheDecodeResult.ok(null);
  return _CacheDecodeResult.ok(
    list.map((e) => Playlist.fromJson(e as Map<String, dynamic>)).toList(),
  );
}

_CacheDecodeResult<List<Playlist>?> _parseRecentPlaylistsCache(String raw) {
  final map = _tryDecodeCacheObject(raw);
  if (map == null) return const _CacheDecodeResult.corrupted();
  final list = map['playlists'] as List?;
  if (list == null) return const _CacheDecodeResult.ok(null);
  return _CacheDecodeResult.ok(
    _parseCacheList<Playlist>(list, Playlist.fromJson),
  );
}

_CacheDecodeResult<Playlist?> _parsePlaylistDetailCache(String raw) {
  final map = _tryDecodeCacheObject(raw);
  if (map == null) return const _CacheDecodeResult.corrupted();
  final playlistMap = map['playlist'] as Map<String, dynamic>?;
  if (playlistMap == null) return const _CacheDecodeResult.ok(null);
  return _CacheDecodeResult.ok(Playlist.fromJson(playlistMap));
}

_CacheDecodeResult<List<Album>?> _parseNewestAlbumsCache(String raw) {
  final map = _tryDecodeCacheObject(raw);
  if (map == null) return const _CacheDecodeResult.corrupted();
  final list = map['albums'] as List?;
  if (list == null) return const _CacheDecodeResult.ok(null);
  return _CacheDecodeResult.ok(
    list.map((e) => Album.fromJson(e as Map<String, dynamic>)).toList(),
  );
}

_CacheDecodeResult<List<Artist>?> _parseAllArtistsCache(String raw) {
  final map = _tryDecodeCacheObject(raw);
  if (map == null) return const _CacheDecodeResult.corrupted();
  final list = map['artists'] as List?;
  if (list == null) return const _CacheDecodeResult.ok(null);
  return _CacheDecodeResult.ok(
    list.map((e) => Artist.fromJson(e as Map<String, dynamic>)).toList(),
  );
}

_CacheDecodeResult<ArtistDetailCache?> _parseArtistDetailCache(String raw) {
  final map = _tryDecodeCacheObject(raw);
  if (map == null) return const _CacheDecodeResult.corrupted();
  final artistMap = map['artist'] as Map<String, dynamic>?;
  final albumsList = map['albums'] as List?;
  if (artistMap == null || albumsList == null) {
    return const _CacheDecodeResult.ok(null);
  }
  final songsList = map['songs'] as List? ?? const [];
  return _CacheDecodeResult.ok(
    ArtistDetailCache(
      artist: Artist.fromJson(artistMap),
      albums: albumsList
          .map((e) => Album.fromJson(e as Map<String, dynamic>))
          .toList(),
      songs: songsList
          .map((e) => Song.fromJson(e as Map<String, dynamic>))
          .toList(),
    ),
  );
}

_CacheDecodeResult<StarredCache?> _parseStarredCache(String raw) {
  final map = _tryDecodeCacheObject(raw);
  if (map == null) return const _CacheDecodeResult.corrupted();
  final artistsList = map['artists'] as List?;
  final albumsList = map['albums'] as List?;
  final songsList = map['songs'] as List?;
  if (artistsList == null || albumsList == null || songsList == null) {
    return const _CacheDecodeResult.ok(null);
  }
  return _CacheDecodeResult.ok(
    StarredCache(
      artists: _parseCacheList<Artist>(artistsList, Artist.fromJson),
      albums: _parseCacheList<Album>(albumsList, Album.fromJson),
      songs: _parseCacheList<Song>(songsList, Song.fromJson),
    ),
  );
}

/// 写路径：isolate 内完成 `toJson + jsonEncode`，只跨 isolate 传模型列表。
String _encodeSongsCache(List<Song> songs, int cachedAt) => jsonEncode({
  'songs': [for (final song in songs) song.toJson()],
  'cachedAt': cachedAt,
});

String _encodeAlbumsCache(List<Album> albums, int cachedAt) => jsonEncode({
  'albums': [for (final album in albums) album.toJson()],
  'cachedAt': cachedAt,
});

String _encodeArtistsCache(List<Artist> artists, int cachedAt) => jsonEncode({
  'artists': [for (final artist in artists) artist.toJson()],
  'cachedAt': cachedAt,
});

String _encodePlaylistsCache(List<Playlist> playlists, int cachedAt) =>
    jsonEncode({
      'playlists': [for (final playlist in playlists) playlist.toJson()],
      'cachedAt': cachedAt,
    });

String _encodeAlbumDetailCache(
  ({Album album, List<Song> songs}) detail,
  int cachedAt,
) => jsonEncode({
  'album': detail.album.toJson(),
  'songs': [for (final song in detail.songs) song.toJson()],
  'cachedAt': cachedAt,
});

String _encodePlaylistDetailCache(Playlist playlist, int cachedAt) =>
    jsonEncode({'playlist': playlist.toJson(), 'cachedAt': cachedAt});

String _encodeArtistDetailCache(
  ({Artist artist, List<Album> albums, List<Song> songs}) detail,
  int cachedAt,
) => jsonEncode({
  'artist': detail.artist.toJson(),
  'albums': [for (final album in detail.albums) album.toJson()],
  'songs': [for (final song in detail.songs) song.toJson()],
  'cachedAt': cachedAt,
});

String _encodeStarredCache(
  ({List<Artist> artists, List<Album> albums, List<Song> songs}) starred,
  int cachedAt,
) => jsonEncode({
  'artists': [for (final artist in starred.artists) artist.toJson()],
  'albums': [for (final album in starred.albums) album.toJson()],
  'songs': [for (final song in starred.songs) song.toJson()],
  'cachedAt': cachedAt,
});
