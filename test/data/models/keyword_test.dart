import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/data/models/keyword.dart';
import 'package:musicflow_client/data/models/recommend.dart';

void main() {
  group('LocalRecommendPlaylist.kind', () {
    test('解析 kind=keyword 并往返序列化', () {
      final pl = LocalRecommendPlaylist.fromJson(<String, dynamic>{
        'id': 'pl-kw-abc',
        'name': '抖音',
        'coverArt': 'pl-123',
        'songCount': 42,
        'kind': 'keyword',
      });
      expect(pl.id, 'pl-kw-abc');
      expect(pl.kind, 'keyword');
      expect(pl.songCount, 42);
      final json = pl.toJson();
      expect(json['kind'], 'keyword');
      expect(LocalRecommendPlaylist.fromJson(json).kind, 'keyword');
    });

    test('缺省/空 kind 归 null 且不写入 toJson', () {
      final pl = LocalRecommendPlaylist.fromJson(<String, dynamic>{
        'id': 'pl-1',
        'name': '本地歌单',
        'songCount': 3,
      });
      expect(pl.kind, isNull);
      expect(pl.toJson().containsKey('kind'), isFalse);

      final empty = LocalRecommendPlaylist.fromJson(<String, dynamic>{
        'id': 'pl-2',
        'name': 'x',
        'songCount': 0,
        'kind': '',
      });
      expect(empty.kind, isNull);
    });
  });

  group('KeywordItem', () {
    test('完整解析 + toJson 往返', () {
      final item = KeywordItem.fromJson(<String, dynamic>{
        'id': 'kw-1',
        'raw': '流行|POP',
        'name': '流行',
        'playlistCount': 12,
        'songCount': 345,
        'coverArt': 'pl-p1',
        'roamPlaylistId': 'pl-kw-1',
      });
      expect(item.id, 'kw-1');
      expect(item.raw, '流行|POP');
      expect(item.name, '流行');
      expect(item.playlistCount, 12);
      expect(item.songCount, 345);
      expect(item.coverArt, 'pl-p1');
      expect(item.roamPlaylistId, 'pl-kw-1');

      final json = item.toJson();
      final again = KeywordItem.fromJson(json);
      expect(again.id, item.id);
      expect(again.name, item.name);
      expect(again.playlistCount, item.playlistCount);
      expect(again.coverArt, 'pl-p1');
    });

    test('缺省字段容错', () {
      final item = KeywordItem.fromJson(<String, dynamic>{'id': 'kw-2'});
      expect(item.raw, '');
      expect(item.name, '');
      expect(item.playlistCount, 0);
      expect(item.songCount, 0);
      expect(item.coverArt, isNull);
      expect(item.roamPlaylistId, '');
      expect(item.toJson().containsKey('coverArt'), isFalse);
    });
  });

  group('KeywordPlaylistsPage', () {
    test('解析 keyword / total / page / items', () {
      final page = KeywordPlaylistsPage.fromJson(<String, dynamic>{
        'keyword': <String, dynamic>{
          'id': 'kw-1',
          'raw': '抖音',
          'name': '抖音',
          'playlistCount': 2,
          'songCount': 9,
          'roamPlaylistId': 'pl-kw-1',
        },
        'total': 2,
        'page': 1,
        'pageSize': 25,
        'items': <dynamic>[
          <String, dynamic>{
            'id': 'pl-a',
            'name': '抖音神曲',
            'coverArt': 'pl-pl-a',
            'songCount': 5,
            'duration': 900,
            'public': true,
          },
          <String, dynamic>{
            'id': 'pl-b',
            'name': '无封面',
            'coverArt': '',
            'songCount': 4,
          },
        ],
      });
      expect(page.keyword, isNotNull);
      expect(page.keyword!.id, 'kw-1');
      expect(page.total, 2);
      expect(page.page, 1);
      expect(page.pageSize, 25);
      expect(page.items.length, 2);
      expect(page.items.first.coverArt, 'pl-pl-a');
      expect(page.items.first.public, isTrue);
      expect(page.items.last.coverArt, isNull);
    });

    test('空响应/异常元素容错', () {
      const empty = KeywordPlaylistsPage.empty();
      expect(empty.items, isEmpty);
      expect(empty.keyword, isNull);
      expect(empty.total, 0);

      final page = KeywordPlaylistsPage.fromJson(<String, dynamic>{
        'keyword': 'not-a-map',
        'items': <dynamic>['bad', 1],
      });
      expect(page.keyword, isNull);
      expect(page.items, isEmpty);
      expect(page.page, 1);
    });
  });
}
