// ==================== 本地搜索「完整显示」回归守卫(2026-12-02) ====================
//
// 事故:本地搜索每类只请求首屏 12 条(kLocalSearchPageSize),且结果块没有加载更多。
// 搜「泪海」命中 53 条时 App 只能看到 12 条,而旧服务端排序又把专辑同名、歌名无关的
// 曲目排在前 14 —— 用户看到的 12 条里没有一条是真正的《泪海》。
//
// 修复:四类本地搜索(歌曲/专辑/歌手/歌单)统一走 _fetchLocalPage 逐页取满。
// 这条链的破坏同样是**静默的**:编译通过、页面正常,只是「结果又只剩一屏了」。
// 本守卫静态钉住接线;行为覆盖见 b33b_local_search_providers_test.dart(多页取满用例)。
import "dart:io";

import "package:flutter_test/flutter_test.dart";

void main() {
  test("四类本地搜索必须分页取满,不得退回 12 条首屏", () {
    final source = File(
      "lib/features/search/local_search_providers.dart",
    ).readAsStringSync();

    // 旧的 12 条首屏常量不得回流
    expect(source.contains("kLocalSearchPageSize"), isFalse);
    expect(source.contains("pageSize = 12"), isFalse);

    // 取满上限必须存在且大于首屏 12 条
    final limit = RegExp(
      r"const int kLocalSearchMaxItems = (\d+);",
    ).firstMatch(source);
    expect(limit, isNotNull, reason: "缺少 kLocalSearchMaxItems 上限");
    expect(int.parse(limit!.group(1)!), greaterThan(12));

    // 歌曲/专辑/歌手/歌单四类都必须走分页取满 helper
    final wired = RegExp(
      r"_fetchLocalPage<(Song|Album|Artist|Playlist)>",
    ).allMatches(source).length;
    expect(wired, 4, reason: "四类本地搜索必须统一走 _fetchLocalPage");

    // 不得再出现「只请求第 0 页 12 条」的旧调用
    expect(
      RegExp(r"get(Songs|Albums|Artists|Playlists)Page\(0,").hasMatch(source),
      isFalse,
      reason: "不得退回单页取数(page=0)",
    );
  });
}
