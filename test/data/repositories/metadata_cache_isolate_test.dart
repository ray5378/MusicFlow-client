import 'dart:convert';
import 'dart:io';

import 'package:musicflow_client/data/models/album.dart';
import 'package:musicflow_client/data/models/artist.dart';
import 'package:musicflow_client/data/models/playlist.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/data/repositories/metadata_cache_repository.dart';
import 'package:musicflow_client/data/sources/json_file_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// PF-3：大元数据缓存读写移出主线程（isolate 分支）回归测试。
///
/// 阈值由 [MetadataCacheRepository.isolateReadThresholdChars]（1MiB）与
/// [MetadataCacheRepository.isolateWriteThresholdItems]（1000 条）控制；
/// 下面用「1000 首带长 comment 的歌曲」让写路径（>=1000 条）和读路径
/// （原始文本 >1MiB）同时命中 isolate，断言往返数据逐字段一致。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const String lib = 'pf3';

  late Directory tempDir;
  late MetadataCacheRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('mf_pf3_meta_cache');
    JsonFileStore.instance.debugDirectory = tempDir;
    repo = MetadataCacheRepository();
  });

  tearDown(() async {
    JsonFileStore.instance.debugDirectory = null;
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  String key(String scope) => 'metadata_cache_v1_${lib}_$scope';

  Future<void> writeRaw(String scope, String content) =>
      JsonFileStore.instance.writeString(key(scope), content);

  Song longSong(int i) => Song(
    id: 'long-$i',
    title: 'Long Track $i',
    album: 'Album ${i % 17}',
    artist: 'Artist ${i % 13}',
    duration: 180 + i % 60,
    starred: i % 5 == 0,
    comment: 'x' * 1100,
    created: DateTime.utc(2024, 1, 1).add(Duration(minutes: i)),
  );

  List<Song> longSongs(int count) => <Song>[
    for (var i = 0; i < count; i++) longSong(i),
  ];

  test('大歌曲缓存写走 isolate（toJson+encode）且读走 isolate（decode+parse）往返无损', () async {
    final songs = longSongs(1000);
    expect(
      songs.length,
      greaterThanOrEqualTo(MetadataCacheRepository.isolateWriteThresholdItems),
    );

    await repo.cacheAllSongs(lib, songs);

    final raw = await JsonFileStore.instance.readString(key('all_songs'));
    expect(
      raw!.length,
      greaterThan(MetadataCacheRepository.isolateReadThresholdChars),
    );

    final got = await repo.getAllSongs(lib);
    expect(got, isNotNull);
    expect(got!.length, songs.length);
    expect(got.first.id, songs.first.id);
    expect(got.last.id, songs.last.id);
    expect(got.last.comment, songs.last.comment);
    expect(got.last.starred, songs.last.starred);
    expect(got.last.created, songs.last.created);
  });

  test('大随机歌曲缓存跨 isolate 读取仍逐条容忍坏数据并保留 cachedAt', () async {
    final good = longSongs(1000).map((s) => s.toJson()).toList();
    final payload = jsonEncode(<String, dynamic>{
      'songs': <dynamic>[
        good.first,
        'junk',
        <String, dynamic>{},
        ...good.skip(1),
      ],
      'cachedAt': 1700000000000,
    });
    expect(
      payload.length,
      greaterThan(MetadataCacheRepository.isolateReadThresholdChars),
    );
    await writeRaw('home_random_songs', payload);

    final meta = await repo.getRandomSongsWithMeta(lib);
    expect(meta, isNotNull);
    expect(meta!.songs.length, good.length);
    expect(meta.songs.first.id, good.first['id']);
    expect(meta.cachedAt.millisecondsSinceEpoch, 1700000000000);
  });

  test('大缓存 JSON 损坏时 isolate 内解析失败只返回 null（不抛出）', () async {
    final broken = '{"songs":[${'{"id":"a"' * 120000}';
    expect(
      broken.length,
      greaterThan(MetadataCacheRepository.isolateReadThresholdChars),
    );
    await writeRaw('all_songs', broken);

    expect(await repo.getAllSongs(lib), isNull);
  });

  test('大歌单明细缓存跨 isolate 往返无损（嵌套 Song 列表）', () async {
    final songs = longSongs(1000);
    final playlist = Playlist(
      id: 'big-list',
      name: 'Big Playlist',
      songCount: songs.length,
      duration: songs.fold<int>(0, (sum, s) => sum + (s.duration ?? 0)),
      songs: songs,
    );

    await repo.cachePlaylistDetail(lib, playlist);

    final raw = await JsonFileStore.instance.readString(
      key('playlist_detail_big-list'),
    );
    expect(
      raw!.length,
      greaterThan(MetadataCacheRepository.isolateReadThresholdChars),
    );

    final got = await repo.getPlaylistDetail(lib, 'big-list');
    expect(got, isNotNull);
    expect(got!.id, 'big-list');
    expect(got.songs, isNotNull);
    expect(got.songs!.length, songs.length);
    expect(got.songs!.last.id, songs.last.id);
    expect(got.songs!.last.comment, songs.last.comment);
  });

  test('大歌手详情缓存跨 isolate 往返无损（Artist + Album + Song 混合）', () async {
    final artist = Artist(id: 'big-artist', name: 'Big Artist');
    final albums = <Album>[
      for (var i = 0; i < 100; i++)
        Album(
          id: 'big-album-$i',
          name: 'Big Album $i',
          artist: artist.name,
          artistId: artist.id,
          songCount: 10,
          duration: 3600,
        ),
    ];
    final songs = longSongs(1000);

    await repo.cacheArtistDetail(lib, artist, albums, songs);

    final raw = await JsonFileStore.instance.readString(
      key('artist_detail_big-artist'),
    );
    expect(
      raw!.length,
      greaterThan(MetadataCacheRepository.isolateReadThresholdChars),
    );

    final got = await repo.getArtistDetail(lib, 'big-artist');
    expect(got, isNotNull);
    expect(got!.artist.id, 'big-artist');
    expect(got.albums.length, albums.length);
    expect(got.albums.last.id, albums.last.id);
    expect(got.songs.length, songs.length);
    expect(got.songs.last.comment, songs.last.comment);
  });

  test('大收藏缓存跨 isolate 往返无损（三组列表）', () async {
    final artists = <Artist>[
      for (var i = 0; i < 100; i++) Artist(id: 'st-artist-$i', name: 'A$i'),
    ];
    final albums = <Album>[
      for (var i = 0; i < 100; i++)
        Album(id: 'st-album-$i', name: 'AL$i', songCount: 1, duration: 100),
    ];
    final songs = longSongs(1000);

    await repo.cacheStarred(
      lib,
      artists: artists,
      albums: albums,
      songs: songs,
    );

    final raw = await JsonFileStore.instance.readString(key('starred'));
    expect(
      raw!.length,
      greaterThan(MetadataCacheRepository.isolateReadThresholdChars),
    );

    final got = await repo.getStarred(lib);
    expect(got, isNotNull);
    expect(got!.artists.length, artists.length);
    expect(got.albums.length, albums.length);
    expect(got.songs.length, songs.length);
    expect(got.songs.last.id, songs.last.id);
    expect(got.songs.last.comment, songs.last.comment);
  });
}
