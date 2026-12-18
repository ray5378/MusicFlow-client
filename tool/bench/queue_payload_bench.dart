import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:musicflow_client/core/player/playback_payload.dart';
import 'package:musicflow_client/data/models/song.dart';

import 'bench_support.dart';

/// 播放队列 payload 序列化基准（PF-11）：
/// 首次编码、队列未变命中缓存、队列变更后全量重建 + jsonEncode 的耗时；
/// 并对比 [kPlaybackSessionIsolateEncodeMinQueueItems] 阈值以上「isolate 内
/// jsonEncode」（生产落盘路径，`LocalStorage.savePlaybackSession`）与
/// 主线程编码的墙钟与主线程最大停顿（gap）。
///
/// 用法：dart run tool/bench/queue_payload_bench.dart [100,1000]
void main(List<String> args) async {
  final counts = parseCounts(args, const <int>[100, 1000]);
  for (final n in counts) {
    await _runCount(n);
  }
}

/// 主线程最大停顿探针：1ms 周期采样，返回采样期间最大事件循环间隔（µs）。
Future<({int wallUs, int gapUs})> measureWithGap(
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
  await Future<void>.delayed(const Duration(milliseconds: 5));
  timer.cancel();
  return (wallUs: sw.elapsedMicroseconds, gapUs: maxGap);
}

Future<void> _runCount(int count) async {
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

  // PF-11 生产路径对比：主线程 encode vs isolate encode（各 3 轮取中位数，
  // 带主线程最大停顿采样）。isolate 内编码后 checksum 必须一致。
  final syncMedians = <int>[];
  final syncGaps = <int>[];
  final isoMedians = <int>[];
  final isoGaps = <int>[];
  for (var i = 0; i < 3; i++) {
    final sync = await measureWithGap(() async => jsonEncode(first));
    syncMedians.add(sync.wallUs);
    syncGaps.add(sync.gapUs);
    final iso = await measureWithGap(() async {
      final raw = await Isolate.run(() => jsonEncode(first));
      if (raw != firstJson) throw StateError('isolate encode mismatch');
    });
    isoMedians.add(iso.wallUs);
    isoGaps.add(iso.gapUs);
  }
  final syncMedianUs = medianMicroseconds(syncMedians);
  final syncGapUs = medianMicroseconds(syncGaps);
  final isoMedianUs = medianMicroseconds(isoMedians);
  final isoGapUs = medianMicroseconds(isoGaps);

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
    'changedBuild=${msText(changedBuildUs)} changedEncode=${msText(changedEncodeUs)} '
    'syncEncodeMedian=${msText(syncMedianUs)} syncEncodeGap=${msText(syncGapUs)} '
    'isolateEncodeMedian=${msText(isoMedianUs)} isolateEncodeGap=${msText(isoGapUs)}',
  );
}
