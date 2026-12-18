/// 歌单全量曲目分页调度（PF-6）：纯 Dart 实现，不依赖 Flutter，
/// 供 `tool/bench/playlist_paging_bench.dart` 直接复用生产逻辑。
library;

/// 全量拉取每页条数（服务端上限较大，取 200 控制单页体积与解析粒度）。
const int kPlaylistTracksPageSize = 200;

/// 每批并行拉取的页数（批内各页独立解析、互不等待）。
const int kPlaylistMaxParallelPages = 4;

/// 全量拉取歌单曲目（供「播放全部 / 非默认排序 / 加入播放列表」使用）。
///
/// 调度语义（与旧实现保持一致）：
/// 1. 先取第 1 页拿到 `total`，不足一页或已取满即返回；
/// 2. 剩余页按每批最多 [maxParallel] 页并行拉取，批内按页码顺序拼接结果，
///    避免完成顺序乱序影响队列顺序；
/// 3. 任一页为空即认为已取完（与串行版本一样防止服务端分页漂移时死循环）；
/// 4. 累计条数达到 `total` 即停止。
Future<List<T>> fetchAllPlaylistTracks<T>({
  required Future<({List<T> items, int total})> Function(int page, int pageSize)
  fetchPage,
  int pageSize = kPlaylistTracksPageSize,
  int maxParallel = kPlaylistMaxParallelPages,
}) async {
  final first = await fetchPage(1, pageSize);
  final songs = <T>[...first.items];
  final total = first.total;
  if (first.items.isEmpty || songs.length >= total) return songs;

  final lastPage = (total + pageSize - 1) ~/ pageSize;
  var page = 2;
  while (page <= lastPage && songs.length < total) {
    final end = page + maxParallel - 1 < lastPage
        ? page + maxParallel - 1
        : lastPage;
    final batch = <int>[for (var p = page; p <= end; p++) p];
    final results = await Future.wait(batch.map((p) => fetchPage(p, pageSize)));
    var stop = false;
    for (final res in results) {
      if (res.items.isEmpty) {
        // 与串行版本一致：遇到空页即认为已取完，不再继续后续批次。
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
