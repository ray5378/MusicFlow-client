import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:musicflow_client/data/models/song.dart';

import 'bench_support.dart';

/// 单页解析调度基准（PF-4 前置量化）：
/// 小页（12 条，搜索场景）与整页（200 条）下，inline 解析 vs `Isolate.run`
/// （Flutter `compute()` 在 VM 上同样走 Isolate.run 路径）的调度开销对比。
///
/// 用法：dart run tool/bench/page_parse_bench.dart [12,200]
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

  final inlineChecksum = checksumSongs(inlineResult);
  final isolateChecksum = checksumSongs(isolateResult);
  final inlineMedian = medianMicroseconds(inlineSamples);
  final isolateMedian = medianMicroseconds(isolateSamples);
  stdout.writeln(
    'page_parse count=$count inlineChecksum=$inlineChecksum '
    'isolateChecksum=$isolateChecksum '
    'match=${inlineChecksum == isolateChecksum}',
  );
  logTiming(
    'timing page_parse count=$count '
    'inlineMedian=${msText(inlineMedian)} '
    'isolateMedian=${msText(isolateMedian)} '
    'overhead=${msText(isolateMedian - inlineMedian)}',
  );
}
