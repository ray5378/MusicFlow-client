// b43b —— 频道全量 provider / 风格页类合歌单 provider 的缓存优先 SWR 行为钉子。
//
// 与首页 localRecommendChannelsProvider 同款 fetchWithCacheFallback(cacheFirst):
// 远程成功写缓存 / 远程失败回落缓存 / 远程失败+无缓存置失败标记 / 无活跃库回空。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:musicflow_client/data/models/keyword.dart';
import 'package:musicflow_client/data/models/music_library.dart';
import 'package:musicflow_client/data/models/recommend.dart';
import 'package:musicflow_client/data/models/server_address.dart';
import 'package:musicflow_client/data/repositories/recommend_cache_repository.dart';
import 'package:musicflow_client/data/repositories/recommend_repository.dart';
import 'package:musicflow_client/providers/api/api_provider.dart';
import 'package:musicflow_client/providers/library/library_provider.dart';
import 'package:musicflow_client/providers/library/recommend_provider.dart';
import 'package:musicflow_client/providers/library/style_provider.dart';

class MockRecommendRepository extends Mock implements RecommendRepository {}

class MockRecommendCacheRepository extends Mock
    implements RecommendCacheRepository {}

MusicLibrary _library() => MusicLibrary(
  id: 'lib-1',
  name: '库',
  username: 'u',
  password: 'p',
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
);

ServerAddress _address() => ServerAddress(
  id: 'addr-1',
  libraryId: 'lib-1',
  label: '主线路',
  url: 'http://127.0.0.1:1',
  priority: 0,
  status: ServerAddressStatus.ok,
);

LocalRecommendChannel _channel({List<LocalRecommendPlaylist>? playlists}) =>
    LocalRecommendChannel(
      source: 'qq',
      pluginId: 'qq-chart',
      name: 'QQ音乐榜单',
      subtag: '每日更新',
      count: 1,
      playlists:
          playlists ??
          <LocalRecommendPlaylist>[
            LocalRecommendPlaylist(id: 'pl-qq-chart-26', name: '飙升榜', songCount: 10),
          ],
    );

const KeywordItem _kw = KeywordItem(
  id: 'kw-1',
  raw: '抖音',
  name: '抖音',
  playlistCount: 2,
  songCount: 10,
  roamPlaylistId: 'pl-kw-1',
);

ProviderContainer _container({
  required RecommendRepository? repository,
  required MockRecommendCacheRepository cache,
  bool noLibrary = false,
}) {
  return ProviderContainer(
    overrides: <Override>[
      recommendRepositoryProvider.overrideWithValue(repository),
      recommendCacheRepositoryProvider.overrideWithValue(cache),
      activeLibraryProvider.overrideWithValue(noLibrary ? null : _library()),
      ensureActiveAddressProvider.overrideWith((ref) async => _address()),
    ],
  );
}

const LocalChannelQuery _qqQuery = (pluginId: 'qq-chart', source: 'qq');
const String _cacheKey = 'lib-1::qq-chart::qq';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(_channel());
  });

  group('localChannelProvider 缓存三件套', () {
    test('远程成功 → 写缓存、失败标记复位', () async {
      final repo = MockRecommendRepository();
      final cache = MockRecommendCacheRepository();
      when(() => repo.getLocalRecommendChannel(
        pluginId: 'qq-chart',
        source: 'qq',
      )).thenAnswer((_) async => _channel());
      when(() => cache.getLocalChannel(any())).thenAnswer((_) async => null);
      when(() => cache.saveLocalChannel(any(), any())).thenAnswer((_) async {});

      final container = _container(repository: repo, cache: cache);
      addTearDown(container.dispose);

      final got = await container.read(localChannelProvider(_qqQuery).future);
      expect(got.pluginId, 'qq-chart');
      expect(got.playlists.single.name, '飙升榜');
      verify(() => cache.saveLocalChannel(_cacheKey, any())).called(1);
      expect(container.read(localChannelLoadFailedProvider), isFalse);
    });

    test('远程成功但歌单为空 → 不落缓存(避免空态被缓存优先锁死)', () async {
      final repo = MockRecommendRepository();
      final cache = MockRecommendCacheRepository();
      when(() => repo.getLocalRecommendChannel(
        pluginId: 'qq-chart',
        source: 'qq',
      )).thenAnswer((_) async => _channel(playlists: const []));
      when(() => cache.getLocalChannel(any())).thenAnswer((_) async => null);

      final container = _container(repository: repo, cache: cache);
      addTearDown(container.dispose);

      final got = await container.read(localChannelProvider(_qqQuery).future);
      expect(got.playlists, isEmpty);
      verifyNever(() => cache.saveLocalChannel(_cacheKey, any()));
      expect(container.read(localChannelLoadFailedProvider), isFalse);
    });

    test('远程失败 → 回落缓存且失败标记复位', () async {
      final repo = MockRecommendRepository();
      final cache = MockRecommendCacheRepository();
      when(() => repo.getLocalRecommendChannel(
        pluginId: 'qq-chart',
        source: 'qq',
      )).thenThrow(StateError('offline'));
      when(() => cache.getLocalChannel(any())).thenAnswer((_) async => _channel());

      final container = _container(repository: repo, cache: cache);
      addTearDown(container.dispose);

      final got = await container.read(localChannelProvider(_qqQuery).future);
      expect(got.pluginId, 'qq-chart');
      expect(got.playlists.single.name, '飙升榜');
      expect(container.read(localChannelLoadFailedProvider), isFalse);
    });

    test('远程失败 + 缓存未命中 → 空频道(保留 source/pluginId) + 失败标记置位', () async {
      final repo = MockRecommendRepository();
      final cache = MockRecommendCacheRepository();
      when(() => repo.getLocalRecommendChannel(
        pluginId: 'qq-chart',
        source: 'qq',
      )).thenThrow(StateError('offline'));
      when(() => cache.getLocalChannel(any())).thenAnswer((_) async => null);

      final container = _container(repository: repo, cache: cache);
      addTearDown(container.dispose);

      final got = await container.read(localChannelProvider(_qqQuery).future);
      expect(got.source, 'qq');
      expect(got.pluginId, 'qq-chart');
      expect(got.playlists, isEmpty);
      expect(container.read(localChannelLoadFailedProvider), isTrue);
    });

    test('无活跃库 → 空频道且不触达仓库/缓存', () async {
      final repo = MockRecommendRepository();
      final cache = MockRecommendCacheRepository();

      final container = _container(
        repository: repo,
        cache: cache,
        noLibrary: true,
      );
      addTearDown(container.dispose);

      final got = await container.read(localChannelProvider(_qqQuery).future);
      expect(got.source, 'qq');
      expect(got.pluginId, 'qq-chart');
      expect(got.playlists, isEmpty);
      verifyNever(
        () => repo.getLocalRecommendChannel(
          pluginId: any(named: 'pluginId'),
          source: any(named: 'source'),
        ),
      );
      verifyNever(() => cache.getLocalChannel(_cacheKey));
    });
  });

  group('styleKeywordsProvider 缓存三件套', () {
    test('远程成功 → 写缓存、失败标记复位', () async {
      final repo = MockRecommendRepository();
      final cache = MockRecommendCacheRepository();
      when(() => repo.getKeywords()).thenAnswer((_) async => <KeywordItem>[_kw]);
      when(() => cache.getKeywords(any())).thenAnswer((_) async => null);
      when(() => cache.saveKeywords(any(), any())).thenAnswer((_) async {});

      final container = _container(repository: repo, cache: cache);
      addTearDown(container.dispose);

      final got = await container.read(styleKeywordsProvider.future);
      expect(got.single.name, '抖音');
      verify(() => cache.saveKeywords('lib-1', any())).called(1);
      expect(container.read(styleKeywordsLoadFailedProvider), isFalse);
    });

    test('远程成功但列表为空 → 不落缓存', () async {
      final repo = MockRecommendRepository();
      final cache = MockRecommendCacheRepository();
      when(() => repo.getKeywords()).thenAnswer((_) async => <KeywordItem>[]);
      when(() => cache.getKeywords(any())).thenAnswer((_) async => null);

      final container = _container(repository: repo, cache: cache);
      addTearDown(container.dispose);

      final got = await container.read(styleKeywordsProvider.future);
      expect(got, isEmpty);
      verifyNever(() => cache.saveKeywords('lib-1', any()));
      expect(container.read(styleKeywordsLoadFailedProvider), isFalse);
    });

    test('远程失败 → 回落缓存且失败标记复位', () async {
      final repo = MockRecommendRepository();
      final cache = MockRecommendCacheRepository();
      when(() => repo.getKeywords()).thenThrow(StateError('offline'));
      when(() => cache.getKeywords(any()))
          .thenAnswer((_) async => <KeywordItem>[_kw]);

      final container = _container(repository: repo, cache: cache);
      addTearDown(container.dispose);

      final got = await container.read(styleKeywordsProvider.future);
      expect(got.single.name, '抖音');
      expect(container.read(styleKeywordsLoadFailedProvider), isFalse);
    });

    test('远程失败 + 缓存未命中 → 空列表 + 失败标记置位', () async {
      final repo = MockRecommendRepository();
      final cache = MockRecommendCacheRepository();
      when(() => repo.getKeywords()).thenThrow(StateError('offline'));
      when(() => cache.getKeywords(any())).thenAnswer((_) async => null);

      final container = _container(repository: repo, cache: cache);
      addTearDown(container.dispose);

      final got = await container.read(styleKeywordsProvider.future);
      expect(got, isEmpty);
      expect(container.read(styleKeywordsLoadFailedProvider), isTrue);
    });

    test('无活跃库 → 空列表且不触达仓库/缓存', () async {
      final repo = MockRecommendRepository();
      final cache = MockRecommendCacheRepository();

      final container = _container(
        repository: repo,
        cache: cache,
        noLibrary: true,
      );
      addTearDown(container.dispose);

      final got = await container.read(styleKeywordsProvider.future);
      expect(got, isEmpty);
      verifyNever(() => repo.getKeywords());
      verifyNever(() => cache.getKeywords('lib-1'));
    });
  });
}
