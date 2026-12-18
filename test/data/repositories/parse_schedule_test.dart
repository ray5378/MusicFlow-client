import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:musicflow_client/data/repositories/music_repository.dart';
import 'package:musicflow_client/data/repositories/parse_schedule.dart';
import 'package:musicflow_client/data/repositories/playlist_repository.dart';

import '../../helpers/mocks.dart';

/// PF-4：单页解析按条数阈值分流 —— 小页主 isolate 就地解析，大页走后台 isolate。
/// 同时验证 music_repository / playlist_repository 两侧行为与容错语义不变。

List<int> _parseInts(List<dynamic> items) => <int>[
  for (final item in items) item as int,
];

List<int> _throwingParse(List<dynamic> items) => throw StateError('parse boom');

Map<String, dynamic> _songJson(int i) => <String, dynamic>{
  'id': 's$i',
  'title': 'Title $i',
  'album': 'Album',
  'artist': 'Artist',
  'duration': 200,
};

void main() {
  group('parseListWithThreshold', () {
    test('低于阈值时在当前 isolate 就地解析', () async {
      var calledOnCaller = false;
      final result = await parseListWithThreshold<List<int>>(
        <dynamic>[1, 2, 3],
        (items) {
          calledOnCaller = true;
          return <int>[for (final e in items) e as int];
        },
      );
      expect(calledOnCaller, isTrue);
      expect(result, <int>[1, 2, 3]);
    });

    test('阈值边界：199 条 inline、200 条 isolate，结果一致', () async {
      final small = List<dynamic>.generate(
        kParseIsolateThreshold - 1,
        (i) => i,
      );
      final large = List<dynamic>.generate(kParseIsolateThreshold, (i) => i);
      expect((await parseListWithThreshold(small, _parseInts)).length, 199);
      expect((await parseListWithThreshold(large, _parseInts)).length, 200);
    });

    test('自定义阈值生效：2 条即可进入 isolate 分支', () async {
      final result = await parseListWithThreshold<List<int>>(
        <dynamic>[7, 8],
        _parseInts,
        isolateThreshold: 2,
      );
      expect(result, <int>[7, 8]);
    });

    test('isolate 分支异常原样回传', () async {
      final large = List<dynamic>.generate(kParseIsolateThreshold, (i) => i);
      await expectLater(
        parseListWithThreshold(large, _throwingParse),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('MusicRepository 分页阈值路径', () {
    late MockSubsonicApiClient api;
    late MusicRepository repo;

    setUp(() {
      api = MockSubsonicApiClient();
      repo = MusicRepository(api);
    });

    test('getSongsPage 小页（12 条）就地解析', () async {
      when(
        () => api.getRaw(any(), queryParameters: any(named: 'queryParameters')),
      ).thenAnswer(
        (_) async => <String, dynamic>{
          'items': <dynamic>[for (var i = 0; i < 12; i++) _songJson(i)],
          'total': 12,
        },
      );
      final page = await repo.getSongsPage(1, 12, query: 'x');
      expect(page.items.length, 12);
      expect(page.items.first.id, 's0');
      expect(page.total, 12);
    });

    test('getSongsPage 大页（200 条）走 isolate 解析', () async {
      when(
        () => api.getRaw(any(), queryParameters: any(named: 'queryParameters')),
      ).thenAnswer(
        (_) async => <String, dynamic>{
          'items': <dynamic>[for (var i = 0; i < 200; i++) _songJson(i)],
          'total': 500,
        },
      );
      final page = await repo.getSongsPage(2, 200);
      expect(page.items.length, 200);
      expect(page.items.last.id, 's199');
      expect(page.total, 500);
    });

    test('getAlbumsPage 200 条走 isolate 且字段完整', () async {
      when(
        () => api.getRaw(any(), queryParameters: any(named: 'queryParameters')),
      ).thenAnswer(
        (_) async => <String, dynamic>{
          'items': <dynamic>[
            for (var i = 0; i < 200; i++)
              <String, dynamic>{
                'id': 'a$i',
                'name': 'Album $i',
                'artist': 'Artist $i',
                'songCount': 10,
                'duration': 100,
              },
          ],
          'total': 200,
        },
      );
      final page = await repo.getAlbumsPage(1, 200);
      expect(page.items.length, 200);
      expect(page.items.last.id, 'a199');
    });
  });

  group('PlaylistRepository 分页阈值路径（容忍解析）', () {
    late MockSubsonicApiClient api;
    late PlaylistRepository repo;

    setUp(() {
      api = MockSubsonicApiClient();
      repo = PlaylistRepository(api);
    });

    test('getPlaylistTracksPage 200 条（含坏条目）经 isolate 仍逐条容忍', () async {
      when(
        () => api.getRawText(
          any(),
          queryParameters: any(named: 'queryParameters'),
        ),
      ).thenAnswer(
        (_) async => jsonEncode(<String, dynamic>{
          'entries': <dynamic>[
            for (var i = 0; i < 198; i++) _songJson(i),
            <String, dynamic>{
              'id': 'bad1',
              'title': 'bad',
              'isPreview': 'oops',
            },
            <String, dynamic>{'id': 'bad2', 'previewPicId': 456},
          ],
          'total': 200,
        }),
      );
      final res = await repo.getPlaylistTracksPage('pl-big', 1, 200);
      expect(res.items.length, 198);
      expect(res.items.first.id, 's0');
      expect(res.items.last.id, 's197');
      expect(res.total, 200);
    });

    test('getPlaylistTracksPage 小页（<200）就地解析，坏条目跳过', () async {
      when(
        () => api.getRawText(
          any(),
          queryParameters: any(named: 'queryParameters'),
        ),
      ).thenAnswer(
        (_) async => jsonEncode(<String, dynamic>{
          'entries': <dynamic>[
            _songJson(1),
            <String, dynamic>{'id': 'bad', 'isPreview': 1},
          ],
          'total': 2,
        }),
      );
      final res = await repo.getPlaylistTracksPage('pl-small', 1, 50);
      expect(res.items.single.id, 's1');
    });
  });
}
