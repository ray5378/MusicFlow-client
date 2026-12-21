// 阶段 6 · 本机队列镜像：增删/拖拽/跳播走增量接口（按 entryKey），
// 以及「传逻辑 playlistId 交服务端生成随机序列」的本地起播解析与旧服务端回退。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/providers/api/api_provider.dart';
import 'package:musicflow_client/providers/cast/cast_peer_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';

import '../../features/player/test_player_notifier.dart';
import '../../helpers/mocks.dart';

void main() {
  late MockSubsonicApiClient client;
  late TestPlayerNotifier playerNotifier;
  late ProviderContainer container;
  late CastPeerController controller;

  const pid = 'local:user-1';
  final pidEnc = Uri.encodeComponent(pid);

  Song song(String id) => Song(
        id: id,
        title: 't-$id',
        artist: 'a',
        albumId: 'al1',
        duration: 120,
      );

  Future<void> pumpSync() async {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    await Future<void>.delayed(Duration.zero);
  }

  setUp(() {
    client = MockSubsonicApiClient();
    playerNotifier = TestPlayerNotifier(PlayerState());
    container = ProviderContainer(
      overrides: <Override>[
        subsonicApiClientProvider.overrideWithValue(client),
        playerProvider.overrideWith(() => playerNotifier),
      ],
    );
    controller = container.read(castPeerControllerProvider.notifier);
    registerFallbackValue(<String, dynamic>{});
    registerFallbackValue(const Duration(seconds: 10));
  });

  tearDown(() {
    controller.stopHeartbeat();
    container.dispose();
  });

  void stubPostRaw() {
    when(() => client.postRaw(
          any(),
          data: any(named: 'data'),
          receiveTimeout: any(named: 'receiveTimeout'),
        )).thenAnswer((Invocation inv) async {
      final path = inv.positionalArguments.first as String;
      if (path.endsWith('/register')) {
        return <String, dynamic>{
          'peer': <String, dynamic>{'peerId': pid, 'kind': 'local'},
        };
      }
      return <String, dynamic>{'success': true};
    });
    when(() => client.deleteRaw(any(),
        queryParameters: any(named: 'queryParameters'))).thenAnswer(
      (_) async => <String, dynamic>{'success': true},
    );
  }

  group('本机队列增量同步（按 entryKey，统一走 /queue/incremental）', () {
    test('删除条目 → 增量 remove（按 entryKey 批量删除）', () async {
      stubPostRaw();
      await controller.registerAndHeartbeat();
      playerNotifier.emit(PlayerState(
        queue: <Song>[song('s1'), song('s2'), song('s3')],
        currentIndex: 0,
      ));
      await pumpSync();
      clearInteractions(client);

      playerNotifier.emit(PlayerState(
        queue: <Song>[song('s1'), song('s3')],
        currentIndex: 0,
      ));
      await pumpSync();

      final captured = verify(() => client.postRaw(
            '/rest/api/v1/peers/$pidEnc/queue/incremental',
            data: captureAny(named: 'data'),
          )).captured;
      expect(captured, hasLength(1));
      expect(captured.single, <String, dynamic>{
        'op': 'remove',
        'entryKeys': <String>['q:s2#0'],
      });
      verifyNever(() => client.deleteRaw(
            any(),
            queryParameters: any(named: 'queryParameters'),
          ));
      verifyNever(() => client.postRaw(
            '/rest/api/v1/peers/$pidEnc/queue/play',
            data: any(named: 'data'),
            receiveTimeout: any(named: 'receiveTimeout'),
          ));
    });

    test('拖拽排序 → 增量 reorder（提交完整目标 entryKey 排列）', () async {
      stubPostRaw();
      await controller.registerAndHeartbeat();
      playerNotifier.emit(PlayerState(
        queue: <Song>[song('s1'), song('s2'), song('s3')],
        currentIndex: 0,
      ));
      await pumpSync();
      clearInteractions(client);

      playerNotifier.emit(PlayerState(
        queue: <Song>[song('s2'), song('s1'), song('s3')],
        currentIndex: 0,
      ));
      await pumpSync();

      final captured = verify(() => client.postRaw(
            '/rest/api/v1/peers/$pidEnc/queue/incremental',
            data: captureAny(named: 'data'),
          )).captured;
      expect(captured, hasLength(1));
      expect(captured.single, <String, dynamic>{
        'op': 'reorder',
        'entryKeys': <String>['q:s2#0', 'q:s1#0', 'q:s3#0'],
      });
      verifyNever(() => client.postRaw(
            '/rest/api/v1/peers/$pidEnc/queue/play',
            data: any(named: 'data'),
            receiveTimeout: any(named: 'receiveTimeout'),
          ));
    });

    test('队尾追加 → 增量 add（条目带 entryKey 与 afterEntryKey，不整队重推）', () async {
      stubPostRaw();
      await controller.registerAndHeartbeat();
      playerNotifier.emit(PlayerState(
        queue: <Song>[song('s1')],
        currentIndex: 0,
      ));
      await pumpSync();
      clearInteractions(client);

      playerNotifier.emit(PlayerState(
        queue: <Song>[song('s1'), song('s2')],
        currentIndex: 0,
      ));
      await pumpSync();

      final captured = verify(() => client.postRaw(
            '/rest/api/v1/peers/$pidEnc/queue/incremental',
            data: captureAny(named: 'data'),
          )).captured;
      expect(captured, hasLength(1));
      final body = captured.single as Map<String, dynamic>;
      expect(body['op'], 'add');
      expect(body['afterEntryKey'], 'q:s1#0');
      final items = body['items'] as List<dynamic>;
      expect(items, hasLength(1));
      expect((items.single as Map<String, dynamic>)['entryKey'], 'q:s2#0');
      verifyNever(() => client.postRaw(
            '/rest/api/v1/peers/$pidEnc/queue/play',
            data: any(named: 'data'),
            receiveTimeout: any(named: 'receiveTimeout'),
          ));
    });

    test('旧服务端无 /queue/incremental → 回落既有 queue/enqueue', () async {
      stubPostRaw();
      when(() => client.postRaw(
            '/rest/api/v1/peers/$pidEnc/queue/incremental',
            data: any(named: 'data'),
          )).thenThrow(Exception('404'));
      await controller.registerAndHeartbeat();
      playerNotifier.emit(PlayerState(
        queue: <Song>[song('s1')],
        currentIndex: 0,
      ));
      await pumpSync();
      clearInteractions(client);

      playerNotifier.emit(PlayerState(
        queue: <Song>[song('s1'), song('s2')],
        currentIndex: 0,
      ));
      await pumpSync();

      final captured = verify(() => client.postRaw(
            '/rest/api/v1/peers/$pidEnc/queue/enqueue',
            data: captureAny(named: 'data'),
          )).captured;
      expect(captured, hasLength(1));
      final body = captured.single as Map<String, dynamic>;
      final items = body['items'] as List<dynamic>;
      expect((items.single as Map<String, dynamic>)['entryKey'], 'q:s2#0');
      expect(body['afterEntryKey'], 'q:s1#0');
      verifyNever(() => client.postRaw(
            '/rest/api/v1/peers/$pidEnc/queue/play',
            data: any(named: 'data'),
            receiveTimeout: any(named: 'receiveTimeout'),
          ));
    });
  });

  group('prepareLocalPlaylistShuffle（传逻辑 playlistId 交服务端生成随机序列）', () {
    test('新服务端返回 shuffleOrder → 解析权威队列/entryKey/起点', () async {
      when(() => client.postRaw(
            any(),
            data: any(named: 'data'),
            receiveTimeout: any(named: 'receiveTimeout'),
          )).thenAnswer((Invocation inv) async {
        final path = inv.positionalArguments.first as String;
        if (path.endsWith('/register')) {
          return <String, dynamic>{
            'peer': <String, dynamic>{'peerId': pid, 'kind': 'local'},
          };
        }
        return <String, dynamic>{'success': true};
      });
      when(() => client.postRaw(
            '/rest/api/v1/play',
            data: any(named: 'data'),
            receiveTimeout: any(named: 'receiveTimeout'),
          )).thenAnswer((Invocation inv) async {
        final body = inv.namedArguments[#data] as Map<String, dynamic>;
        expect(body['peerId'], pid);
        expect(body['type'], 'playlist');
        expect(body['id'], 'pl-kw-abc');
        expect(body['playMode'], 'shuffle');
        return <String, dynamic>{
          'success': true,
          'startIndex': 1,
          'songId': 's2',
          'shuffleOrder': <int>[1, 0],
          'shufflePos': 0,
        };
      });
      when(() => client.getRaw(
            '/rest/api/v1/peers/$pidEnc/queue',
            receiveTimeout: any(named: 'receiveTimeout'),
          )).thenAnswer((_) async => <String, dynamic>{
            'items': <Map<String, dynamic>>[
              <String, dynamic>{'songId': 's1', 'entryKey': 'q:s1#0'},
              <String, dynamic>{'songId': 's2', 'entryKey': 'q:s2#0'},
            ],
            'currentIndex': 1,
            'playMode': 'shuffle',
          });
      await controller.registerAndHeartbeat();

      final result = await controller.prepareLocalPlaylistShuffle(
        playlistId: 'pl-kw-abc',
        songs: <Song>[song('s1'), song('s2')],
      );

      expect(result, isNotNull);
      expect(result!.startIndex, 1);
      expect(result.entryKeys, <String>['q:s1#0', 'q:s2#0']);
      expect(result.songs.map((Song s) => s.id).toList(), <String>['s1', 's2']);
    });

    test('旧服务端回执无 shuffleOrder → 返回 null（调用方回退旧整队路径）', () async {
      when(() => client.postRaw(
            any(),
            data: any(named: 'data'),
            receiveTimeout: any(named: 'receiveTimeout'),
          )).thenAnswer((Invocation inv) async {
        final path = inv.positionalArguments.first as String;
        if (path.endsWith('/register')) {
          return <String, dynamic>{
            'peer': <String, dynamic>{'peerId': pid, 'kind': 'local'},
          };
        }
        return <String, dynamic>{'success': true};
      });
      when(() => client.postRaw(
            '/rest/api/v1/play',
            data: any(named: 'data'),
            receiveTimeout: any(named: 'receiveTimeout'),
          )).thenAnswer((_) async => <String, dynamic>{'success': true});
      await controller.registerAndHeartbeat();

      final result = await controller.prepareLocalPlaylistShuffle(
        playlistId: 'pl-kw-abc',
        songs: <Song>[song('s1'), song('s2')],
      );

      expect(result, isNull);
    });
  });
}
