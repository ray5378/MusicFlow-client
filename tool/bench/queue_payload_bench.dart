import 'dart:convert';
import 'dart:io';

import 'package:musicflow_client/core/player/playback_payload.dart';
import 'package:musicflow_client/data/models/song.dart';

import 'bench_support.dart';

/// 播放队列 payload 序列化基准（PF-11 前置量化）：
/// 首次编码、队列未变命中缓存、队列变更后全量重建 + jsonEncode 的耗时。
///
/// 用法：dart run tool/bench/queue_payload_bench.dart [100,1000]
void main(List<String> args) {
  final counts = parseCounts(args, const <int>[100, 1000]);
  for (final n in counts) {
    _runCount(n);
  }
}

void _runCount(int count) {
  final songs = benchSongs(count);
  final currentIndex = count ~/ 3;
  final encoder = PlaybackPayloadEncoder();

  Map<String, dynamic>? build(List<Song> queue, String songId) {
    return encoder.buildSession(
      queue: queue,
      currentIndex: currentIndex,
      currentSongId: songId,
      position: const Duration(seconds: 42),
      duration: const Duration(seconds: 240),
      isPlaying: true,
      nowMs: 1700000000000,
      queueOrigin: const <String, dynamic>{'type': 'playlist', 'id': 'bench'},
    );
  }

  final sw = Stopwatch()..start();
  final currentId = songs[currentIndex].id;
  final first = build(songs, currentId);
  final firstBuildUs = sw.elapsedMicroseconds;
  sw.reset();

  final firstJson = jsonEncode(first);
  final firstEncodeUs = sw.elapsedMicroseconds;
  sw.reset();

  // 队列与当前曲未变：应命中 encoder 内部缓存（queue 列表同一对象）。
  final cached = build(songs, currentId);
  final cachedBuildUs = sw.elapsedMicroseconds;
  sw.reset();

  // 队列尾部替换一首（id 序列变化）：触发全量 toJson 重建。
  final changed = <Song>[...songs];
  changed[count - 1] = benchSong(count + 7);
  final changedPayload = build(changed, currentId);
  final changedBuildUs = sw.elapsedMicroseconds;
  sw.reset();

  final changedJson = jsonEncode(changedPayload);
  final changedEncodeUs = sw.elapsedMicroseconds;

  final cacheHit = identical(first?['queue'], cached?['queue']);
  stdout.writeln(
    'queue_payload count=$count firstChecksum=${fnv1a32(firstJson)} '
    'cachedChecksum=${fnv1a32(jsonEncode(cached))} '
    'changedChecksum=${fnv1a32(changedJson)} '
    'cacheHit=$cacheHit queueLen=${(first?['queue'] as List?)?.length ?? -1}',
  );
  logTiming(
    'timing queue_payload count=$count '
    'firstBuild=${msText(firstBuildUs)} firstEncode=${msText(firstEncodeUs)} '
    'cachedBuild=${msText(cachedBuildUs)} '
    'changedBuild=${msText(changedBuildUs)} changedEncode=${msText(changedEncodeUs)}',
  );
}
