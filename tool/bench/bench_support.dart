import 'dart:io';

import 'package:musicflow_client/data/models/song.dart';

/// 基准共用夹具与确定性校验工具（PF-2）。
///
/// 约定：
/// - stdout 只输出确定性结果（条数 + 校验和），供 fast-anything 做输出比对；
/// - 耗时行统一写到 stderr（`timing ...`），不参与 stdout 校验。
Song benchSong(int index) {
  return Song(
    id: 'song-${index.toString().padLeft(6, '0')}',
    title: 'Benchmark Track ${index % 500}',
    album: 'Benchmark Album ${index % 120}',
    albumId: 'album-${index % 120}',
    artist: 'Benchmark Artist ${index % 80}',
    artistId: 'artist-${index % 80}',
    track: (index % 24) + 1,
    year: 1990 + (index % 35),
    genre: 'Genre ${index % 12}',
    coverArt: 'cover-${index % 400}',
    size: 3500000 + (index % 1000) * 1024,
    contentType: 'audio/flac',
    suffix: 'flac',
    duration: 180 + (index % 120),
    bitRate: 320000,
    bitDepth: 16,
    samplingRate: 44100,
    channelCount: 2,
    path:
        '/music/library/artist_${index % 10}/disc_${index % 5}/track_$index.flac',
    sourcePlatform: 'local',
    sourcePluginId: 'library',
    isWeb: false,
    rowType: 'local',
    albumArtist: 'Benchmark Artist ${index % 80}',
    composer: 'Benchmark Composer ${index % 40}',
    comment: 'bench fixture ${index % 97}',
    hasLyrics: index.isEven,
    isVideo: false,
    playCount: index % 37,
    created: DateTime.utc(2024, 1, 1).add(Duration(minutes: index % 100000)),
    starred: index % 11 == 0,
    discNumber: (index ~/ 24) % 3 + 1,
    type: 'music',
    kind: 'music',
  );
}

List<Song> benchSongs(int count) => <Song>[
  for (var i = 0; i < count; i++) benchSong(i),
];

/// 32 位 FNV-1a 字符串哈希（跨平台稳定，避免依赖 Object.hashCode 的实现细节）。
int fnv1a32(String input) {
  var hash = 0x811c9dc5;
  for (final unit in input.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash;
}

/// 对歌曲序列求确定性校验和（覆盖核心字段，能发现解析/往返丢字段）。
int checksumSongs(Iterable<Song> songs) {
  var hash = 0x811c9dc5;
  for (final song in songs) {
    final fingerprint = fnv1a32(
      '${song.id}|${song.title}|${song.album}|${song.artist}|'
      '${song.albumId}|${song.coverArt}|${song.duration}|${song.starred}|'
      '${song.playlistName}',
    );
    hash ^= fingerprint;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash;
}

/// 解析命令行中的条数参数：`200,2000` 或重复位置参数；缺省用 [defaults]。
List<int> parseCounts(List<String> args, List<int> defaults) {
  final parsed = <int>[];
  for (final arg in args) {
    if (arg.startsWith('-')) continue;
    for (final part in arg.split(',')) {
      final n = int.tryParse(part.trim());
      if (n != null && n > 0) parsed.add(n);
    }
  }
  return parsed.isEmpty ? defaults : parsed;
}

String msText(int microseconds) =>
    '${(microseconds / 1000).toStringAsFixed(2)}ms';

/// 耗时行只写 stderr，保持 stdout 确定性。
void logTiming(String line) {
  stderr.writeln(line);
}

int medianMicroseconds(List<int> samples) {
  final sorted = <int>[...samples]..sort();
  final mid = sorted.length ~/ 2;
  if (sorted.length.isOdd) return sorted[mid];
  return ((sorted[mid - 1] + sorted[mid]) / 2).round();
}
