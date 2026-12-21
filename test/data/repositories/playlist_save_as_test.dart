// 阶段 4B：副本另存为我的歌单（POST /rest/api/v1/playlists/:id/save-as）。
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:musicflow_client/data/repositories/playlist_repository.dart';

import '../../helpers/mocks.dart';

void main() {
  late MockSubsonicApiClient client;
  late PlaylistRepository repository;

  setUp(() {
    client = MockSubsonicApiClient();
    repository = PlaylistRepository(client);
    registerFallbackValue(<String, dynamic>{});
  });

  test('savePlaylistAs 调用 save-as 并解析返回', () async {
    when(() => client.postRaw(
          '/rest/api/v1/playlists/pl-kw-abc/save-as',
          data: any(named: 'data'),
        )).thenAnswer((_) async => <String, dynamic>{
          'success': true,
          'playlistId': 'pl-new-1',
          'name': '抖音 (副本)',
          'songCount': 12,
          'skippedStubs': 1,
        });

    final result = await repository.savePlaylistAs('pl-kw-abc');

    expect(result.playlistId, 'pl-new-1');
    expect(result.name, '抖音 (副本)');
    expect(result.songCount, 12);
    expect(result.skippedStubs, 1);
    verify(() => client.postRaw(
          '/rest/api/v1/playlists/pl-kw-abc/save-as',
          data: any(named: 'data'),
        )).called(1);
  });

  test('savePlaylistAs 携带自定义名称并编码 id', () async {
    when(() => client.postRaw(
          '/rest/api/v1/playlists/pl-kw-abc%3Auser-1/save-as',
          data: any(named: 'data'),
        )).thenAnswer((_) async => <String, dynamic>{
          'success': true,
          'playlistId': 'pl-new-2',
          'name': '我的副本',
          'songCount': 3,
        });

    final result = await repository.savePlaylistAs(
      'pl-kw-abc:user-1',
      name: '  我的副本  ',
    );

    expect(result.name, '我的副本');
    final captured = verify(() => client.postRaw(
          '/rest/api/v1/playlists/pl-kw-abc%3Auser-1/save-as',
          data: captureAny(named: 'data'),
        )).captured.single as Map<String, dynamic>;
    expect(captured['name'], '我的副本');
  });

  test('savePlaylistAs 服务端返回失败 → 抛异常', () async {
    when(() => client.postRaw(
          any(),
          data: any(named: 'data'),
        )).thenAnswer((_) async => <String, dynamic>{
          'success': false,
          'error': 'playlist not found',
        });

    expect(() => repository.savePlaylistAs('pl-1'), throwsException);
  });

  test('savePlaylistAs 网络异常 → 向上抛出', () async {
    when(() => client.postRaw(
          any(),
          data: any(named: 'data'),
        )).thenThrow(DioException(requestOptions: RequestOptions(path: '/')));

    expect(() => repository.savePlaylistAs('pl-1'), throwsA(isA<DioException>()));
  });
}
