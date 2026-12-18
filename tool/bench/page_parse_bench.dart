import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/data/repositories/parse_schedule.dart';

import 'bench_support.dart';

/// 单页解析调度基准（PF-4）：
/// 小页（12 条，搜索场景）与整页（200 条）下对比：
/// - `inline`：当前 isolate 直接解析；
/// - `isolate`：`Isolate.run`（Flutter `compute()` 在原生平台上等价）；
/// - `scheduled`：生产策略 `parseListWithThreshold`（<200 条 inline，>=200 条 isolate）。
///
/// 用法：dart run tool/bench/page_parse_bench.dart [12,200]
/// stdout 仅输出确定性校验和（保持历史格式），耗时与策略计时写 stderr。
Future<void> main(List<String> args) async {
  final counts = parseCounts(args, const <int>[12, 200]);
  for (final n in counts) {
    await _runCount(n);
  }
}

List<Song> _parseSongs(List<dynamic> items) => <Song>[
  for (final item in items) Song.fromJson(item as Map<String, dynamic>),
];

Future<void> _runCount(int count) async {
  final raw = jsonEncode(<Map<String, dynamic>>[
    for (final s in benchSongs(count)) s.toJson(),
  ]);
  final items = jsonDecode(raw) as List<dynamic>;

  // 预热：让 JIT 与 isolate 启动路径各跑一遍，再进入计时。
  _parseSongs(items);
  await Isolate.run(() => _parseSongs(items));

  const inlineRuns = 30;
  final inlineSamples = <int>[];
  List<Song> inlineResult = const <Song>[];
  for (var i = 0; i < inlineRuns; i++) {
    final sw = Stopwatch()..start();
    inlineResult = _parseSongs(items);
    inlineSamples.add(sw.elapsedMicroseconds);
  }

  const isolateRuns = 7;
  final isolateSamples = <int>[];
  List<Song> isolateResult = const <Song>[];
  for (var i = 0; i < isolateRuns; i++) {
    final sw = Stopwatch()..start();
    isolateResult = await Isolate.run(() => _parseSongs(items));
    isolateSamples.add(sw.elapsedMicroseconds);
  }

  // 生产策略：parseListWithThreshold（小页 inline / 大页 isolate）。
  // 次数取 50，让单页 ~1ms 级的调度差异在总耗时上可分辨。
  const scheduledRuns = 50;
  final scheduledSamples = <int>[];
  List<Song> scheduledResult = const <Song>[];
  for (var i = 0; i < scheduledRuns; i++) {
    final sw = Stopwatch()..start();
    scheduledResult = await parseListWithThreshold(items, _parseSongs);
    scheduledSamples.add(sw.elapsedMicroseconds);
  }

  final inlineChecksum = checksumSongs(inlineResult);
  final isolateChecksum = checksumSongs(isolateResult);
  final scheduledChecksum = checksumSongs(scheduledResult);
  final inlineMedian = medianMicroseconds(inlineSamples);
  final isolateMedian = medianMicroseconds(isolateSamples);
  final scheduledMedian = medianMicroseconds(scheduledSamples);
  stdout.writeln(
    'page_parse count=$count inlineChecksum=$inlineChecksum '
    'isolateChecksum=$isolateChecksum '
    'match=${inlineChecksum == isolateChecksum}',
  );
  logTiming(
    'timing page_parse count=$count '
    'inlineMedian=${msText(inlineMedian)} '
    'isolateMedian=${msText(isolateMedian)} '
    'overhead=${msText(isolateMedian - inlineMedian)} '
    'scheduledMedian=${msText(scheduledMedian)} '
    'scheduledChecksum=$scheduledChecksum '
    'scheduledMatch=${scheduledChecksum == inlineChecksum}',
  );
}
