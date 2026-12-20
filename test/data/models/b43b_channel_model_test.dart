import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/data/models/recommend.dart';

void main() {
  group('LocalRecommendPlaylist · playlistCount/kind', () {
    test('playlistCount 非 null 落键并 roundtrip', () {
      final obj = LocalRecommendPlaylist(
        id: 'pl-kw-1',
        name: '抖音',
        songCount: 10,
        kind: 'keyword',
        playlistCount: 2,
      );
      final json = obj.toJson();
      expect(json['playlistCount'], 2);
      expect(json['kind'], 'keyword');
      final back = LocalRecommendPlaylist.fromJson(json);
      expect(back.playlistCount, 2);
      expect(back.kind, 'keyword');
      expect(back.songCount, 10);
    });

    test('playlistCount 为 null → 不落键,旧缓存(缺键)回落 null', () {
      final obj = LocalRecommendPlaylist(id: 'p', name: 'n', songCount: 1);
      expect(obj.toJson().containsKey('playlistCount'), isFalse);
      final back = LocalRecommendPlaylist.fromJson(<String, dynamic>{
        'id': 'p',
        'name': 'n',
        'songCount': 1,
      });
      expect(back.playlistCount, isNull);
      expect(back.kind, isNull);
    });
  });

  group('LocalRecommendChannel · pluginId', () {
    test('pluginId 非空落键并 roundtrip', () {
      final obj = LocalRecommendChannel(
        source: 'qq',
        pluginId: 'qq-chart',
        name: 'QQ音乐榜单',
        count: 3,
        subtag: '每日更新',
        playlists: <LocalRecommendPlaylist>[
          LocalRecommendPlaylist(id: 'p1', name: '飙升榜', songCount: 100),
        ],
      );
      final json = obj.toJson();
      expect(json['pluginId'], 'qq-chart');
      final back = LocalRecommendChannel.fromJson(json);
      expect(back.pluginId, 'qq-chart');
      expect(back.source, 'qq');
      expect(back.playlists.single.name, '飙升榜');
    });

    test('pluginId 缺省为空串 → 不落键,旧缓存(缺键)回落空串', () {
      final obj = LocalRecommendChannel(
        source: 's',
        name: 'n',
        count: 0,
        playlists: <LocalRecommendPlaylist>[],
      );
      expect(obj.toJson().containsKey('pluginId'), isFalse);
      final back = LocalRecommendChannel.fromJson(<String, dynamic>{
        'source': 's',
        'name': 'n',
        'count': 0,
        'playlists': <dynamic>[],
      });
      expect(back.pluginId, '');
    });
  });
}
