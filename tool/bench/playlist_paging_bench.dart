import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/data/repositories/parse_schedule.dart';
import 'package:musicflow_client/data/repositories/playlist_paging.dart';
import 'package:musicflow_client/data/repositories/playlist_tracks_decode.dart';

import 'bench_support.dart';

/// 大歌单全量拉取基准（PF-6）：4000 首 / 20 页 / 每批 4 页并行，固定 10ms
/// 单页模拟延迟 + 真实页面 JSON，对比三种解析路径（分页调度完全一致）：
/// - `legacy`：Dio 后台解码 + 主线程逐页模型解析（PF-4 之前）；
/// - `pf4`：Dio 后台解码 + PF-4 阈值调度（200 条页再进一次解析 isolate）；
/// - `pf6`：生产路径 `decodePlaylistTracksPageText`（同一 isolate 内解码+解析）。
///
/// 用法：dart run tool/bench/playlist_paging_bench.dart [4000]
/// stdout 仅输出确定性条数与校验和，耗时写 stderr。
const Duration kMockLatency = Duration(milliseconds: 10);
const int kPageSize = kPlaylistTracksPageSize;

int _totalSongs = 4000;
List<String> _pageTexts = const <String>[];
Duration _mockLatency = kMockLatency;

Future<String> _fetchPageText(int page) async {
  await Future<void>.delayed(_mockLatency);
  final index = page - 1;
  if (index < 0 || index >= _pageTexts.length) {
    return jsonEncode(<String, dynamic>{
      'entries': <dynamic>[],
      'total': _totalSongs,
    });
  }
  return _pageTexts[index];
}

/// 模拟 Dio `BackgroundTransformer`：>=50KB 的 JSON 文本在 isolate 内解码。
Future<Map<String, dynamic>> _decodeLikeDio(String text) async {
  final dynamic decoded = text.length >= kPlaylistDecodeIsolateThresholdChars
      ? await Isolate.run(() => jsonDecode(text))
      : jsonDecode(text);
  return decoded as Map<String, dynamic>;
}

int _totalOf(Map<String, dynamic> data, int parsedCount) =>
    (data['total'] as num?)?.toInt() ??
    (data['matched'] as num?)?.toInt() ??
    parsedCount;

List<dynamic> _rawItemsOf(Map<String, dynamic> data) {
  final rawItems = data['entries'] ?? data['items'];
  return rawItems is List ? rawItems : const <dynamic>[];
}

/// PF-4 之前的路径：解码后的 Map 在主 isolate 同步逐条解析。
Future<({List<Song> items, int total})> _fetchLegacy(
  int page,
  int pageSize,
) async {
  final text = await _fetchPageText(page);
  final data = await _decodeLikeDio(text);
  final parsed = parsePlaylistTracksTolerant(_rawItemsOf(data));
  return (items: parsed.items, total: _totalOf(data, parsed.items.length));
}

/// PF-4 路径：解码后的 Map 再按条数阈值送进解析 isolate。
Future<({List<Song> items, int total})> _fetchPf4(
  int page,
  int pageSize,
) async {
  final text = await _fetchPageText(page);
  final data = await _decodeLikeDio(text);
  final parsed = await parseListWithThreshold<({List<Song> items, int broken})>(
    _rawItemsOf(data),
    parsePlaylistTracksTolerant,
  );
  return (items: parsed.items, total: _totalOf(data, parsed.items.length));
}

/// PF-6 生产路径：同一 isolate 内完成 jsonDecode + 模型解析。
Future<({List<Song> items, int total})> _fetchPf6(
  int page,
  int pageSize,
) async {
  final text = await _fetchPageText(page);
  final parsed = await decodePlaylistTracksPageText(
    text,
    offload: pageSize >= kParseIsolateThreshold,
  );
  return (items: parsed.items, total: parsed.total);
}

Future<List<Song>> _run(
  Future<({List<Song> items, int total})> Function(int page, int pageSize)
  fetchPage,
) {
  return fetchAllPlaylistTracks<Song>(fetchPage: fetchPage);
}

typedef _Variant = ({String name, Future<List<Song>> Function() run});

/// 多轮交替计时取中位数：每轮轮转各变体执行顺序，抵消 230 等低配机器上
/// 机器负载漂移、GC 与 JIT 顺序带来的偏差。
Future<Map<String, int>> _measureInterleaved(
  List<_Variant> variants, {
  int rounds = 7,
}) async {
  final samples = <String, List<int>>{
    for (final v in variants) v.name: <int>[],
  };
  for (var round = 0; round < rounds; round++) {
    for (var i = 0; i < variants.length; i++) {
      final v = variants[(i + round) % variants.length];
      final sw = Stopwatch()..start();
      await v.run();
      samples[v.name]!.add(sw.elapsedMicroseconds);
    }
  }
  return <String, int>{
    for (final entry in samples.entries)
      entry.key: medianMicroseconds(entry.value),
  };
}

Future<void> main(List<String> args) async {
  final counts = parseCounts(args, const <int>[4000]);
  _totalSongs = counts.first;
  _pageTexts = <String>[
    for (var start = 0; start < _totalSongs; start += kPageSize)
      jsonEncode(<String, dynamic>{
        'entries': <Map<String, dynamic>>[
          for (var i = start; i < start + kPageSize && i < _totalSongs; i++)
            benchSong(i).toJson(),
        ],
        'total': _totalSongs,
      }),
  ];
  final pages = _pageTexts.length;

  final variants = <_Variant>[
    (name: 'legacy', run: () => _run(_fetchLegacy)),
    (name: 'pf4', run: () => _run(_fetchPf4)),
    (name: 'pf6', run: () => _run(_fetchPf6)),
  ];

  // 预热 JIT 与 isolate 启动路径。
  final warmLegacy = await _run(_fetchLegacy);
  final warmPf4 = await _run(_fetchPf4);
  final warmPf6 = await _run(_fetchPf6);

  final legacy = await _run(_fetchLegacy);
  final pf4 = await _run(_fetchPf4);
  final pf6 = await _run(_fetchPf6);

  final legacyChecksum = checksumSongs(legacy);
  final pf4Checksum = checksumSongs(pf4);
  final pf6Checksum = checksumSongs(pf6);
  final match =
      legacy.length == pf4.length &&
      legacy.length == pf6.length &&
      legacyChecksum == pf4Checksum &&
      legacyChecksum == pf6Checksum &&
      pf4Checksum == pf6Checksum;
  stdout.writeln(
    'playlist_paging songs=$_totalSongs pages=$pages '
    'legacyChecksum=$legacyChecksum pf4Checksum=$pf4Checksum '
    'pf6Checksum=$pf6Checksum match=$match',
  );

  // 含 10ms 模拟网络延迟的整链路耗时。
  final latencyStats = await _measureInterleaved(variants, rounds: 7);
  // 零延迟只测解码+解析+跨 isolate 拷贝成本，把解析收益与网络延迟分离。
  _mockLatency = Duration.zero;
  final parseStats = await _measureInterleaved(variants, rounds: 5);
  logTiming(
    'timing playlist_paging songs=$_totalSongs pages=$pages '
    'latencyMs=${kMockLatency.inMilliseconds} '
    'legacyMedian=${msText(latencyStats['legacy']!)} '
    'pf4Median=${msText(latencyStats['pf4']!)} '
    'pf6Median=${msText(latencyStats['pf6']!)} '
    'parseOnlyLegacy=${msText(parseStats['legacy']!)} '
    'parseOnlyPf4=${msText(parseStats['pf4']!)} '
    'parseOnlyPf6=${msText(parseStats['pf6']!)}',
  );
  // 防止 warm 结果被 tree-shaken 掉的隐式校验。
  if (warmLegacy.length != _totalSongs ||
      warmPf4.length != _totalSongs ||
      warmPf6.length != _totalSongs) {
    stderr.writeln('warmup length mismatch');
  }
}
