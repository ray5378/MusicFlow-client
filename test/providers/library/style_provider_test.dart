import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/data/models/genre.dart';
import 'package:musicflow_client/data/models/keyword.dart';
import 'package:musicflow_client/data/repositories/music_repository.dart';
import 'package:musicflow_client/data/repositories/recommend_repository.dart';
import 'package:musicflow_client/data/sources/subsonic_api_client.dart';
import 'package:musicflow_client/providers/api/music_provider.dart';
import 'package:musicflow_client/providers/library/recommend_provider.dart';
import 'package:musicflow_client/providers/library/style_provider.dart';

class _FakeRecommendRepository extends RecommendRepository {
  _FakeRecommendRepository() : super(SubsonicApiClient(dio: Dio()));

  List<KeywordItem> keywords = const <KeywordItem>[];
  KeywordPlaylistsPage page = const KeywordPlaylistsPage.empty();
  final List<String> playlistCalls = <String>[];
  Object? failure;

  @override
  Future<List<KeywordItem>> getKeywords() async {
    final f = failure;
    if (f != null) throw f;
    return keywords;
  }

  @override
  Future<KeywordPlaylistsPage> getKeywordPlaylists(
    String keywordId, {
    int page = 1,
    int pageSize = 25,
    String query = '',
  }) async {
    playlistCalls.add('$keywordId:$page:$pageSize:$query');
    final f = failure;
    if (f != null) throw f;
    return this.page;
  }
}

class _FakeMusicRepository extends MusicRepository {
  _FakeMusicRepository() : super(SubsonicApiClient(dio: Dio()));

  List<GenreItem> genres = const <GenreItem>[];

  @override
  Future<List<GenreItem>> getGenres() async => genres;
}

void main() {
  test('仓库未就绪(无活跃库) → 关键词与流派均为空列表', () async {
    final container = ProviderContainer(
      overrides: <Override>[
        recommendRepositoryProvider.overrideWithValue(null),
        musicRepositoryProvider.overrideWithValue(null),
      ],
    );
    addTearDown(container.dispose);

    expect(await container.read(keywordsProvider.future), isEmpty);
    expect(await container.read(genresProvider.future), isEmpty);
    final page = await container.read(
      keywordPlaylistsProvider((id: 'kw-1', page: 1, pageSize: 25)).future,
    );
    expect(page.items, isEmpty);
  });

  test('keywordsProvider 返回仓库数据;family 传给仓库的参数正确', () async {
    final fake = _FakeRecommendRepository()
      ..keywords = const <KeywordItem>[
        KeywordItem(
          id: 'kw-1',
          raw: '抖音',
          name: '抖音',
          playlistCount: 3,
          songCount: 10,
          roamPlaylistId: 'pl-kw-1',
        ),
      ]
      ..page = const KeywordPlaylistsPage(
        keyword: KeywordItem(
          id: 'kw-1',
          raw: '抖音',
          name: '抖音',
          playlistCount: 1,
          songCount: 10,
          roamPlaylistId: 'pl-kw-1',
        ),
        total: 1,
        page: 2,
        pageSize: 25,
        items: <KeywordPlaylistItem>[
          KeywordPlaylistItem(id: 'pl-a', name: '抖音神曲', songCount: 5),
        ],
      );
    final container = ProviderContainer(
      overrides: <Override>[
        recommendRepositoryProvider.overrideWithValue(fake),
      ],
    );
    addTearDown(container.dispose);

    final keywords = await container.read(keywordsProvider.future);
    expect(keywords.single.name, '抖音');

    final page = await container.read(
      keywordPlaylistsProvider((id: 'kw-1', page: 2, pageSize: 25)).future,
    );
    expect(page.items.single.id, 'pl-a');
    expect(fake.playlistCalls.single, 'kw-1:2:25:');
  });

  test('genresProvider 返回流派数据', () async {
    final fake = _FakeMusicRepository()
      ..genres = const <GenreItem>[
        GenreItem(id: 'g1', name: '摇滚', songCount: 12),
      ];
    final container = ProviderContainer(
      overrides: <Override>[
        musicRepositoryProvider.overrideWithValue(fake),
      ],
    );
    addTearDown(container.dispose);

    final genres = await container.read(genresProvider.future);
    expect(genres.single.name, '摇滚');
  });

  test('仓库失败 → provider 以 AsyncError 暴露(供页面错误态/重试)', () async {
    final fake = _FakeRecommendRepository()..failure = Exception('boom');
    final container = ProviderContainer(
      overrides: <Override>[
        recommendRepositoryProvider.overrideWithValue(fake),
      ],
    );
    addTearDown(container.dispose);

    await expectLater(container.read(keywordsProvider.future), throwsException);
    await expectLater(
      container.read(
        keywordPlaylistsProvider((id: 'kw-1', page: 1, pageSize: 25)).future,
      ),
      throwsException,
    );
  });
}
