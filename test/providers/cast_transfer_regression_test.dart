import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:mocktail/mocktail.dart';
import 'package:musicflow_client/data/models/peer.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/providers/api/api_provider.dart';
import 'package:musicflow_client/providers/cast/cast_peer_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';

import '../features/player/test_player_notifier.dart';
import '../helpers/mocks.dart';

/// 双向流转回归模拟：
///   1) 本机 → 投流 → 接回本机：服务端本机队列曾被 reset 清空，接回后必须**整队重推**
///      （不能被「上次已同步」缓存短路成只发 play-mode / queue/index，否则服务端空
///      队列回声会把本机刚接回的播放清掉 → 不播放）；
///   2) 接回本机时按源端 `/status` 实报当前曲（media.songId）定位起点，镜像
///      currentIndex 滞后也不会接错歌；进度用源端实时值；
///   3) 本机 → 投流必须把本机播放模式一起带过去。
void main() {
  late MockSubsonicApiClient client;
  late _RecordingNotifier playerNotifier;
  late ProviderContainer container;
  late CastPeerController controller;

  final posts = <({String path, Object? data})>[];
  double statusPosition = 0;
  String? statusMediaSongId;
  int queueCurrentIndex = 0;

  const pid = 'local:u';
  final pidEnc = Uri.encodeComponent(pid);

  Song song(String id) => Song(
        id: id,
        title: 't-$id',
        artist: 'a',
        albumId: 'al1',
        duration: 120,
      );

  const selfPeer = PeerInfo(
    peerId: pid,
    name: '本机',
    kind: 'local',
    available: true,
    self: true,
  );
  const dlnaPeer = PeerInfo(
    peerId: 'dlna:dev-bbbbbb',
    name: '主卧',
    kind: 'dlna',
    available: true,
  );

  Map<String, dynamic> queueSnapshot() => <String, dynamic>{
        'currentIndex': queueCurrentIndex,
        'total': 2,
        'playMode': 'all',
        'shuffleOrder': <int>[],
        'shufflePos': -1,
        'items': <Map<String, dynamic>>[
          <String, dynamic>{
            'songId': 's1',
            'title': 't-s1',
            'artist': 'a',
            'mime': 'audio/mpeg',
            'duration': 120,
          },
          <String, dynamic>{
            'songId': 's2',
            'title': 't-s2',
            'artist': 'a',
            'mime': 'audio/mpeg',
            'duration': 120,
          },
        ],
      };

  Future<void> pumpSync() async {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    await Future<void>.delayed(Duration.zero);
  }

  void emitLocal({
    List<Song>? queue,
    int index = 0,
    Duration position = Duration.zero,
    PlaybackMode mode = PlaybackMode.order,
  }) {
    final q = queue ?? <Song>[song('s1'), song('s2')];
    playerNotifier.emit(PlayerState(
      currentSong: q[index],
      queue: q,
      currentIndex: index,
      position: position,
      playbackMode: mode,
      loopMode: LoopMode.all,
    ));
  }

  setUp(() {
    posts.clear();
    statusPosition = 0;
    statusMediaSongId = null;
    queueCurrentIndex = 0;
    client = MockSubsonicApiClient();
    playerNotifier = _RecordingNotifier(PlayerState());
    container = ProviderContainer(
      overrides: <Override>[
        subsonicApiClientProvider.overrideWithValue(client),
        playerProvider.overrideWith(() => playerNotifier),
      ],
    );
    controller = container.read(castPeerControllerProvider.notifier);
    registerFallbackValue(<String, dynamic>{});
    registerFallbackValue(const Duration(seconds: 10));

    when(
      () => client.getRaw(
        any(),
        queryParameters: any(named: 'queryParameters'),
        receiveTimeout: any(named: 'receiveTimeout'),
      ),
    ).thenAnswer((invocation) async {
      final path = invocation.positionalArguments.first as String;
      if (path.endsWith('/status')) {
        return <String, dynamic>{
          'state': 'PLAYING',
          'position': statusPosition,
          'duration': 120,
          if (statusMediaSongId != null)
            'media': <String, dynamic>{'songId': statusMediaSongId},
        };
      }
      return queueSnapshot();
    });
    when(
      () => client.postRaw(
        any(),
        queryParameters: any(named: 'queryParameters'),
        data: any(named: 'data'),
        receiveTimeout: any(named: 'receiveTimeout'),
      ),
    ).thenAnswer((invocation) async {
      final path = invocation.positionalArguments.first as String;
      posts.add((
        path: path,
        data: invocation.namedArguments[#data],
      ));
      if (path.endsWith('/register')) {
        return <String, dynamic>{
          'peer': <String, dynamic>{'peerId': pid, 'kind': 'local'},
        };
      }
      return <String, dynamic>{'success': true};
    });
    when(
      () => client.deleteRaw(
        any(),
        queryParameters: any(named: 'queryParameters'),
      ),
    ).thenAnswer((_) async => <String, dynamic>{'success': true});
  });

  tearDown(() {
    controller.stopHeartbeat();
    container.dispose();
  });

  List<Map<String, dynamic>> bodiesFor(String needle) => <Map<String, dynamic>>[
        for (final p in posts)
          if (p.path.contains(needle) && p.data is Map)
            Map<String, dynamic>.from(p.data as Map),
      ];

  group('投流 → 客户端：接回后必须整队重推，且按实报当前曲定位', () {
    test('★ 本机→投流→接回本机：即使队列歌曲序列没变也必须重新 POST /queue/play', () async {
      await controller.registerAndHeartbeat();
      emitLocal(position: const Duration(seconds: 10));
      await pumpSync();
      // 确认首次本地同步已发生（缓存已填满）。
      expect(bodiesFor('/peers/$pidEnc/queue/play'), isNotEmpty);
      clearInteractions(client);
      posts.clear();

      // 本机 → 投流（无歌单来源 → 兜底整队推送，随后 reset 清空服务端本机队列）。
      final pushed = await controller.pushLocalToPeer(dlnaPeer);
      expect(pushed, isTrue);
      expect(posts.any((p) => p.path.endsWith('/peers/$pidEnc/reset')), isTrue);
      clearInteractions(client);
      posts.clear();

      // 投流 → 本机（同一份歌曲队列接回；服务端本机队列此时是空的）。
      final pulled = await controller.transferQueue(dlnaPeer, selfPeer);
      expect(pulled, isTrue);

      final localPlay = bodiesFor('/peers/$pidEnc/queue/play');
      expect(localPlay, isNotEmpty,
          reason: '服务端本机队列已被 reset 清空，接回后必须整队重推；'
              '被 sameAsSynced 短路只发 play-mode/index 会回声清空本机播放');
      expect((localPlay.last['items'] as List).length, 2);
      expect(localPlay.last['startIndex'], 0);
    });

    test('★ 源端镜像 currentIndex 滞后 + 实报当前曲 s2 → 本机接回 s2 与实时进度', () async {
      queueCurrentIndex = 0; // 镜像仍停在 s1
      statusMediaSongId = 's2'; // MA 实报正在播 s2
      statusPosition = 37;

      final ok = await controller.transferQueue(dlnaPeer, selfPeer);

      expect(ok, isTrue);
      expect(playerNotifier.playSongCalls, hasLength(1));
      expect(playerNotifier.playSongCalls.single.songId, 's2',
          reason: '必须以源端实报当前曲定位，而不是滞后的镜像 currentIndex');
      expect(playerNotifier.playSongCalls.single.initialPosition,
          const Duration(seconds: 37));
    });

    test('源端无实报当前曲 → 回落镜像 currentIndex（旧行为不变）', () async {
      queueCurrentIndex = 1;
      statusMediaSongId = null;
      statusPosition = 5;

      final ok = await controller.transferQueue(dlnaPeer, selfPeer);

      expect(ok, isTrue);
      expect(playerNotifier.playSongCalls.single.songId, 's2');
      expect(playerNotifier.playSongCalls.single.initialPosition,
          const Duration(seconds: 5));
    });

    test('实报曲不在源端队列里 → 回落镜像下标但不套用它的进度', () async {
      queueCurrentIndex = 0;
      statusMediaSongId = 'external-song';
      statusPosition = 40;

      final ok = await controller.transferQueue(dlnaPeer, selfPeer);

      expect(ok, isTrue);
      expect(playerNotifier.playSongCalls.single.songId, 's1');
      expect(playerNotifier.playSongCalls.single.initialPosition, isNull,
          reason: '进度属于队列外的实报曲，不能套到回落选的歌上');
    });
  });

  group('客户端 → 投流：播放模式随队列流转', () {
    test('主通道 /v1/play body 带 playMode', () async {
      container.read(queueOriginProvider.notifier).state =
          QueueOrigin(QueueOriginKind.playlist, 'pl-1');
      emitLocal(
        position: const Duration(seconds: 12),
        mode: PlaybackMode.shuffle,
      );

      final ok = await controller.pushLocalToPeer(dlnaPeer);

      expect(ok, isTrue);
      final body = bodiesFor('/rest/api/v1/play').single;
      expect(body['playMode'], 'shuffle');
      expect(body['songId'], 's1');
      expect(body['position'], 12.0);
    });

    test('兜底整队 /queue/play body 也带 playMode', () async {
      emitLocal(
        position: const Duration(seconds: 12),
        mode: PlaybackMode.shuffle,
      );

      final ok = await controller.pushLocalToPeer(dlnaPeer);

      expect(ok, isTrue);
      final body = bodiesFor('/queue/play').single;
      expect(body['playMode'], 'shuffle');
      expect(body['startIndex'], 0);
    });
  });
}

class _RecordingNotifier extends TestPlayerNotifier {
  _RecordingNotifier(super.state);

  final List<({String songId, Duration? initialPosition})> playSongCalls =
      <({String songId, Duration? initialPosition})>[];

  @override
  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    int? index,
    bool recordShuffleHistory = false,
    bool clearShuffleForwardHistory = false,
    bool autoPlay = true,
    bool suppressRemotePause = false,
    Duration? initialPosition,
  }) async {
    playSongCalls.add((songId: song.id, initialPosition: initialPosition));
    state = state.copyWith(
      currentSong: song,
      queue: queue ?? state.queue,
      currentIndex: index ?? state.currentIndex,
      position: initialPosition ?? Duration.zero,
      isPlaying: autoPlay,
    );
  }
}
