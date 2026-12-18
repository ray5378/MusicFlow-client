import 'package:musicflow_client/core/constants/api_constants.dart';
import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/data/models/playlist.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/data/repositories/parse_schedule.dart';
import 'package:musicflow_client/data/sources/subsonic_api_client.dart';

/// 容忍性解析曲目列表（顶层函数，可交给后台 isolate 执行，PF-4）：
/// 逐条 try/catch，跳过损坏/字段不兼容的单首歌曲；返回成功列表与被跳过条数
/// （告警日志由调用方在主 isolate 记录，避免 isolate 内日志丢失）。
/// 兼容直接歌曲对象(所有字段平铺)与 {song:{...}} 嵌套两种返回。
({List<Song> items, int broken}) _parsePlaylistTracksTolerant(List rawList) {
  final result = <Song>[];
  var broken = 0;
  for (final e in rawList) {
    if (e is! Map || e.isEmpty) continue;
    // 嵌套形式 {song:{...}} 时取内层;平铺时直接用元素本身。
    final embedded = e['song'];
    final songJson = embedded is Map ? embedded : e;
    if (songJson.isEmpty) continue;
    try {
      result.add(Song.fromJson(Map<String, dynamic>.from(songJson)));
    } catch (_) {
      broken++;
    }
  }
  return (items: result, broken: broken);
}

/// 歌单仓库
class PlaylistRepository {
  final SubsonicApiClient _apiClient;

  PlaylistRepository(this._apiClient);

  /// 单页歌单(窗口化加载):对齐 Web 前端 useCardGrid 的 RangeFetcher,
  /// 走 /rest/api/v1/playlists 服务端分页(page/pageSize/query/local/favorite)。
  /// [favoriteOnly] 为 true 时仅返回「当前用户已收藏」的歌单(我喜欢-歌单分区)。
  Future<({List<Playlist> items, int total})> getPlaylistsPage(
    int page,
    int pageSize, {
    String query = '',
    bool favoriteOnly = false,
  }) async {
    final data =
        await _apiClient.getRaw(
              '/rest/api/v1/playlists',
              queryParameters: <String, String>{
                'page': page.toString(),
                'pageSize': pageSize.toString(),
                if (query.isNotEmpty) 'query': query,
                if (favoriteOnly) 'favorite': '1',
              },
            )
            as Map<String, dynamic>;
    final items = _parsePlaylists(
      (data['items'] ?? data['playlists']) as List? ?? [],
    );
    final total = (data['total'] as num?)?.toInt() ?? items.length;
    return (items: items, total: total);
  }

  /// 最近更新的歌单:走 `GET /rest/api/v1/home/recent-playlists?limit=N`。
  ///
  /// 服务端已按 `updated_at` 倒序取前 [limit] 条(limit 默认 20,服务端已 clamp
  /// 到 1..100),**响应顺序即展示顺序**,客户端不再二次排序、不再翻页。
  /// 对比旧实现(`getPlaylists(size: 50)` + 客户端按 changed 倒序再截 20):
  /// 省掉 50 条冗余传输,且排序口径由服务端单点决定,避免两端不一致。
  Future<List<Playlist>> getRecentPlaylists({int limit = 20}) async {
    try {
      final data = await _apiClient.getRaw(
        '/rest/api/v1/home/recent-playlists',
        queryParameters: <String, String>{'limit': limit.toString()},
      );
      if (data is! Map<String, dynamic>) {
        Logger.warnWithTag(
          'PLAYLIST',
          'recent-playlists unexpected body type: ${data.runtimeType}',
        );
        return <Playlist>[];
      }
      return _parsePlaylists(data['items'] as List? ?? const <dynamic>[]);
    } catch (e) {
      Logger.error('Failed to get recent playlists', e);
      rethrow;
    }
  }

  /// 收藏 / 取消收藏歌单:POST /rest/api/v1/playlists/:id/favorite。
  /// 返回服务端处理结果,失败抛异常由上层统一提示。
  Future<bool> setPlaylistFavorite(String playlistId, bool favorite) async {
    final data =
        await _apiClient.postRaw(
              '/rest/api/v1/playlists/$playlistId/favorite',
              data: <String, dynamic>{'favorite': favorite},
            )
            as Map<String, dynamic>;
    return data['success'] == true;
  }

  /// 单页歌单曲目(窗口化加载):走 /rest/api/v1/playlists/:id/tracks 分页。
  Future<({List<Song> items, int total})> getPlaylistTracksPage(
    String playlistId,
    int page,
    int pageSize,
  ) async {
    final data =
        await _apiClient.getRaw(
              '/rest/api/v1/playlists/$playlistId/tracks',
              queryParameters: <String, String>{
                'page': page.toString(),
                'pageSize': pageSize.toString(),
              },
            )
            as Map<String, dynamic>;

    // 兼容两种返回:直接 entries 数组 或 {items,total}。
    Object? rawItems = data['entries'] ?? data['items'];
    // 容忍性解析（与 music_repository 同款阈值调度，PF-4）：小页就地解析，
    // 大页交给后台 isolate。坏条目不抛异常、只跳过并记录告警。
    final rawList = rawItems is List ? rawItems : const <dynamic>[];
    final parsed = await parseListWithThreshold(
      rawList,
      _parsePlaylistTracksTolerant,
    );
    if (parsed.broken > 0) {
      Logger.warnWithTag(
        'PLAYLIST',
        'skip ${parsed.broken} broken track entries (playlistId=$playlistId page=$page)',
      );
    }
    final list = parsed.items;
    final total =
        (data['total'] as num?)?.toInt() ??
        (data['matched'] as num?)?.toInt() ??
        list.length;
    return (items: list, total: total);
  }

  /// 轻量歌单元数据(不含曲目列表):走 tracks 分页接口 page=1&pageSize=1,
  /// 只取响应里的 playlist 元数据(name/songCount/duration/coverArt/public/owner),
  /// 避免为打开歌单头部而一次性拉取全部曲目(对齐音乐库页的窗口化加载)。
  Future<Playlist?> getPlaylistMeta(String playlistId) async {
    final data =
        await _apiClient.getRaw(
              '/rest/api/v1/playlists/$playlistId/tracks',
              queryParameters: <String, String>{'page': '1', 'pageSize': '1'},
            )
            as Map<String, dynamic>;
    final meta = data['playlist'] as Map<String, dynamic>?;
    if (meta == null) return null;
    return Playlist.fromJson(meta);
  }

  /// 拉取歌单全部曲目(逐页循环,pageSize=200):供「播放全部 / 非默认排序 /
  /// 加入播放列表」等需要完整顺序表的操作使用,渲染层仍保持窗口化不回退全量。
  ///
  /// 普通歌单(≤200 首)仅 1 次请求;大歌单不再逐页串行,每批最多 [maxParallel]
  /// 页并行拉取后按页码顺序拼接——等待从「页数 × 单页往返」降为「批数 × 单页
  /// 往返」(4000+ 首:20 个串行往返 → 6 个),避免点行/播放全部后长时间无反应。
  Future<List<Song>> getAllPlaylistSongs(String playlistId) async {
    const pageSize = 200;
    const maxParallel = 4;
    final first = await getPlaylistTracksPage(playlistId, 1, pageSize);
    final songs = <Song>[...first.items];
    final total = first.total;
    if (first.items.isEmpty || songs.length >= total) return songs;
    final lastPage = (total + pageSize - 1) ~/ pageSize;
    var page = 2;
    while (page <= lastPage && songs.length < total) {
      final end = page + maxParallel - 1 < lastPage
          ? page + maxParallel - 1
          : lastPage;
      final batch = <int>[for (var p = page; p <= end; p++) p];
      final results = await Future.wait(
        batch.map((p) => getPlaylistTracksPage(playlistId, p, pageSize)),
      );
      var stop = false;
      for (final res in results) {
        if (res.items.isEmpty) {
          // 与串行版本一致:遇到空页即认为已取完,不再继续后续批次。
          stop = true;
          break;
        }
        songs.addAll(res.items);
      }
      if (stop || songs.length >= total) break;
      page = end + 1;
    }
    return songs;
  }

  /// 触发歌单自动匹配(播放器 / 客户端「起播即补」的显式入口)。
  ///
  /// 服务端会自己挑当次启用了匹配能力的在线源,调用方**无需**指定 provider:
  /// 本地歌单没有 providerId,走 /v1/online/:providerId/match-playlist 无从入手。
  /// 只登记任务即返回(服务端 fire-and-forget,还要去抢全局批量闸),
  /// 进度由调用方重新拉歌单观察 —— 因此这里绝不 await 匹配本身。
  Future<bool> triggerPlaylistAutoMatch(String playlistId) async {
    try {
      final data =
          await _apiClient.postRaw(
                '/rest/api/v1/playlist/$playlistId/auto-match',
              )
              as Map<String, dynamic>;
      return data['started'] == true || data['success'] == true;
    } catch (e) {
      Logger.warnWithTag(
        'AUTO-MATCH',
        'auto-match trigger failed for playlist $playlistId: $e',
      );
      return false;
    }
  }

  /// 获取所有歌单。
  ///
  /// 可选 [size]:服务端分页参数,按 updatedAt 倒序取前 [size] 条
  /// (服务端 /rest/getPlaylists 已支持 size/offset);不传 = 全量(旧行为),
  /// 全量调用方(playlistsProvider 等)不受影响。
  Future<List<Playlist>> getPlaylists({int? size}) async {
    try {
      final response = await _apiClient.get(
        ApiConstants.getPlaylists,
        queryParameters: size == null
            ? null
            : <String, dynamic>{'size': size.toString()},
      );

      final playlistList = response['playlists']?['playlist'] as List?;
      if (playlistList == null) return [];

      return _parsePlaylists(playlistList);
    } catch (e) {
      Logger.error('Failed to get playlists', e);
      rethrow;
    }
  }

  /// 容忍性解析歌单列表：逐条 try/catch，跳过个别损坏/不兼容歌单。
  /// 否则一条坏歌单会让 Playlist.fromJson 抛异常，整批歌单解析失败，
  /// 被上游误判为「网络异常」→ 首页「最新更新歌单/全部歌单」一直加载不出。
  static List<Playlist> _parsePlaylists(List rawList) {
    final result = <Playlist>[];
    for (final e in rawList) {
      if (e is! Map || e.isEmpty) continue;
      try {
        result.add(Playlist.fromJson(Map<String, dynamic>.from(e)));
      } catch (err) {
        Logger.warnWithTag('PLAYLIST', 'skip broken playlist entry', err);
      }
    }
    return result;
  }

  /// 获取歌单详情（包含歌曲列表）
  Future<Playlist?> getPlaylist(String playlistId) async {
    try {
      final response = await _apiClient.get(
        ApiConstants.getPlaylist,
        queryParameters: {'id': playlistId},
      );

      final playlistData = response['playlist'];
      if (playlistData == null) return null;

      return Playlist.fromJson(playlistData as Map<String, dynamic>);
    } catch (e) {
      Logger.error('Failed to get playlist', e);
      rethrow;
    }
  }

  /// 创建歌单
  Future<Playlist?> createPlaylist({
    required String name,
    List<String>? songIds,
  }) async {
    try {
      final queryParams = {
        'name': name,
        if (songIds != null && songIds.isNotEmpty) 'songId': songIds,
      };

      final response = await _apiClient.get(
        ApiConstants.createPlaylist,
        queryParameters: queryParams,
        allowFallbackRetry: false,
      );

      final playlistData = response['playlist'];
      if (playlistData == null) return null;

      return Playlist.fromJson(playlistData as Map<String, dynamic>);
    } catch (e) {
      Logger.error('Failed to create playlist', e);
      rethrow;
    }
  }

  /// 更新歌单
  Future<void> updatePlaylist({
    required String playlistId,
    String? name,
    String? comment,
    bool? public,
    List<String>? songIdsToAdd,
    List<int>? songIndexesToRemove,
  }) async {
    try {
      final queryParams = {
        'playlistId': playlistId,
        if (name != null) 'name': name,
        if (comment != null) 'comment': comment,
        if (public != null) 'public': public.toString(),
        if (songIdsToAdd != null && songIdsToAdd.isNotEmpty)
          'songIdToAdd': songIdsToAdd,
        if (songIndexesToRemove != null && songIndexesToRemove.isNotEmpty)
          'songIndexToRemove': songIndexesToRemove
              .map((i) => i.toString())
              .toList(),
      };

      await _apiClient.get(
        ApiConstants.updatePlaylist,
        queryParameters: queryParams,
        allowFallbackRetry: false,
      );
    } catch (e) {
      Logger.error('Failed to update playlist', e);
      rethrow;
    }
  }

  /// 删除歌单
  Future<void> deletePlaylist(String playlistId) async {
    try {
      await _apiClient.get(
        ApiConstants.deletePlaylist,
        queryParameters: {'id': playlistId},
        allowFallbackRetry: false,
      );
    } catch (e) {
      Logger.error('Failed to delete playlist', e);
      rethrow;
    }
  }
}
