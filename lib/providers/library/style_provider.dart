import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/data/models/genre.dart';
import 'package:musicflow_client/data/models/keyword.dart';
import 'package:musicflow_client/providers/api/music_provider.dart';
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
