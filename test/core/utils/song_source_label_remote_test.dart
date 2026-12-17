import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicflow_client/core/utils/song_source_label.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';

void main() {
  final zh = lookupAppLocalizations(const Locale('zh'));
  final en = lookupAppLocalizations(const Locale('en'));

  test('isRemoteSearchSong：remote: 前缀与远程试听流判定', () {
    final remote = Song(id: 'remote:go-music-dl:kugou:abc', title: 'T');
    expect(isRemoteSearchSong(remote), isTrue);

    final preview = Song(
      id: 'x',
      title: 'T',
      isPreview: true,
      previewStreamUrl: '/rest/stream-remote?provider=go-music-dl',
    );
    expect(isRemoteSearchSong(preview), isTrue);

    final local = Song(id: 'local-1', title: 'T', path: '/MUSIC/a.flac');
    expect(isRemoteSearchSong(local), isFalse);

    final web = Song(id: 'web-1', title: 'T', isWeb: true, rowType: 'web');
    expect(isRemoteSearchSong(web), isFalse);
    expect(isPlatformSong(web), isTrue);
  });

  test('remoteSongSourceValue：来源显示 平台（插件），含回退解析', () {
    final s = Song(
      id: 'remote:go-music-dl:kugou:abc',
      title: 'T',
      sourcePlatform: 'kugou',
      sourcePluginId: 'go-music-dl',
    );
    expect(remoteSongSourceValue(s, zh), '酷狗（go-music-dl）');
    expect(remoteSongSourceValue(s, en), 'Kugou（go-music-dl）');

    // 字段缺失时回退解析 id 前缀
    final parsedOnly = Song(id: 'remote:go-music-dl:netease:42', title: 'T');
    expect(remoteSongSourceValue(parsedOnly, zh), '网易云（go-music-dl）');

    // 仅 previewSource 时至少给出平台名
    final onlyPreview = Song(
      id: 'remote::qq:7',
      title: 'T',
      previewSource: 'qq',
      isPreview: true,
    );
    expect(remoteSongSourceValue(onlyPreview, zh), 'QQ音乐');
  });

  test('Song.fromJson 解析 comment 与 hasLyrics，序列化往返保留', () {
    final song = Song.fromJson(<String, dynamic>{
      'id': 's1',
      'title': 'TIME ZONE (Live)',
      'comment': 'live',
      'hasLyrics': true,
    });
    expect(song.comment, 'live');
    expect(song.hasLyrics, isTrue);

    final json = song.toJson();
    expect(json['comment'], 'live');
    expect(json['hasLyrics'], isTrue);

    final back = Song.fromJson(json);
    expect(back.comment, 'live');
    expect(back.hasLyrics, isTrue);
  });
}
