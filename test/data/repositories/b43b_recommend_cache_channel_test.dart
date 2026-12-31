// b43b —— RecommendCacheRepository 新增 keywords / localChannel 缓存读写补测。
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/data/models/keyword.dart';
import 'package:musicflow_client/data/models/recommend.dart';
import 'package:musicflow_client/data/repositories/recommend_cache_repository.dart';
import 'package:musicflow_client/data/sources/database/app_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AppDatabase db;
  late RecommendCacheRepository repo;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('mf_b43b_rec_cache');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall call) async => tempDir.path,
    );
    db = AppDatabase(executor: NativeDatabase.memory());
    repo = RecommendCacheRepository(db);
  });

  tearDownAll(() async {
    await db.close();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  Future<void> insertRaw(String scope, String payload) async {
    await db.into(db.recommendCaches).insertOnConflictUpdate(
          RecommendCachesCompanion.insert(
            scope: scope,
            payload: payload,
            cachedAt: 0,
          ),
        );
  }

  group('keywords', () {
    test('读写 roundtrip：含 0 计数与 coverArt 有/无均保真', () async {
      const items = <KeywordItem>[
        KeywordItem(
          id: 'kw-1',
          raw: '抖音',
          name: '抖音',
          playlistCount: 2,
          songCount: 10,
          coverArt: 'pl-kw-1',
          roamPlaylistId: 'pl-kw-1',
        ),
        KeywordItem(
          id: 'kw-2',
          raw: '学习',
          name: '学习',
          playlistCount: 0,
          songCount: 0,
          roamPlaylistId: 'pl-kw-2',
        ),
      ];
      await repo.saveKeywords('lib-1', items);
      final got = await repo.getKeywords('lib-1');
      expect(got, isNotNull);
      expect(got!.length, 2);
      expect(got[0].id, 'kw-1');
      expect(got[0].name, '抖音');
      expect(got[0].playlistCount, 2);
      expect(got[0].coverArt, 'pl-kw-1');
      expect(got[1].playlistCount, 0);
      expect(got[1].coverArt, isNull);
    });

    test('无缓存 scope → null', () async {
      expect(await repo.getKeywords('lib-none'), isNull);
    });

    test('payload 损坏 JSON → 容忍返回 null', () async {
      await insertRaw('keywords:lib-bad', '{not json');
      expect(await repo.getKeywords('lib-bad'), isNull);
    });

    test('条目损坏/非 Map 逐条跳过', () async {
      await insertRaw(
        'keywords:lib-mixed',
        '{"items":[{"id":"ok","name":"好","raw":"好","playlistCount":1,'
        '"songCount":2,"roamPlaylistId":"pl-ok"},"junk",null,3]}',
      );
      final got = await repo.getKeywords('lib-mixed');
      expect(got!.length, 1);
      expect(got.single.id, 'ok');
    });
  });

  group('localChannel', () {
    test('读写 roundtrip：pluginId/subtag/playlistCount 均保真', () async {
      final channel = LocalRecommendChannel(
        source: 'qq',
        pluginId: 'qq-chart',
        name: 'QQ音乐榜单',
        count: 2,
        subtag: '每日更新',
        tagline: '每日更新榜单',
        playlists: <LocalRecommendPlaylist>[
          LocalRecommendPlaylist(
            id: 'pl-qq-chart-26',
            name: '飙升榜',
            coverArt: 'pl-pl-qq-chart-26',
            songCount: 100,
          ),
          LocalRecommendPlaylist(
            id: 'pl-kw-1',
            name: '抖音',
            songCount: 10,
            kind: 'keyword',
            playlistCount: 2,
          ),
        ],
      );
      await repo.saveLocalChannel('lib-1::qq-chart::qq', channel);
      final got = await repo.getLocalChannel('lib-1::qq-chart::qq');
      expect(got, isNotNull);
      expect(got!.source, 'qq');
      expect(got.pluginId, 'qq-chart');
      expect(got.subtag, '每日更新');
      expect(got.playlists.length, 2);
      expect(got.playlists[0].coverArt, 'pl-pl-qq-chart-26');
      expect(got.playlists[1].kind, 'keyword');
      expect(got.playlists[1].playlistCount, 2);
    });

    test('无缓存 key → null；损坏 payload → null', () async {
      expect(await repo.getLocalChannel('lib-none::qq-chart::qq'), isNull);
      final broken = LocalRecommendChannel(
        source: 's',
        pluginId: 'p',
        name: 'n',
        count: 0,
        playlists: <LocalRecommendPlaylist>[],
      );
      await repo.saveLocalChannel('lib-bad-key', broken);
      await insertRaw('localChannel:lib-bad-key', 'not-json');
      expect(await repo.getLocalChannel('lib-bad-key'), isNull);
    });

    test('cacheKey 按插件维度隔离', () async {
      final chart = LocalRecommendChannel(
        source: 'qq',
        pluginId: 'qq-chart',
        name: '榜单',
        count: 1,
        playlists: <LocalRecommendPlaylist>[],
      );
      await repo.saveLocalChannel('lib-1::qq-chart::qq', chart);
      expect(await repo.getLocalChannel('lib-1::qq-chart::qq'), isNotNull);
      expect(await repo.getLocalChannel('lib-1::local-random-recommend::qq'), isNull);
    });
  });
}
