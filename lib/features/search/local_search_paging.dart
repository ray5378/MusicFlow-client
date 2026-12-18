/// 本地搜索分页调度（PF-5）：纯 Dart 实现，不依赖 Flutter，
/// 供 `tool/bench/search_paging_bench.dart` 直接复用生产逻辑。
library;

/// 一页本地搜索结果(本页条目 + 服务端总数)。
typedef LocalSearchPage<T> = ({List<T> items, int total});

/// 本地搜索单次请求条数（服务端 /v1/songs 等上限 2000，取 200 控制单页大小）。
const int kLocalSearchFetchPageSize = 200;

/// 分页取满本地搜索结果（最多 [maxItems] 条）。
///
/// 调度策略（PF-5）：
/// 1. 先取首页拿到 `total`；
/// 2. 按 `min(total, maxItems)` 算出真正需要的总页数，剩余页一次性并行批取，
///    再按页码顺序拼接 —— 把「页数 × 单页往返」压缩为「首页 + 1 批」；
/// 3. 拼接时遇到空页即停止（与串行版一致，避免服务端分页漂移时继续吞入）；
/// 4. 结果严格截断到 [maxItems]，保留服务端排序与 `total` 口径。
Future<LocalSearchPage<T>> fetchLocalSearchPage<T>(
  Future<LocalSearchPage<T>> Function(int page, int pageSize) fetch, {
  required int maxItems,
  int pageSize = kLocalSearchFetchPageSize,
}) async {
  final first = await fetch(1, pageSize);
  final all = <T>[...first.items];
  final total = first.total;
  if (first.items.isEmpty || all.length >= total || all.length >= maxItems) {
    return (items: all, total: total);
  }

  // 首页已拿到 total：只请求覆盖上限所需的页，不拉多余页。
  final limit = total < maxItems ? total : maxItems;
  final lastPage = (limit + pageSize - 1) ~/ pageSize;
  if (lastPage <= 1) return (items: all, total: total);

  final rest = await Future.wait(<Future<LocalSearchPage<T>>>[
    for (var page = 2; page <= lastPage; page++) fetch(page, pageSize),
  ]);
  for (final result in rest) {
    // 与串行版一致：遇到空页即认为已取完，不再拼接后续页。
    if (result.items.isEmpty) break;
    for (final item in result.items) {
      if (all.length >= maxItems) break;
      all.add(item);
    }
    if (all.length >= maxItems) break;
  }
  return (items: all, total: total);
}
