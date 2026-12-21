// 阶段 4B：插件托管副本识别（「另存为我的歌单」入口仅副本显示）。
import 'package:flutter_test/flutter_test.dart';
import 'package:musicflow_client/data/models/playlist.dart';

void main() {
  Playlist parse(Map<String, dynamic> json) => Playlist.fromJson(<String, dynamic>{
        'id': 'pl-1',
        'name': '测试歌单',
        'songCount': 3,
        'duration': 125,
        ...json,
      });

  group('Playlist.isPluginCopy', () {
    test('普通歌单不识别为副本', () {
      final p = parse(<String, dynamic>{'id': 'pl-1720000000000-abcd'});
      expect(p.isPluginCopy, isFalse);
    });

    test('逻辑 id 约定兜底：pl-kw-* / pl-daily-* / pl-random-songs', () {
      expect(parse(<String, dynamic>{'id': 'pl-kw-abc'}).isPluginCopy, isTrue);
      expect(parse(<String, dynamic>{'id': 'pl-daily-roam'}).isPluginCopy, isTrue);
      expect(
        parse(<String, dynamic>{'id': 'pl-daily-rec-1'}).isPluginCopy,
        isTrue,
      );
      expect(
        parse(<String, dynamic>{'id': 'pl-random-songs'}).isPluginCopy,
        isTrue,
      );
    });

    test('服务端显式字段优先：pluginLogicalId / isPluginCopy / isDaily / pluginSynced', () {
      expect(
        parse(<String, dynamic>{
          'id': 'pl-1',
          'pluginLogicalId': 'pl-daily-roam',
        }).isPluginCopy,
        isTrue,
      );
      expect(
        parse(<String, dynamic>{'id': 'pl-1', 'isPluginCopy': true}).isPluginCopy,
        isTrue,
      );
      expect(
        parse(<String, dynamic>{'id': 'pl-1', 'isDaily': true}).isPluginCopy,
        isTrue,
      );
      expect(
        parse(<String, dynamic>{'id': 'pl-1', 'pluginSynced': true}).isPluginCopy,
        isTrue,
      );
    });

    test('toJson/fromJson 保留副本标记', () {
      final p = parse(<String, dynamic>{
        'id': 'pl-1',
        'pluginLogicalId': 'pl-kw-abc',
        'isDaily': true,
        'pluginSynced': true,
        'isPluginCopy': true,
      });
      final roundTrip = Playlist.fromJson(p.toJson());
      expect(roundTrip.pluginLogicalId, 'pl-kw-abc');
      expect(roundTrip.isDaily, isTrue);
      expect(roundTrip.pluginSynced, isTrue);
      expect(roundTrip.isPluginCopyFlag, isTrue);
      expect(roundTrip.isPluginCopy, isTrue);
    });
  });
}
