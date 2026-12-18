import 'dart:convert';
import 'dart:io';

import 'package:musicflow_client/data/models/song.dart';

import 'bench_support.dart';

/// 大元数据缓存编解码基准（PF-3 前置量化）：
/// `toJson -> jsonEncode -> jsonDecode -> Song.fromJson` 分阶段耗时 + 校验和。
///
/// 用法：dart run tool/bench/cache_codec_bench.dart [200,2000,20000]
void main(List<String> args) {
  final counts = parseCounts(args, const <int>[200, 2000, 20000]);
  for (final n in counts) {
    _runCount(n);
  }
}

void _runCount(int count) {
  final songs = benchSongs(count);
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

  final sourceChecksum = checksumSongs(songs);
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
}
