/// 歌单曲目页解码 + 解析（PF-6）：纯 Dart 实现，不依赖 Flutter，供仓库与
/// `tool/bench/playlist_paging_bench.dart` 直接复用生产逻辑。
library;

import 'dart:convert';
import 'dart:isolate';

import 'package:musicflow_client/data/models/song.dart';

/// 响应体超过该字符数时把 `jsonDecode + 模型解析` 合并进一个后台 isolate。
/// 与 Dio `BackgroundTransformer` 的 50KB 规则保持一致：低于该体积就地解析
/// 更快，高于该体积则本来就要进 isolate，合并后省掉一次 Map 图跨 isolate 拷贝。
const int kPlaylistDecodeIsolateThresholdChars = 50 * 1024;

/// 解码并解析一页歌单曲目后的结果。
/// `broken` 为被跳过的损坏条目数（由调用方在主 isolate 记录告警）。
typedef PlaylistTracksPageResult = ({List<Song> items, int broken, int total});

/// 容忍性解析曲目列表（顶层函数，可交给后台 isolate 执行）：
/// 逐条 try/catch，跳过损坏/字段不兼容的单首歌曲，避免整批崩。
/// 兼容直接歌曲对象(所有字段平铺)与 {song:{...}} 嵌套两种返回。
({List<Song> items, int broken}) parsePlaylistTracksTolerant(List rawList) {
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

/// 在 isolate 内完成的「JSON 文本 → 曲目模型」解码解析入口（顶层函数）。
///
/// 兼容两种返回：直接 entries/items 数组，或带 `total`/`matched` 的分页包装。
PlaylistTracksPageResult decodeAndParsePlaylistTracksPage(String body) {
  final data = jsonDecode(body) as Map<String, dynamic>;
  final rawItems = data['entries'] ?? data['items'];
  final rawList = rawItems is List ? rawItems : const <dynamic>[];
  final parsed = parsePlaylistTracksTolerant(rawList);
  final total =
      (data['total'] as num?)?.toInt() ??
      (data['matched'] as num?)?.toInt() ??
      parsed.items.length;
  return (items: parsed.items, broken: parsed.broken, total: total);
}

/// 按阈值调度歌单曲目页的解码解析（PF-6）：
/// - [offload] 为 true（如整单拉取的 200 条/页）或响应体达到
///   [isolateThresholdChars] 时：同一后台 isolate 内完成 `jsonDecode` 与
///   逐条模型解析，只回传模型列表与坏条目计数；
/// - 否则为主 isolate 就地解析小页，避免 isolate 调度开销。
Future<PlaylistTracksPageResult> decodePlaylistTracksPageText(
  String body, {
  bool offload = false,
  int isolateThresholdChars = kPlaylistDecodeIsolateThresholdChars,
}) async {
  if (!offload && body.length < isolateThresholdChars) {
    return decodeAndParsePlaylistTracksPage(body);
  }
  return Isolate.run(() => decodeAndParsePlaylistTracksPage(body));
}
