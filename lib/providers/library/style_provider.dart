import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/l10n/localizations.dart';
import 'package:musicflow_client/data/models/genre.dart';
import 'package:musicflow_client/data/models/keyword.dart';
import 'package:musicflow_client/providers/api/fetch_with_cache_fallback.dart';
import 'package:musicflow_client/providers/api/music_provider.dart';
import 'package:musicflow_client/providers/library/library_provider.dart';
import 'package:musicflow_client/providers/library/recommend_provider.dart';

/// 风格页流派列表(全库聚合,服务端按歌曲数倒序)。
final genresProvider = FutureProvider<List<GenreItem>>((ref) async {
  final repository = ref.watch(musicRepositoryProvider);
  if (repository == null) return const <GenreItem>[];
  return repository.getGenres();
});

/// 关键词漫游关键词列表(内置插件 keyword-roam,按配置顺序,含 0 计数)。
/// 插件停用/无关键词时服务端返回空 items,这里自然得到空列表(入口隐藏)。
final keywordsProvider = FutureProvider<List<KeywordItem>>((ref) async {
  final repository = ref.watch(recommendRepositoryProvider);
  if (repository == null) return const <KeywordItem>[];
  return repository.getKeywords();
});

/// 风格页「类合歌单」加载失败标记(供错误态/重试;成功或被缓存兜底即复位)。
final styleKeywordsLoadFailedProvider = StateProvider<bool>((ref) => false);

/// 风格页「类合歌单」全量列表(缓存优先 SWR,与首页平台推荐同款加载方式):
/// 先回缓存当帧秒出,后台单飞刷新写回;失败静默回落缓存,仅远程失败+无缓存才置失败标记。
final styleKeywordsProvider = FutureProvider<List<KeywordItem>>((ref) async {
  final repository = ref.watch(recommendRepositoryProvider);
  final cache = ref.watch(recommendCacheRepositoryProvider);
  final libraryId = ref.watch(activeLibraryProvider)?.id;
  if (repository == null || libraryId == null || libraryId.isEmpty) {
    return const <KeywordItem>[];
  }
  return fetchWithCacheFallback<List<KeywordItem>>(
    ref: ref,
    label: 'styleKeywords',
    fetch: () => repository.getKeywords(),
    cacheWrite: (items) async {
      if (items.isEmpty) return;
      await cache.saveKeywords(libraryId, items);
    },
    cacheRead: () => cache.getKeywords(libraryId),
    failedProvider: styleKeywordsLoadFailedProvider,
    errorMessage: l10nNowCurrent().core_network_error,
    emptyValue: const <KeywordItem>[],
    cacheFirst: true,
    refreshKey: libraryId,
  );
});

/// 关键词命中歌单分页查询参数(关键词 id + 页码 + 页大小)。
typedef KeywordPlaylistsQuery = ({String id, int page, int pageSize});

/// 某关键词命中的歌单分页(只含歌单,不含歌曲);按页缓存,供「加载更多」逐页追加。
final keywordPlaylistsProvider =
    FutureProvider.family<KeywordPlaylistsPage, KeywordPlaylistsQuery>((
  ref,
  args,
) async {
  final repository = ref.watch(recommendRepositoryProvider);
  if (repository == null) return const KeywordPlaylistsPage.empty();
  return repository.getKeywordPlaylists(
    args.id,
    page: args.page,
    pageSize: args.pageSize,
  );
});
