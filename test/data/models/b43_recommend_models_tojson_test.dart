// b43 —— recommend.dart 模型类 toJson 覆盖率补测。
//
// 覆盖 HomeCard / LocalRecommendPlaylist / LocalRecommendChannel 三类的
// toJson/fromJson 对称 roundtrip 用例：全字段断言，可空字段覆盖 null /
// 非 null 两态，并断言 toJson 的「null 不落键」行为。
// （插件推荐的 RecommendPlaylist / RecommendResult / RecommendChannel 已随
// 模块下线和数据链路一并移除。）
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/data/models/recommend.dart';

void main() {
  group('HomeCard', () {
    test('roundtrip：全字段含 coverArt 非 null', () {
      final obj = HomeCard(
        playlistId: 'p1',
        name: '卡名',
        playlistName: '歌单名',
        position: 3,
        isCombo: true,
        songCount: 42,
        coverArt: 'co-1',
      );
      final json = obj.toJson();
      expect(json['coverArt'], 'co-1');
      final back = HomeCard.fromJson(json);
      expect(back.playlistId, 'p1');
      expect(back.name, '卡名');
      expect(back.playlistName, '歌单名');
      expect(back.position, 3);
      expect(back.isCombo, isTrue);
      expect(back.songCount, 42);
      expect(back.coverArt, 'co-1');
    });

    test('coverArt 为 null → toJson 不落键，roundtrip 保持 null', () {
      final obj = HomeCard(
        playlistId: 'p2',
        name: 'n',
        playlistName: 'pn',
        position: 0,
        isCombo: false,
        songCount: 1,
      );
      expect(obj.toJson().containsKey('coverArt'), isFalse);
      expect(HomeCard.fromJson(obj.toJson()).coverArt, isNull);
    });
  });

  group('LocalRecommendPlaylist', () {
    test('roundtrip：含 coverArt 非 null', () {
      final obj = LocalRecommendPlaylist(
        id: 'p1',
        name: '本地歌单',
        coverArt: 'co',
        songCount: 9,
      );
      expect(obj.toJson()['coverArt'], 'co');
      final back = LocalRecommendPlaylist.fromJson(obj.toJson());
      expect(back.id, 'p1');
      expect(back.name, '本地歌单');
      expect(back.coverArt, 'co');
      expect(back.songCount, 9);
    });

    test('coverArt 为 null → toJson 不落键，roundtrip 保持 null', () {
      final obj = LocalRecommendPlaylist(id: 'p2', name: 'n', songCount: 1);
      expect(obj.toJson().containsKey('coverArt'), isFalse);
      expect(LocalRecommendPlaylist.fromJson(obj.toJson()).coverArt, isNull);
    });
  });

  group('LocalRecommendChannel', () {
    test('roundtrip：subtag/tagline 非 null + 嵌套歌单保真', () {
      final obj = LocalRecommendChannel(
        source: 's1',
        name: '平台',
        count: 2,
        subtag: '每日更新',
        tagline: '副标题',
        playlists: [
          LocalRecommendPlaylist(id: 'p1', name: 'a', songCount: 1),
          LocalRecommendPlaylist(
            id: 'p2',
            name: 'b',
            coverArt: 'c',
            songCount: 2,
          ),
        ],
      );
      final json = obj.toJson();
      expect(json['subtag'], '每日更新');
      expect(json['tagline'], '副标题');
      final back = LocalRecommendChannel.fromJson(json);
      expect(back.source, 's1');
      expect(back.name, '平台');
      expect(back.count, 2);
      expect(back.subtag, '每日更新');
      expect(back.tagline, '副标题');
      expect(back.playlists.length, 2);
      expect(back.playlists[1].coverArt, 'c');
    });

    test('subtag/tagline 为 null → toJson 不落键，roundtrip 保持 null', () {
      final obj = LocalRecommendChannel(
        source: 's2',
        name: '平台',
        count: 0,
        playlists: [],
      );
      final json = obj.toJson();
      expect(json.containsKey('subtag'), isFalse);
      expect(json.containsKey('tagline'), isFalse);
      final back = LocalRecommendChannel.fromJson(json);
      expect(back.subtag, isNull);
      expect(back.tagline, isNull);
      expect(back.playlists, isEmpty);
    });
  });
}
