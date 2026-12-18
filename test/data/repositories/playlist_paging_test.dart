import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/data/repositories/playlist_paging.dart';
import 'package:musicflow_client/data/repositories/playlist_repository.dart';
import 'package:musicflow_client/data/repositories/playlist_tracks_decode.dart';

import '../../helpers/mocks.dart';

Map<String, dynamic> _songJson(int i) => <String, dynamic>{
  'id': 's$i',
  'title': 'Title $i',
  'album': 'Album',
  'artist': 'Artist',
  'duration': 200,
};

void main() {
  group('decodePlaylistTracksPageText（PF-6 单 isolate 解码解析）', () {
    test('小页就地解析：entries + total 口径不变', () async {
      final body = jsonEncode(<String, dynamic>{
        'entries': <dynamic>[_songJson(1), _songJson(2)],
        'total': 42,
      });
      final parsed = await decodePlaylistTracksPageText(body);
      expect(parsed.items.map((s) => s.id).toList(), <String>['s1', 's2']);
      expect(parsed.broken, 0);
      expect(parsed.total, 42);
    });

    test('items + matched 兜底 total；无 total 时用解析条数', () async {
      final matched = await decodePlaylistTracksPageText(
        jsonEncode(<String, dynamic>{
          'items': <dynamic>[_songJson(1)],
          'matched': 7,
        }),
      );
      expect(matched.items.single.id, 's1');
      expect(matched.total, 7);

      final fallback = await decodePlaylistTracksPageText(
        jsonEncode(<String, dynamic>{
          'items': <dynamic>[_songJson(1), _songJson(2)],
        }),
      );
      expect(fallback.total, 2);
    });

    test('force offload 走 isolate 仍逐条容忍坏条目并保留好条目', () async {
      final body = jsonEncode(<String, dynamic>{
        'entries': <dynamic>[
          for (var i = 0; i < 198; i++) _songJson(i),
          <String, dynamic>{'id': 'bad1', 'isPreview': 'oops'},
          <String, dynamic>{'id': 'bad2', 'previewPicId': 456},
        ],
        'total': 200,
      });
      final parsed = await decodePlaylistTracksPageText(body, offload: true);
      expect(parsed.items.length, 198);
      expect(parsed.items.first.id, 's0');
      expect(parsed.items.last.id, 's197');
      expect(parsed.broken, 2);
      expect(parsed.total, 200);
    });

    test('响应体达到字符阈值时自动走 isolate（自定义小阈值）', () async {
      final body = jsonEncode(<String, dynamic>{
        'entries': <dynamic>[_songJson(1)],
        'total': 1,
      });
      final parsed = await decodePlaylistTracksPageText(
        body,
        isolateThresholdChars: 1,
      );
      expect(parsed.items.single.id, 's1');
      expect(parsed.total, 1);
    });

    test('兼容 {song:{...}} 嵌套条目', () async {
      final parsed = await decodePlaylistTracksPageText(
        jsonEncode(<String, dynamic>{
          'entries': <dynamic>[
            <String, dynamic>{'song': _songJson(9)},
          ],
        }),
      );
      expect(parsed.items.single.id, 's9');
    });
  });

  group('fetchAllPlaylistTracks（大歌单分页调度）', () {
    test('单页即满 total：只请求第 1 页', () async {
      final requested = <int>[];
      final songs = await fetchAllPlaylistTracks<Song>(
        pageSize: 2,
        fetchPage: (page, pageSize) async {
          requested.add(page);
          return (items: <Song>[Song(id: 's1', title: 't1')], total: 1);
        },
      );
      expect(requested, <int>[1]);
      expect(songs.single.id, 's1');
    });

    test('批内页并行发起，乱序完成仍按页码顺序拼接', () async {
      final completers = <int, Completer<({List<String> items, int total})>>{};
      final requested = <int>[];
      final future = fetchAllPlaylistTracks<String>(
        pageSize: 2,
        maxParallel: 2,
        fetchPage: (page, pageSize) {
          requested.add(page);
          if (page == 1) {
            return Future.value((items: <String>['a0', 'a1'], total: 10));
          }
          final c = Completer<({List<String> items, int total})>();
          completers[page] = c;
          return c.future;
        },
      );
      // 等微任务让第 2 批（page 2、3）都发起。
      await Future<void>.delayed(Duration.zero);
      expect(requested, <int>[1, 2, 3]);

      // 故意让第 3 页先完成、第 2 页后完成。
      completers[3]!.complete((items: <String>['c0', 'c1'], total: 10));
      await Future<void>.delayed(Duration.zero);
      completers[2]!.complete((items: <String>['b0', 'b1'], total: 10));
      await Future<void>.delayed(Duration.zero);
      // 下一批 page 4、5。
      expect(requested, <int>[1, 2, 3, 4, 5]);
      completers[4]!.complete((items: <String>['d0', 'd1'], total: 10));
      completers[5]!.complete((items: <String>[], total: 10));

      expect(await future, <String>[
        'a0',
        'a1',
        'b0',
        'b1',
        'c0',
        'c1',
        'd0',
        'd1',
      ]);
    });

    test('批内出现空页：停止拼接且不再发后续批次', () async {
      final requested = <int>[];
      final songs = await fetchAllPlaylistTracks<String>(
        pageSize: 2,
        maxParallel: 2,
        fetchPage: (page, pageSize) async {
          requested.add(page);
          return switch (page) {
            1 => (items: <String>['a0', 'a1'], total: 10),
            2 => (items: <String>['b0', 'b1'], total: 10),
            _ => (items: <String>[], total: 10),
          };
        },
      );
      expect(requested, <int>[1, 2, 3]);
      expect(songs, <String>['a0', 'a1', 'b0', 'b1']);
    });

    test('累计达到 total 即停止，不请求多余页', () async {
      final requested = <int>[];
      final songs = await fetchAllPlaylistTracks<String>(
        pageSize: 2,
        maxParallel: 4,
        fetchPage: (page, pageSize) async {
          requested.add(page);
          return (items: <String>['p$page-0', 'p$page-1'], total: 3);
        },
      );
      expect(requested, <int>[1, 2]);
      expect(songs, <String>['p1-0', 'p1-1', 'p2-0', 'p2-1']);
    });

    test('fetchPage 异常向调用方透传', () async {
      await expectLater(
        fetchAllPlaylistTracks<String>(
          pageSize: 2,
          fetchPage: (page, pageSize) async {
            if (page == 1) {
              return (items: <String>['a0', 'a1'], total: 4);
            }
            throw StateError('page boom');
          },
        ),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('fetchRemainingPlaylistTracks（PF-6 候选② 续拉调度）', () {
    test('首页已满 total：不发起任何请求', () async {
      final requested = <int>[];
      final songs = await fetchRemainingPlaylistTracks<String>(
        fetchPage: (page, pageSize) async {
          requested.add(page);
          return (items: <String>[], total: 3);
        },
        firstPageCount: 3,
        total: 3,
      );
      expect(requested, <int>[]);
      expect(songs, <String>[]);
    });

    test('首页为空：不发起任何请求', () async {
      final songs = await fetchRemainingPlaylistTracks<String>(
        fetchPage: (page, pageSize) async {
          throw StateError('should not fetch');
        },
        firstPageCount: 0,
        total: 100,
      );
      expect(songs, <String>[]);
    });

    test('剩余页按批并行发起，按页码顺序拼接，累计达到 total 停止', () async {
      final requested = <int>[];
      final songs = await fetchRemainingPlaylistTracks<String>(
        pageSize: 2,
        maxParallel: 2,
        firstPageCount: 2,
        total: 10,
        fetchPage: (page, pageSize) async {
          requested.add(page);
          return (items: <String>['p$page-a', 'p$page-b'], total: 10);
        },
      );
      // total=10、pageSize=2 → 共 5 页；首页已带 2 条 → 续拉第 2..5 页。
      expect(requested, <int>[2, 3, 4, 5]);
      expect(songs.length, 8);
      expect(songs.first, 'p2-a');
      expect(songs.last, 'p5-b');
    });

    test('剩余页遇到空页即停止拼接', () async {
      final requested = <int>[];
      final songs = await fetchRemainingPlaylistTracks<String>(
        pageSize: 2,
        maxParallel: 2,
        firstPageCount: 2,
        total: 10,
        fetchPage: (page, pageSize) async {
          requested.add(page);
          if (page == 3) return (items: <String>[], total: 10);
          return (items: <String>['p$page'], total: 10);
        },
      );
      // 第 3 页空（与全量版一致：视为已取完）→ 停止调度，第 4 页不再请求。
      expect(requested, <int>[2, 3]);
      expect(songs, <String>['p2']);
    });
  });

  group('PlaylistRepository 走原始文本路径', () {
    late MockSubsonicApiClient api;
    late PlaylistRepository repo;

    setUp(() {
      api = MockSubsonicApiClient();
      repo = PlaylistRepository(api);
    });

    test('getAllPlaylistSongs 按页并行拉取原始文本并解码解析', () async {
      final requested = <int>[];
      when(
        () => api.getRawText(
          any(),
          queryParameters: any(named: 'queryParameters'),
        ),
      ).thenAnswer((invocation) async {
        final params =
            invocation.namedArguments[#queryParameters] as Map<String, dynamic>;
        final page = int.parse(params['page'] as String);
        final pageSize = int.parse(params['pageSize'] as String);
        requested.add(page);
        const total = 450;
        final start = (page - 1) * pageSize;
        final remaining = total - start;
        final count = remaining <= 0
            ? 0
            : (remaining < pageSize ? remaining : pageSize);
        return jsonEncode(<String, dynamic>{
          'entries': <dynamic>[
            for (var i = 0; i < count; i++) _songJson(start + i),
          ],
          'total': total,
        });
      });

      final songs = await repo.getAllPlaylistSongs('pl-text');
      expect(requested.toSet(), <int>{1, 2, 3});
      expect(songs.length, 450);
      expect(songs.first.id, 's0');
      expect(songs.last.id, 's449');
    });

    test('getPlaylistTracksPage 200 条整页（offload）仍返回完整页', () async {
      when(
        () => api.getRawText(
          any(),
          queryParameters: any(named: 'queryParameters'),
        ),
      ).thenAnswer(
        (_) async => jsonEncode(<String, dynamic>{
          'entries': <dynamic>[for (var i = 0; i < 200; i++) _songJson(i)],
          'total': 200,
        }),
      );
      final res = await repo.getPlaylistTracksPage('pl-big', 1, 200);
      expect(res.items.length, 200);
      expect(res.total, 200);
      expect(res.items.first.id, 's0');
      expect(res.items.last.id, 's199');
    });
  });
}
