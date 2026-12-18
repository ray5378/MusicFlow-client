import 'dart:io';

import 'bench_support.dart';

/// 本地搜索分页调度基准（PF-5 前置量化）：
/// 用固定延迟 mock fetcher 对比「串行逐页」（现状 `_fetchLocalPage`）与
/// 「首页后并行批取剩余页」的调度耗时；结果序列与上限语义必须一致。
///
/// 用法：dart run tool/bench/search_paging_bench.dart
const int kMaxItems = 500;
const int kPageSize = 200;
const int kTotal = 500;
const Duration kMockLatency = Duration(milliseconds: 5);

typedef _Page = ({List<String> items, int total});

Future<_Page> _mockFetch(int page, int pageSize) async {
  await Future<void>.delayed(kMockLatency);
  final start = (page - 1) * pageSize;
  final remaining = kTotal - start;
  final count = remaining <= 0
      ? 0
      : (remaining < pageSize ? remaining : pageSize);
  return (
    items: <String>[
      for (var i = 0; i < count; i++)
        'song-${(start + i).toString().padLeft(6, '0')}',
    ],
    total: kTotal,
  );
}

/// 现状实现：逐页串行取满上限或 total。
Future<_Page> _fetchSerial() async {
  final all = <String>[];
  var total = 0;
  var page = 1;
  while (all.length < kMaxItems) {
    final result = await _mockFetch(page, kPageSize);
    total = result.total;
    all.addAll(result.items);
    if (result.items.isEmpty || all.length >= total) break;
    page += 1;
  }
  return (items: all, total: total);
}

/// 候选实现：先取首页拿到 total，剩余页按需并行批取再按页码拼接。
Future<_Page> _fetchParallel() async {
  final first = await _mockFetch(1, kPageSize);
  final all = <String>[...first.items];
  final total = first.total;
  if (first.items.isEmpty || all.length >= kMaxItems || all.length >= total) {
    return (items: all, total: total);
  }
  final limit = total < kMaxItems ? total : kMaxItems;
  final lastPage = (limit + kPageSize - 1) ~/ kPageSize;
  if (lastPage <= 1) return (items: all, total: total);
  final rest = await Future.wait(<Future<_Page>>[
    for (var page = 2; page <= lastPage; page++) _mockFetch(page, kPageSize),
  ]);
  for (final result in rest) {
    if (result.items.isEmpty) break;
    for (final item in result.items) {
      if (all.length >= kMaxItems) break;
      all.add(item);
    }
  }
  return (items: all, total: total);
}

Future<int> _timeMedianMicroseconds(
  Future<_Page> Function() run, {
  int runs = 3,
}) async {
  final samples = <int>[];
  for (var i = 0; i < runs; i++) {
    final sw = Stopwatch()..start();
    await run();
    samples.add(sw.elapsedMicroseconds);
  }
  return medianMicroseconds(samples);
}

Future<void> main() async {
  // 预热一次，避免首轮 Future/定时器路径未热。
  await _fetchSerial();
  await _fetchParallel();

  final serial = await _fetchSerial();
  final parallel = await _fetchParallel();

  final serialChecksum = fnv1a32(serial.items.join(','));
  final parallelChecksum = fnv1a32(parallel.items.join(','));
  stdout.writeln(
    'search_paging serialItems=${serial.items.length} '
    'serialTotal=${serial.total} serialChecksum=$serialChecksum '
    'parallelItems=${parallel.items.length} parallelTotal=${parallel.total} '
    'parallelChecksum=$parallelChecksum '
    'match=${serialChecksum == parallelChecksum && serial.items.length == parallel.items.length}',
  );

  final serialUs = await _timeMedianMicroseconds(_fetchSerial);
  final parallelUs = await _timeMedianMicroseconds(_fetchParallel);
  logTiming(
    'timing search_paging mockLatency=${kMockLatency.inMilliseconds}ms '
    'serialMedian=${msText(serialUs)} parallelMedian=${msText(parallelUs)}',
  );
}
