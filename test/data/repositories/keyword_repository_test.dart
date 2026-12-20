import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/data/repositories/music_repository.dart';
import 'package:musicflow_client/data/repositories/recommend_repository.dart';
import 'package:musicflow_client/data/sources/subsonic_api_client.dart';

/// 只覆盖 getRaw：记录路径与查询参数，按用例返回脚本化响应或抛错。
class _SpyClient extends SubsonicApiClient {
  _SpyClient() : super(dio: Dio(BaseOptions(baseUrl: 'http://localhost')));

  final List<String> paths = <String>[];
  final List<Map<String, dynamic>?> queries = <Map<String, dynamic>?>[];
  dynamic result = const <String, dynamic>{};
  Object? failure;

  @override
  Future<dynamic> getRaw(
    String path, {
    Map<String, dynamic>? queryParameters,
    Duration? receiveTimeout,
  }) async {
    paths.add(path);
    queries.add(queryParameters);
    final f = failure;
    if (f != null) throw f;
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _SpyClient client;
  late RecommendRepository recommendRepo;
  late MusicRepository musicRepo;

  setUp(() {
    client = _SpyClient();
    recommendRepo = RecommendRepository(client);
    musicRepo = MusicRepository(client);
  });

  group('RecommendRepository · 关键词接口', () {
    test('getKeywords 解析 items(含 0 计数)', () async {
      client.result = <String, dynamic>{
        'success': true,
        'items': <dynamic>[
          <String, dynamic>{
            'id': 'kw-1',
            'raw': '抖音',
            'name': '抖音',
            'playlistCount': 3,
            'songCount': 30,
            'coverArt': 'pl-c1',
            'roamPlaylistId': 'pl-kw-1',
          },
          <String, dynamic>{
            'id': 'kw-2',
            'raw': '学习',
            'name': '学习',
            'playlistCount': 0,
            'songCount': 0,
            'coverArt': null,
            'roamPlaylistId': 'pl-kw-2',
          },
        ],
      };

      final items = await recommendRepo.getKeywords();

      expect(client.paths.single, '/rest/api/v1/keywords');
      expect(items.length, 2);
      expect(items.first.name, '抖音');
      expect(items.last.playlistCount, 0);
      expect(items.last.coverArt, isNull);
    });

    test('getKeywords 停用/空响应 → 空列表', () async {
      client.result = <String, dynamic>{
        'success': true,
        'items': <dynamic>[],
        'disabled': true,
      };
      expect(await recommendRepo.getKeywords(), isEmpty);

      client.result = null;
      expect(await recommendRepo.getKeywords(), isEmpty);
    });

    test('getKeywords 失败向上抛', () async {
      client.failure = Exception('boom');
      await expectLater(recommendRepo.getKeywords(), throwsA(isA<Exception>()));
    });

    test('getKeywordPlaylists 传递分页参数并解析响应', () async {
      client.result = <String, dynamic>{
        'success': true,
        'keyword': <String, dynamic>{
          'id': 'kw-1',
          'raw': '抖音',
          'name': '抖音',
          'playlistCount': 1,
          'songCount': 5,
          'roamPlaylistId': 'pl-kw-1',
        },
        'total': 1,
        'page': 2,
        'pageSize': 25,
        'items': <dynamic>[
          <String, dynamic>{
            'id': 'pl-a',
            'name': '抖音神曲',
            'coverArt': 'pl-pl-a',
            'songCount': 5,
          },
        ],
      };

      final page = await recommendRepo.getKeywordPlaylists(
        'kw-1',
        page: 2,
        pageSize: 25,
        query: '神曲',
      );

      expect(client.paths.single, '/rest/api/v1/keywords/kw-1/playlists');
      expect(client.queries.single, <String, String>{
        'page': '2',
        'pageSize': '25',
        'query': '神曲',
      });
      expect(page.total, 1);
      expect(page.page, 2);
      expect(page.items.single.name, '抖音神曲');
      expect(page.keyword?.name, '抖音');
    });

    test('getKeywordPlaylists 缺省不传空 query;非 Map 响应 → empty', () async {
      client.result = <String, dynamic>{};
      await recommendRepo.getKeywordPlaylists('kw-1');
      expect(client.queries.single?.containsKey('query'), isFalse);

      client.result = <dynamic>[];
      final page = await recommendRepo.getKeywordPlaylists('kw-1');
      expect(page.items, isEmpty);
    });
  });

  group('MusicRepository · 流派接口与 genre 过滤', () {
    test('getGenres 解析流派聚合', () async {
      client.result = <String, dynamic>{
        'total': 2,
        'items': <dynamic>[
          <String, dynamic>{'id': 'g1', 'name': '摇滚', 'songCount': 12},
          <String, dynamic>{'id': 'g2', 'name': '流行', 'songCount': 8},
        ],
      };

      final genres = await musicRepo.getGenres();

      expect(client.paths.single, '/rest/api/v1/genres');
      expect(client.queries.single?['pageSize'], '200');
      expect(genres.length, 2);
      expect(genres.first.name, '摇滚');
      expect(genres.first.songCount, 12);
    });

    test('getGenres 非 Map → 空列表;失败向上抛', () async {
      client.result = 'oops';
      expect(await musicRepo.getGenres(), isEmpty);

      client.failure = Exception('boom');
      await expectLater(musicRepo.getGenres(), throwsA(isA<Exception>()));
    });

    test('getSongsPage 仅在 genre 非空时附带 genre 参数', () async {
      client.result = <String, dynamic>{'items': <dynamic>[], 'total': 0};

      await musicRepo.getSongsPage(1, 50);
      expect(client.queries.last?.containsKey('genre'), isFalse);

      await musicRepo.getSongsPage(2, 50, genre: '摇滚');
      expect(client.queries.last?['genre'], '摇滚');
      expect(client.queries.last?['page'], '2');
      expect(client.queries.last?['pageSize'], '50');
    });
  });
}
