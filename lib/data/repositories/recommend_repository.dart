import 'package:musicflow_client/core/utils/logger.dart';
import 'package:musicflow_client/core/l10n/localizations.dart';
import 'package:musicflow_client/data/models/keyword.dart';
import 'package:musicflow_client/data/models/recommend.dart';
import 'package:musicflow_client/data/sources/subsonic_api_client.dart';

/// 首页推荐仓库:对接主项目内部端点(非 Subsonic),
/// 获取固定推荐卡与不同插件的平台推荐歌单。
class RecommendRepository {
  final SubsonicApiClient _apiClient;

  RecommendRepository(this._apiClient);

  /// 首页分区清单:服务端决定首页展示哪些分区及其顺序。
  /// 端点位于 OpenSubsonic rest 路由,响应可能包在 subsonic-response 内,
  /// 此处兼容 unwrapped 与 wrapped 两种形态。加载失败由调用方兜底(回落默认顺序)。
  Future<List<HomeSection>> getHomeSections() async {
    try {
      final data = await _apiClient.getRaw('/rest/api/v1/home/sections');
      final body = data is Map<String, dynamic>
          ? (data['subsonic-response'] is Map<String, dynamic>
              ? data['subsonic-response'] as Map<String, dynamic>
              : data)
          : <String, dynamic>{};
      final homeSections = body['homeSections'];
      final sections = homeSections is Map<String, dynamic>
          ? homeSections['sections'] as List?
          : (body['sections'] as List?);
      return sections
              ?.whereType<Map<String, dynamic>>()
              .map(HomeSection.fromJson)
              .toList() ??
          const <HomeSection>[];
    } catch (e) {
      Logger.error('Failed to get home sections', e);
      rethrow;
    }
  }

  /// 首页固定推荐卡(每日推荐/今日漫游/本地推荐等)
  Future<List<HomeCard>> getHomeCards() async {
    try {
      final data = await _apiClient.getRaw(
        '/rest/api/v1/recommend/home-cards',
      );
      // [D-039] 缺陷：未做 Map 形态判断，getRaw 返回 null / List 时这里会抛。
      //   同文件 getHomeSections 已做 data is Map<String,dynamic> 兼容，写法不一致。
      //   建议：与 getHomeSections 对齐，先判形态再取键。
      //   守卫用例：test/data/repositories/b30p_recommend_repository_cov_test.dart 异常形态用例。
      final cards = data['cards'] as List? ?? [];
      return cards
          .map((e) => HomeCard.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      Logger.error('Failed to get home cards', e);
      rethrow;
    }
  }

  /// 首页「为你推荐」聚合区块:服务端一次算好的「固定卡 + 随机补位」快照。
  ///
  /// 对应 `GET /rest/api/v1/home/recommend-section`。返回体形态见
  /// [HomeRecommendSection.fromJson]。请求失败向上抛,由 provider 统一兜底
  /// (置 `homeCardsLoadFailedProvider` 并返回空区块)。
  Future<HomeRecommendSection> getHomeRecommendSection() async {
    try {
      final data = await _apiClient.getRaw(
        '/rest/api/v1/home/recommend-section',
      );
      // 与 getHomeSections 对齐:先判 Map 形态再取键,避免 getRaw 返回
      // null / List 时抛 CastError。同时兼容 subsonic-response 包裹形态。
      final body = data is Map<String, dynamic>
          ? (data['subsonic-response'] is Map<String, dynamic>
              ? data['subsonic-response'] as Map<String, dynamic>
              : data)
          : <String, dynamic>{};
      return HomeRecommendSection.fromJson(body);
    } catch (e) {
      Logger.error('Failed to get home recommend section', e);
      rethrow;
    }
  }

  /// 不同插件的平台推荐频道(网易云/QQ 等)及提供方 providerId。
  /// providerId 用于把未入库的推荐歌单经 /v1/online/:providerId/recommend/import
  /// 导入成本地库歌单(返回真实 library playlistId 后播放,与主项目一致)。
  Future<RecommendResult> getRecommend() async {
    try {
      final data = await _apiClient.getRaw('/rest/api/v1/recommend');
      final providerId = data['providerId'] as String? ?? '';
      final channels = data['channels'] as List? ?? [];
      return RecommendResult(
        providerId: providerId,
        channels: channels
            .map((e) => RecommendChannel.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
    } catch (e) {
      Logger.error('Failed to get recommend channels', e);
      rethrow;
    }
  }

  /// 已入库的平台推荐歌单:经 /v1/online/:providerId/recommend/local
  /// 按远程歌单 id 反查本地 library playlistId;未找到返回 null。
  /// 用于「已入库的直接打开、未入库的才导入刷新」。
  Future<String?> findImportedPlaylistId(
    String providerId,
    String remoteId,
  ) async {
    try {
      final data = await _apiClient.getRaw(
        '/rest/api/v1/online/$providerId/recommend/local',
      );
      final list = data['playlists'] as List? ?? [];
      for (final e in list.whereType<Map>()) {
        if ((e['_remoteId'] as String? ?? '') == remoteId) {
          return e['id'] as String?;
        }
      }
      return null;
    } catch (e) {
      Logger.error('Failed to find imported recommend playlist', e);
      return null;
    }
  }

  /// 导入一个平台推荐歌单到本地库,返回真实 library playlistId。
  /// 与主项目一致:点推荐歌单即「导入(幂等 upsert)」,再以其 library id 播放。
  Future<String> importRecommendPlaylist(
    String providerId,
    Map<String, dynamic> info,
  ) async {
    try {
      final data = await _apiClient.postRaw(
        '/rest/api/v1/online/$providerId/recommend/import',
        data: info,
      ) as Map<String, dynamic>;
      if (data['success'] != true || data['playlistId'] == null) {
        throw Exception(data['error']?.toString() ?? l10nNowCurrent().import_recommend_playlist_failed);
      }
      return data['playlistId'] as String;
    } catch (e) {
      Logger.error('Failed to import recommend playlist', e);
      rethrow;
    }
  }
  /// 本地随机歌单(按平台分组):经 /v1/local-recommend 获取本地库随机歌单。
  /// 返回的歌单均为已入库本地歌单,可用其 id 直接打开/播放。
  Future<List<LocalRecommendChannel>> getLocalRecommend() async {
    try {
      final data = await _apiClient.getRaw('/rest/api/v1/local-recommend');
      final channels = data['channels'] as List? ?? [];
      return channels
          .map((e) => LocalRecommendChannel.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      Logger.error('Failed to get local recommend channels', e);
      rethrow;
    }
  }

  /// 某频道的**全部**歌单(类合歌单 / 榜单 / 本地随机全量)。
  /// 经 /v1/local-recommend/channel 获取(后端按插件 TTL 缓存 + last-good + SWR)。
  /// 后端返回 channel:null(该频道暂无数据)时返回空歌单频道。
  Future<LocalRecommendChannel> getLocalRecommendChannel({
    required String pluginId,
    required String source,
  }) async {
    try {
      final data = await _apiClient.getRaw(
        '/rest/api/v1/local-recommend/channel',
        queryParameters: <String, String>{
          'pluginId': pluginId,
          'source': source,
        },
      );
      if (data is! Map || data['success'] != true) {
        throw Exception(
          data is Map
              ? (data['error']?.toString() ?? 'channel load failed')
              : 'channel load failed',
        );
      }
      final ch = data['channel'];
      if (ch is Map) {
        return LocalRecommendChannel.fromJson(Map<String, dynamic>.from(ch));
      }
      return LocalRecommendChannel(
        source: source,
        pluginId: pluginId,
        name: '',
        count: 0,
        playlists: const <LocalRecommendPlaylist>[],
      );
    } catch (e) {
      Logger.error('Failed to get local recommend channel', e);
      rethrow;
    }
  }

  /// 关键词漫游关键词列表(内置插件 keyword-roam,按配置顺序,含 0 计数)。
  /// 插件停用时服务端返回空 items(附 disabled 标记),这里自然得到空列表。
  Future<List<KeywordItem>> getKeywords() async {
    try {
      final data = await _apiClient.getRaw('/rest/api/v1/keywords');
      if (data is! Map) return const <KeywordItem>[];
      final items = data['items'] as List? ?? const <dynamic>[];
      return items
          .whereType<Map<String, dynamic>>()
          .map(KeywordItem.fromJson)
          .toList();
    } catch (e) {
      Logger.error('Failed to get keyword list', e);
      rethrow;
    }
  }

  /// 某关键词命中的歌单分页(只含歌单,不含歌曲)。
  Future<KeywordPlaylistsPage> getKeywordPlaylists(
    String keywordId, {
    int page = 1,
    int pageSize = 25,
    String query = '',
  }) async {
    try {
      final data = await _apiClient.getRaw(
        '/rest/api/v1/keywords/${Uri.encodeComponent(keywordId)}/playlists',
        queryParameters: <String, String>{
          'page': page.toString(),
          'pageSize': pageSize.toString(),
          if (query.isNotEmpty) 'query': query,
        },
      );
      if (data is! Map) return const KeywordPlaylistsPage.empty();
      return KeywordPlaylistsPage.fromJson(Map<String, dynamic>.from(data));
    } catch (e) {
      Logger.error('Failed to get keyword playlists', e);
      rethrow;
    }
  }
}
