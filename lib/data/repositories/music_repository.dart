import 'package:musicflow_client/core/constants/api_constants.dart';
import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/data/models/album.dart';
import 'package:musicflow_client/data/models/artist.dart';
import 'package:musicflow_client/data/models/genre.dart';
import 'package:musicflow_client/data/repositories/parse_schedule.dart';
import 'package:musicflow_client/data/sources/subsonic_api_client.dart';

const _musicRepoLogTag = 'MUSIC_REPO';

// 批量 JSON 反序列化：按条数阈值调度（PF-4）——小页（搜索 12 条/小分页）
// 就地主解析，避免 isolate 调度开销；大页（如整库分页 2000 条/页）交给后台
// isolate，避免解析阻塞 UI 线程导致滚动/交互卡顿。
List<Song> _parseSongs(List<dynamic> items) =>
    items.map((e) => Song.fromJson(e as Map<String, dynamic>)).toList();

List<Album> _parseAlbums(List<dynamic> items) =>
    items.map((e) => Album.fromJson(e as Map<String, dynamic>)).toList();

List<Artist> _parseArtists(List<dynamic> items) =>
    items.map((e) => Artist.fromJson(e as Map<String, dynamic>)).toList();

/// 音乐数据仓库
class MusicRepository {
  final SubsonicApiClient _apiClient;

  MusicRepository(this._apiClient);

  /// 获取专辑列表
  /// type: newest, frequent, recent, random, alphabeticalByName, alphabeticalByArtist, starred 等
  Future<List<Album>> getAlbumList({
    required String type,
    int? size,
    int? offset,
  }) async {
    try {
      final response = await _apiClient.get(
        ApiConstants.getAlbumList2,
        queryParameters: {
          'type': type,
          if (size != null) 'size': size.toString(),
          if (offset != null) 'offset': offset.toString(),
        },
      );

      final albumList = response['albumList2']?['album'] as List?;
      if (albumList == null) return [];

      return albumList
          .map((e) => Album.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      Logger.error('Failed to get album list', e);
      rethrow;
    }
  }

  /// 获取专辑详情（包含曲目列表）
  Future<AlbumDetail?> getAlbum(String albumId) async {
    try {
      final response = await _apiClient.get(
        ApiConstants.getAlbum,
        queryParameters: {'id': albumId},
      );

      final albumData = response['album'];
      if (albumData == null) return null;

      final album = Album.fromJson(albumData as Map<String, dynamic>);
      final songList = albumData['song'] as List?;
      final songs =
          songList
              ?.map((e) => Song.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];

      return AlbumDetail(album: album, songs: songs);
    } catch (e) {
      Logger.error('Failed to get album', e);
      rethrow;
    }
  }

  /// 获取所有歌手（按字母索引）
  Future<List<Artist>> getArtists() async {
    try {
      final response = await _apiClient.get(ApiConstants.getArtists);

      final artists = <Artist>[];
      final indexes = response['artists']?['index'] as List?;

      if (indexes == null) return [];

      for (final index in indexes) {
        final artistList = index['artist'] as List?;
        if (artistList != null) {
          for (final artistData in artistList) {
            artists.add(Artist.fromJson(artistData as Map<String, dynamic>));
          }
        }
      }

      return artists;
    } catch (e) {
      Logger.error('Failed to get artists', e);
      rethrow;
    }
  }

  /// 获取歌手详情（包含专辑列表和全部歌曲）
  Future<ArtistDetail?> getArtist(String artistId) async {
    try {
      final response = await _apiClient.get(
        ApiConstants.getArtist,
        queryParameters: {'id': artistId},
      );

      final artistData = response['artist'];
      if (artistData == null) return null;

      final artist = Artist.fromJson(artistData as Map<String, dynamic>);
      final albumList = artistData['album'] as List?;
      final albums =
          albumList
              ?.map((e) => Album.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];

      // 按歌手下所有专辑聚合歌曲，避免仅返回热门歌曲。
      final albumDetails = await Future.wait(
        albums.map((album) async {
          try {
            return await getAlbum(album.id);
          } catch (e) {
            Logger.warn(
              'Failed to get album songs for artist=$artistId album=${album.id}',
              e,
            );
            return null;
          }
        }),
      );

      final songsById = <String, Song>{};
      for (final detail in albumDetails) {
        if (detail == null) continue;
        for (final song in detail.songs) {
          final songArtistId = song.artistId;
          if (songArtistId != null &&
              songArtistId.isNotEmpty &&
              songArtistId != artist.id) {
            continue;
          }
          songsById.putIfAbsent(song.id, () => song);
        }
      }
      final songs = songsById.values.toList();

      return ArtistDetail(artist: artist, albums: albums, songs: songs);
    } catch (e) {
      Logger.error('Failed to get artist', e);
      rethrow;
    }
  }

  /// 获取歌手热门歌曲
  Future<List<Song>> getTopSongs(String artistName, {int? count}) async {
    try {
      final response = await _apiClient.get(
        ApiConstants.getTopSongs,
        queryParameters: {
          'artist': artistName,
          if (count != null) 'count': count.toString(),
        },
      );

      final songList = response['topSongs']?['song'] as List?;
      if (songList == null) return [];

      return songList
          .map((e) => Song.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      Logger.error('Failed to get top songs', e);
      rethrow;
    }
  }

  /// 获取随机歌曲
  Future<List<Song>> getRandomSongs({
    int? size,
    String? genre,
    int? fromYear,
    int? toYear,
  }) async {
    try {
      final response = await _apiClient.get(
        ApiConstants.getRandomSongs,
        queryParameters: {
          if (size != null) 'size': size.toString(),
          if (genre != null) 'genre': genre,
          if (fromYear != null) 'fromYear': fromYear.toString(),
          if (toYear != null) 'toYear': toYear.toString(),
        },
      );

      final songList = response['randomSongs']?['song'] as List?;
      if (songList == null) return [];

      return songList
          .map((e) => Song.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      Logger.error('Failed to get random songs', e);
      rethrow;
    }
  }

  /// 获取所有歌曲。
  /// 对齐 Web 前端:走 /rest/api/v1/songs 的服务端分页接口(与 HA 卡片同构的
  /// 窗口化分块加载数据源),按页拉取直至取完,避免 search3 的 500 条上限与整表
  /// 一次性返回。歌曲字段经 Song.fromJson 解析(服务端部分数值为浮点,已做容错)。
  Future<List<Song>> getAllSongs({String query = ''}) async {
    try {
      const pageSize = 2000; // 与后端 /v1/songs 的 pageSize 上限(2000, batch43 提升自 200)对齐:
      // 13 万级整库 661 次串行请求 -> 66 次,冷加载从十几秒降到 2~3 秒(单页 <35ms 实测)。
      final List<Song> all = <Song>[];
      int page = 1;
      int total = 0;
      do {
        final data = await _apiClient.getRaw(
          '/rest/api/v1/songs',
          queryParameters: <String, String>{
            'page': page.toString(),
            'pageSize': pageSize.toString(),
            if (query.isNotEmpty) 'query': query,
          },
        ) as Map<String, dynamic>;

        final items = data['items'] as List? ?? [];
        total = (data['total'] as num?)?.toInt() ?? 0;
        all.addAll(await parseListWithThreshold(items, _parseSongs));

        // 空页或已取满则停止
        if (items.isEmpty || all.length >= total) break;
        page++;
      } while (true);
      return all;
    } catch (e) {
      Logger.error('Failed to get all songs', e);
      rethrow;
    }
  }

  /// 获取所有专辑。
  /// 对齐 Web 前端:走 /rest/api/v1/albums 的服务端分页接口(窗口化分块加载数据源),
  /// 按页拉取直至取完,避免 subsonic getAlbumList2 的条数上限。字段经 Album.fromJson
  /// 解析(数值字段服务端可能为浮点,已做容错)。
  Future<List<Album>> getAllAlbums({String query = ''}) async {
    try {
      const pageSize = 200; // 与后端 /v1/albums 的 pageSize 上限对齐
      final List<Album> all = <Album>[];
      int page = 1;
      int total = 0;
      do {
        final data = await _apiClient.getRaw(
          '/rest/api/v1/albums',
          queryParameters: <String, String>{
            'page': page.toString(),
            'pageSize': pageSize.toString(),
            if (query.isNotEmpty) 'query': query,
          },
        ) as Map<String, dynamic>;

        final items = data['items'] as List? ?? [];
        total = (data['total'] as num?)?.toInt() ?? 0;
        all.addAll(await parseListWithThreshold(items, _parseAlbums));

        if (items.isEmpty || all.length >= total) break;
        page++;
      } while (true);
      return all;
    } catch (e) {
      Logger.error('Failed to get all albums', e);
      rethrow;
    }
  }

  /// 获取所有艺术家。
  /// 对齐 Web 前端:走 /rest/api/v1/artists 的服务端分页接口(窗口化分块加载数据源),
  /// 按页拉取直至取完。字段经 Artist.fromJson 解析(已做容错)。
  Future<List<Artist>> getAllArtists({String query = ''}) async {
    try {
      const pageSize = 200; // 与后端 /v1/artists 的 pageSize 上限对齐
      final List<Artist> all = <Artist>[];
      int page = 1;
      int total = 0;
      do {
        final data = await _apiClient.getRaw(
          '/rest/api/v1/artists',
          queryParameters: <String, String>{
            'page': page.toString(),
            'pageSize': pageSize.toString(),
            if (query.isNotEmpty) 'query': query,
          },
        ) as Map<String, dynamic>;

        final items = data['items'] as List? ?? [];
        total = (data['total'] as num?)?.toInt() ?? 0;
        all.addAll(await parseListWithThreshold(items, _parseArtists));

        if (items.isEmpty || all.length >= total) break;
        page++;
      } while (true);
      return all;
    } catch (e) {
      Logger.error('Failed to get all artists', e);
      rethrow;
    }
  }

  /// 单页歌曲(供虚拟化滚动分块加载):对齐 Web 前端 useInfiniteList 的 RangeFetcher。
  /// 返回本页 items 与服务端 total。sort 仅后端支持的 'recentAdded' 有效,其余按标题升序。
  Future<({List<Song> items, int total})> getSongsPage(
    int page,
    int pageSize, {
    String query = '',
    String sort = '',
    String genre = '',
  }) async {
    final data = await _apiClient.getRaw(
      '/rest/api/v1/songs',
      queryParameters: <String, String>{
        'page': page.toString(),
        'pageSize': pageSize.toString(),
        if (query.isNotEmpty) 'query': query,
        if (sort.isNotEmpty) 'sort': sort,
        if (genre.isNotEmpty) 'genre': genre,
      },
    ) as Map<String, dynamic>;
    final items = await parseListWithThreshold(
      data['items'] as List? ?? const <dynamic>[],
      _parseSongs,
    );
    final total = (data['total'] as num?)?.toInt() ?? 0;
    return (items: items, total: total);
  }

  /// 流派列表(全库聚合,服务端按歌曲数倒序):/rest/api/v1/genres。
  Future<List<GenreItem>> getGenres() async {
    try {
      final data = await _apiClient.getRaw(
        '/rest/api/v1/genres',
        queryParameters: <String, String>{
          'page': '1',
          'pageSize': '200',
        },
      );
      if (data is! Map) return const <GenreItem>[];
      final items = data['items'] as List? ?? const <dynamic>[];
      return items
          .whereType<Map<String, dynamic>>()
          .map(GenreItem.fromJson)
          .toList();
    } catch (e) {
      Logger.error('Failed to get genres', e);
      rethrow;
    }
  }

  /// 单页专辑(供虚拟化滚动分块加载):对齐 Web 前端 useCardGrid 的 RangeFetcher。
  Future<({List<Album> items, int total})> getAlbumsPage(
    int page,
    int pageSize, {
    String query = '',
  }) async {
    final data = await _apiClient.getRaw(
      '/rest/api/v1/albums',
      queryParameters: <String, String>{
        'page': page.toString(),
        'pageSize': pageSize.toString(),
        if (query.isNotEmpty) 'query': query,
      },
    ) as Map<String, dynamic>;
    final items = await parseListWithThreshold(
      data['items'] as List? ?? const <dynamic>[],
      _parseAlbums,
    );
    final total = (data['total'] as num?)?.toInt() ?? 0;
    return (items: items, total: total);
  }

  /// 单页艺术家(供虚拟化滚动分块加载):对齐 Web 前端 useCardGrid 的 RangeFetcher。
  Future<({List<Artist> items, int total})> getArtistsPage(
    int page,
    int pageSize, {
    String query = '',
  }) async {
    final data = await _apiClient.getRaw(
      '/rest/api/v1/artists',
      queryParameters: <String, String>{
        'page': page.toString(),
        'pageSize': pageSize.toString(),
        if (query.isNotEmpty) 'query': query,
      },
    ) as Map<String, dynamic>;
    final items = await parseListWithThreshold(
      data['items'] as List? ?? const <dynamic>[],
      _parseArtists,
    );
    final total = (data['total'] as num?)?.toInt() ?? 0;
    return (items: items, total: total);
  }

  /// 搜索
  Future<SearchResult> search({
    required String query,
    int? artistCount,
    int? albumCount,
    int? songCount,
  }) async {
    try {
      final response = await _apiClient.get(
        ApiConstants.search3,
        queryParameters: {
          'query': query,
          if (artistCount != null) 'artistCount': artistCount.toString(),
          if (albumCount != null) 'albumCount': albumCount.toString(),
          if (songCount != null) 'songCount': songCount.toString(),
        },
      );

      final searchResult = response['searchResult3'];
      if (searchResult == null) {
        return SearchResult(artists: [], albums: [], songs: []);
      }

      final artists =
          (searchResult['artist'] as List?)
              ?.map((e) => Artist.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];

      final albums =
          (searchResult['album'] as List?)
              ?.map((e) => Album.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];

      final songs =
          (searchResult['song'] as List?)
              ?.map((e) => Song.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];

      return SearchResult(artists: artists, albums: albums, songs: songs);
    } catch (e) {
      Logger.error('Failed to search', e);
      rethrow;
    }
  }

  /// 收藏/取消收藏歌曲
  Future<void> setSongStarred(String songId, bool starred) async {
    try {
      await _apiClient.get(
        starred ? ApiConstants.star : ApiConstants.unstar,
        queryParameters: {'id': songId},
      );
    } catch (e) {
      Logger.error('Failed to set song starred', e);
      rethrow;
    }
  }

  /// 收藏/取消收藏专辑
  Future<void> setAlbumStarred(String albumId, bool starred) async {
    try {
      await _apiClient.get(
        starred ? ApiConstants.star : ApiConstants.unstar,
        queryParameters: {'albumId': albumId},
      );
    } catch (e) {
      Logger.error('Failed to set album starred', e);
      rethrow;
    }
  }

  /// 收藏/取消收藏歌手
  Future<void> setArtistStarred(String artistId, bool starred) async {
    try {
      await _apiClient.get(
        starred ? ApiConstants.star : ApiConstants.unstar,
        queryParameters: {'artistId': artistId},
      );
    } catch (e) {
      Logger.error('Failed to set artist starred', e);
      rethrow;
    }
  }

  /// 获取收藏列表
  Future<StarredResult> getStarred() async {
    try {
      final response = await _apiClient.get(ApiConstants.getStarred2);

      final starred = response['starred2'];
      if (starred == null) {
        return StarredResult(artists: [], albums: [], songs: []);
      }

      final artists =
          (starred['artist'] as List?)
              ?.map((e) => Artist.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];

      final albums =
          (starred['album'] as List?)
              ?.map((e) => Album.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];

      final songs =
          (starred['song'] as List?)
              ?.map((e) => Song.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];

      return StarredResult(
        artists: artists,
        albums: albums,
        songs: songs,
        // 总数以服务端字段为准（与 Web 收藏页一致：分页/缺失引用时
        // 列表长度可能小于总数）。
        artistTotal: (starred['artistTotal'] as num?)?.toInt(),
        albumTotal: (starred['albumTotal'] as num?)?.toInt(),
        songTotal: (starred['songTotal'] as num?)?.toInt(),
      );
    } catch (e) {
      Logger.error('Failed to get starred', e);
      rethrow;
    }
  }

  /// 获取单曲详情
  Future<Song?> getSong(String songId) async {
    try {
      final response = await _apiClient.get(
        ApiConstants.getSong,
        queryParameters: {'id': songId},
      );

      final songData = response['song'];
      if (songData == null) return null;

      final song = Song.fromJson(songData as Map<String, dynamic>);
      Logger.infoWithTag(
        _musicRepoLogTag,
        'getSong loaded songId=$songId '
        'title="${song.title.trim()}" '
        'artist="${(song.artist ?? '').trim()}" '
        'album="${(song.album ?? '').trim()}" '
        'path="${(song.path ?? '').trim()}"',
      );
      return song;
    } catch (e) {
      Logger.error('Failed to get song: $songId', e);
      return null;
    }
  }
}

/// 专辑详情（包含歌曲列表）
class AlbumDetail {
  final Album album;
  final List<Song> songs;

  AlbumDetail({required this.album, required this.songs});
}

/// 歌手详情（包含专辑列表和歌曲）
class ArtistDetail {
  final Artist artist;
  final List<Album> albums;
  final List<Song> songs;

  ArtistDetail({
    required this.artist,
    required this.albums,
    this.songs = const [],
  });
}

/// 搜索结果
class SearchResult {
  final List<Artist> artists;
  final List<Album> albums;
  final List<Song> songs;

  SearchResult({
    required this.artists,
    required this.albums,
    required this.songs,
  });

  bool get isEmpty => artists.isEmpty && albums.isEmpty && songs.isEmpty;
}

/// 收藏结果
///
/// 除三类收藏列表外，还保存服务端 `getStarred2` 返回的 `songTotal` /
/// `albumTotal` / `artistTotal`（对齐 Web 收藏页的分栏计数来源）。
/// 未显式给出总数时（本地缓存或测试构造）回退为列表长度。
class StarredResult {
  final List<Artist> artists;
  final List<Album> albums;
  final List<Song> songs;
  final int? _artistTotal;
  final int? _albumTotal;
  final int? _songTotal;

  StarredResult({
    required this.artists,
    required this.albums,
    required this.songs,
    int? artistTotal,
    int? albumTotal,
    int? songTotal,
  }) : _artistTotal = artistTotal,
       _albumTotal = albumTotal,
       _songTotal = songTotal;

  int get artistTotal => _artistTotal ?? artists.length;
  int get albumTotal => _albumTotal ?? albums.length;
  int get songTotal => _songTotal ?? songs.length;

  bool get isEmpty => artists.isEmpty && albums.isEmpty && songs.isEmpty;
}
