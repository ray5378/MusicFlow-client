import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:musicflow_client/data/models/song.dart';

import 'bench_support.dart';

/// 大元数据缓存编解码基准（PF-3 量化）：
/// 1. `toJson -> jsonEncode -> jsonDecode -> Song.fromJson` 分阶段耗时 + 校验和；
/// 2. 读路径三种拆分对比：
///    ① 主线程全做（decode + parse）；
///    ② isolate 只做 decode，模型重建回主线程；
///    ③ isolate 内完成 decode + parse，返回模型列表（生产采用方案）；
/// 3. 写路径两种拆分对比：
///    legacy：主线程 toJson 建整份 Map，再交给 isolate jsonEncode；
///    offloaded：只跨 isolate 传 `List<Song>`，toJson + jsonEncode 都在 isolate 内。
///
/// 除总 wall time 外还统计事件循环最大停顿（gap），近似 UI 线程阻塞时间：
/// 主线程被执行长任务占住时 1ms 定时器无法触发，恢复后的间隔近似阻塞时长。
///
/// 用法：dart run tool/bench/cache_codec_bench.dart [200,2000,20000]
void main(List<String> args) async {
  final counts = parseCounts(args, const <int>[200, 2000, 20000]);
  for (final n in counts) {
    await _runCount(n);
  }
}

List<dynamic> _decodeOnly(String raw) => jsonDecode(raw) as List<dynamic>;

List<Song> _decodeAndParseSongs(String raw) {
  final decoded = jsonDecode(raw) as List<dynamic>;
  return <Song>[
    for (final item in decoded) Song.fromJson(item as Map<String, dynamic>),
  ];
}

String _encodeSongsFromModels(List<Song> songs) {
  return jsonEncode(<Map<String, dynamic>>[for (final s in songs) s.toJson()]);
}

/// 测量异步操作的 wall time 与主线程最大停顿（gap）。
Future<({int wallUs, int maxGapUs})> _measure(
  Future<void> Function() op,
) async {
  var last = DateTime.now();
  var maxGap = 0;
  final timer = Timer.periodic(const Duration(milliseconds: 1), (_) {
    final now = DateTime.now();
    final gap = now.difference(last).inMicroseconds;
    if (gap > maxGap) maxGap = gap;
    last = now;
  });
  final sw = Stopwatch()..start();
  await op();
  sw.stop();
  await Future<void>.delayed(const Duration(milliseconds: 3));
  timer.cancel();
  return (wallUs: sw.elapsedMicroseconds, maxGapUs: maxGap);
}

/// 多次测量取中位数，抵消冷 JIT / isolate 首次调度噪声。
Future<({int wallUs, int maxGapUs})> _measureMedian(
  Future<void> Function() op, {
  int reps = 3,
}) async {
  final walls = <int>[];
  final gaps = <int>[];
  for (var i = 0; i < reps; i++) {
    final m = await _measure(op);
    walls.add(m.wallUs);
    gaps.add(m.maxGapUs);
  }
  return (
    wallUs: medianMicroseconds(walls),
    maxGapUs: medianMicroseconds(gaps),
  );
}

Future<void> _runCount(int count) async {
  final songs = benchSongs(count);
  final sourceChecksum = checksumSongs(songs);

  // --- 1. 分阶段（主线程串行）基础流水 ---
  final sw = Stopwatch()..start();
  final maps = <Map<String, dynamic>>[for (final s in songs) s.toJson()];
  final toJsonUs = sw.elapsedMicroseconds;
  sw.reset();

  final raw = jsonEncode(maps);
  final encodeUs = sw.elapsedMicroseconds;
  sw.reset();

  final decoded = jsonDecode(raw) as List<dynamic>;
  final decodeUs = sw.elapsedMicroseconds;
  sw.reset();

  final rebuilt = <Song>[
    for (final item in decoded) Song.fromJson(item as Map<String, dynamic>),
  ];
  final fromJsonUs = sw.elapsedMicroseconds;

  final rebuiltChecksum = checksumSongs(rebuilt);
  stdout.writeln(
    'cache_codec count=$count bytes=${raw.length} '
    'rawChecksum=${fnv1a32(raw)} songsChecksum=$sourceChecksum '
    'rebuiltChecksum=$rebuiltChecksum '
    'match=${sourceChecksum == rebuiltChecksum}',
  );
  logTiming(
    'timing cache_codec count=$count '
    'toJson=${msText(toJsonUs)} encode=${msText(encodeUs)} '
    'decode=${msText(decodeUs)} fromJson=${msText(fromJsonUs)} '
    'total=${msText(toJsonUs + encodeUs + decodeUs + fromJsonUs)}',
  );

  // --- 2. 读路径三种拆分 ---
  // ① 主线程全做（现状）。
  final mainStart = Stopwatch()..start();
  final mainDecoded = jsonDecode(raw) as List<dynamic>;
  final mainParsed = <Song>[
    for (final item in mainDecoded) Song.fromJson(item as Map<String, dynamic>),
  ];
  mainStart.stop();
  final mainChecksum = checksumSongs(mainParsed);

  // ② isolate decode + 主线程 parse。
  List<Song> splitParsed = const <Song>[];
  final split2 = await _measureMedian(() async {
    final decodedInIsolate = await Isolate.run(() => _decodeOnly(raw));
    splitParsed = <Song>[
      for (final item in decodedInIsolate)
        Song.fromJson(item as Map<String, dynamic>),
    ];
  });
  final split2Checksum = checksumSongs(splitParsed);

  // ③ isolate decode + parse，返回模型列表（生产方案）。
  List<Song> offloadParsed = const <Song>[];
  final split3 = await _measureMedian(() async {
    offloadParsed = await Isolate.run(() => _decodeAndParseSongs(raw));
  });
  final split3Checksum = checksumSongs(offloadParsed);

  final splitMatch =
      mainChecksum == sourceChecksum &&
      split2Checksum == sourceChecksum &&
      split3Checksum == sourceChecksum;
  stdout.writeln(
    'cache_codec_read_split count=$count rawChecksum=${fnv1a32(raw)} '
    'mainChecksum=$mainChecksum isolateDecodeChecksum=$split2Checksum '
    'isolateDecodeParseChecksum=$split3Checksum match=$splitMatch',
  );
  logTiming(
    'timing cache_read_split count=$count '
    'main_wall=${msText(mainStart.elapsedMicroseconds)} '
    'main_gap=${msText(mainStart.elapsedMicroseconds)} '
    'isolate_decode_wall=${msText(split2.wallUs)} '
    'isolate_decode_gap=${msText(split2.maxGapUs)} '
    'isolate_decode_parse_wall=${msText(split3.wallUs)} '
    'isolate_decode_parse_gap=${msText(split3.maxGapUs)}',
  );

  // --- 3. 写路径两种拆分 ---
  // legacy：主线程 toJson 建整份 Map，再交给 isolate jsonEncode。
  String? legacyRaw;
  final legacy = await _measureMedian(() async {
    final legacyMaps = <Map<String, dynamic>>[
      for (final s in songs) s.toJson(),
    ];
    legacyRaw = await Isolate.run(() => jsonEncode(legacyMaps));
  });

  // offloaded：只传模型列表，toJson + encode 都在 isolate（生产方案）。
  String? offloadedRaw;
  final offloaded = await _measureMedian(() async {
    offloadedRaw = await Isolate.run(() => _encodeSongsFromModels(songs));
  });

  final legacyChecksum = fnv1a32(legacyRaw!);
  final offloadedChecksum = fnv1a32(offloadedRaw!);
  final writeMatch =
      legacyChecksum == fnv1a32(raw) && offloadedChecksum == fnv1a32(raw);
  stdout.writeln(
    'cache_codec_write_split count=$count rawChecksum=${fnv1a32(raw)} '
    'legacyChecksum=$legacyChecksum offloadedChecksum=$offloadedChecksum '
    'match=$writeMatch',
  );
  logTiming(
    'timing cache_write_split count=$count '
    'legacy_wall=${msText(legacy.wallUs)} '
    'legacy_gap=${msText(legacy.maxGapUs)} '
    'offloaded_wall=${msText(offloaded.wallUs)} '
    'offloaded_gap=${msText(offloaded.maxGapUs)}',
  );
}
