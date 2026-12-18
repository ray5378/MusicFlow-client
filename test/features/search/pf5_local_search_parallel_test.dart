import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:musicflow_client/data/models/music_library.dart';
import 'package:musicflow_client/data/models/server_address.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/data/repositories/music_repository.dart';
import 'package:musicflow_client/features/search/local_search_paging.dart';
import 'package:musicflow_client/features/search/local_search_providers.dart';
import 'package:musicflow_client/providers/api/api_provider.dart';
import 'package:musicflow_client/providers/api/music_provider.dart';
import 'package:musicflow_client/providers/library/library_provider.dart';

/// PF-5：本地搜索分页调度由「逐页串行」改为「首页拿 total 后剩余页并行批取」。
/// 验证并行性、按页码拼接顺序、空页停止、maxItems 截断与错误透传。

class _FakeMusicRepository extends Mock implements MusicRepository {}

ServerAddress _addr() => ServerAddress(
  id: 'a1',
  libraryId: 'lib-1',
  label: 'Home',
  url: 'https://example.test',
  priority: 0,
);

MusicLibrary _lib() => MusicLibrary(
  id: 'lib-1',
  name: 'Test',
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
);

Song _song(String id) => Song(id: id, title: 't-$id', artist: 'a');

/// 模拟分页服务端：total 条数据，pageSize 条/页。
Future<LocalSearchPage<String>> _paged(
  int page,
  int pageSize, {
  required int total,
  Set<int> emptyPages = const <int>{},
}) async {
  final start = (page - 1) * pageSize;
  if (emptyPages.contains(page) || start >= total) {
    return (items: const <String>[], total: total);
  }
  final count = (total - start) < pageSize ? (total - start) : pageSize;
  return (
    items: <String>[
      for (var i = 0; i < count; i++) 's${start + i}'.padLeft(8, '0'),
    ],
    total: total,
  );
}

void main() {
  group('fetchLocalSearchPage 调度', () {
    test('total <= pageSize：只请求首页', () async {
      final requested = <int>[];
      final page = await fetchLocalSearchPage<String>((p, size) {
        requested.add(p);
        return _paged(p, size, total: 42);
      }, maxItems: kLocalSearchMaxItems);
      expect(requested, <int>[1]);
      expect(page.items.length, 42);
      expect(page.total, 42);
    });

    test('并行批取：首页拿 total 后剩余页同时发起，并按页码顺序拼接', () async {
      final started = <int>[];
      final completers = <int, Completer<LocalSearchPage<String>>>{};
      final future = fetchLocalSearchPage<String>((p, size) {
        started.add(p);
        if (p == 1) {
          final c = Completer<LocalSearchPage<String>>();
          completers[1] = c;
          // 首页返回 200 条、total=450 → 需要第 2、3 页。
          c.complete((
            items: List<String>.generate(200, (i) => 's$i'),
            total: 450,
          ));
          return c.future;
        }
        final c = Completer<LocalSearchPage<String>>();
        completers[p] = c;
        return c.future;
      }, maxItems: kLocalSearchMaxItems);

      // 等首页完成并进入并行批取。
      await Future<void>.delayed(Duration.zero);
      expect(started, <int>[
        1,
        2,
        3,
      ], reason: '第 2、3 页必须同时发起（不是串行等第 2 页返回才发第 3 页）');
      expect(completers.keys.toSet(), <int>{1, 2, 3});
      expect(completers[1]!.isCompleted, isTrue);

      // 故意先完成第 3 页再完成第 2 页，验证结果仍按页码拼接。
      completers[3]!.complete((
        items: List<String>.generate(50, (i) => 'p3-$i'),
        total: 450,
      ));
      completers[2]!.complete((
        items: List<String>.generate(200, (i) => 'p2-$i'),
        total: 450,
      ));
      final page = await future;
      expect(page.total, 450);
      expect(page.items.length, 450);
      expect(page.items[199], 's199');
      expect(page.items[200], 'p2-0');
      expect(page.items[399], 'p2-199');
      expect(page.items[400], 'p3-0');
      expect(page.items.last, 'p3-49');
    });

    test('超过 kLocalSearchMaxItems：只请求覆盖上限的页并截断到 500', () async {
      final requested = <int>[];
      final page = await fetchLocalSearchPage<String>((p, size) {
        requested.add(p);
        return _paged(p, size, total: 1000);
      }, maxItems: kLocalSearchMaxItems);
      // 500 条 / 200 每页 = 3 页（额外页不再请求）。
      expect(requested, <int>[1, 2, 3]);
      expect(page.items.length, kLocalSearchMaxItems);
      expect(page.items.first, '000000s0');
      expect(page.items.last, '0000s499');
      expect(page.total, 1000);
    });

    test('中间空页即停止拼接（分页漂移保护）', () async {
      final page = await fetchLocalSearchPage<String>((p, size) {
        return _paged(p, size, total: 450, emptyPages: const <int>{2});
      }, maxItems: kLocalSearchMaxItems);
      expect(page.items.length, 200, reason: '第 2 页为空后不再拼接第 3 页');
      expect(page.total, 450);
    });

    test('首页为空：不发起后续页请求', () async {
      final requested = <int>[];
      final page = await fetchLocalSearchPage<String>((p, size) {
        requested.add(p);
        return Future.value((items: const <String>[], total: 0));
      }, maxItems: kLocalSearchMaxItems);
      expect(requested, <int>[1]);
      expect(page.items, isEmpty);
      expect(page.total, 0);
    });

    test('并行页抛错：整体 future 抛错', () async {
      await expectLater(
        fetchLocalSearchPage<String>((p, size) async {
          if (p == 1) {
            return (
              items: List<String>.generate(200, (i) => 's$i'),
              total: 450,
            );
          }
          throw StateError('page $p failed');
        }, maxItems: kLocalSearchMaxItems),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('localSongSearchProvider 并行路径', () {
    test('total=450：第 2、3 页并行请求且结果按页码拼接', () async {
      final repo = _FakeMusicRepository();
      final requestedPages = <int>[];
      when(
        () => repo.getSongsPage(any(), any(), query: any(named: 'query')),
      ).thenAnswer((inv) async {
        final pageNo = inv.positionalArguments[0] as int;
        final pageSize = inv.positionalArguments[1] as int;
        requestedPages.add(pageNo);
        final start = (pageNo - 1) * pageSize;
        const total = 450;
        final count = (total - start) < pageSize ? (total - start) : pageSize;
        return (
          items: <Song>[for (var i = 0; i < count; i++) _song('p$pageNo-$i')],
          total: total,
        );
      });
      final container = ProviderContainer(
        overrides: <Override>[
          activeLibraryProvider.overrideWithValue(_lib()),
          activeAddressProvider.overrideWith((ref) => _addr()),
          musicRepositoryProvider.overrideWith((ref) => repo),
        ],
      );
      addTearDown(container.dispose);
      final page = await container.read(localSongSearchProvider('q').future);
      expect(requestedPages..sort(), <int>[1, 2, 3]);
      expect(page.items.length, 450);
      expect(page.total, 450);
      expect(page.items[199].id, 'p1-199');
      expect(page.items[200].id, 'p2-0');
      expect(page.items[400].id, 'p3-0');
      expect(page.items.last.id, 'p3-49');
    });
  });
}
