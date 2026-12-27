// b58：原生 AudioPlayer 死锁兜底（idle + setUrl 永不终态 → 重建引擎实例）。
//
// 背景：Windows(media_kit/libmpv) 拿到非法响应后停在 idle，setUrl Future 永不
// 终态；此后对同一 AudioPlayer 实例的 reload 全部失效（native 通道不再发 HTTP
// 请求），表现为「歌名在走、位置恒 0、0 次 /rest/stream」。看门狗在连续 reload
// 达容错上限后，先尝试宿主重建 AudioPlayer；重建机会每轮卡死至多一次，仍未
// 恢复才走原 handlePlaybackError 跳歌链。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/providers/player/player_position_polling.dart';
import 'package:musicflow_client/providers/player/player_state.dart';

// ───────────────────────────── just_audio 替身 ───────────────────────────────

class _FakeAudioPlayerPlatform extends AudioPlayerPlatform {
  _FakeAudioPlayerPlatform(super.id);

  final StreamController<PlaybackEventMessage> _events =
      StreamController<PlaybackEventMessage>.broadcast();

  Duration emitPos = Duration.zero;
  ProcessingStateMessage emitState = ProcessingStateMessage.idle;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  @override
  Stream<PlayerDataMessage> get playerDataMessageStream =>
      const Stream<PlayerDataMessage>.empty();

  void emit() {
    _events.add(
      PlaybackEventMessage(
        processingState: emitState,
        updateTime: DateTime.now(),
        updatePosition: emitPos,
        bufferedPosition: emitPos,
        duration: Duration.zero,
        icyMetadata: null,
        currentIndex: 0,
        androidAudioSessionId: null,
      ),
    );
  }

  @override
  Future<LoadResponse> load(LoadRequest request) async =>
      LoadResponse(duration: Duration.zero);

  @override
  Future<PlayResponse> play(PlayRequest request) async =>
      PlayResponse.fromMap(const <dynamic, dynamic>{});

  @override
  Future<PauseResponse> pause(PauseRequest request) async =>
      PauseResponse.fromMap(const <dynamic, dynamic>{});

  @override
  Future<SeekResponse> seek(SeekRequest request) async =>
      SeekResponse.fromMap(const <dynamic, dynamic>{});

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse.fromMap(const <dynamic, dynamic>{});

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse.fromMap(const <dynamic, dynamic>{});

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
          SetSkipSilenceRequest request) async =>
      SetSkipSilenceResponse.fromMap(const <dynamic, dynamic>{});

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse.fromMap(const <dynamic, dynamic>{});

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
          SetShuffleModeRequest request) async =>
      SetShuffleModeResponse.fromMap(const <dynamic, dynamic>{});

  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
          SetShuffleOrderRequest request) async =>
      SetShuffleOrderResponse.fromMap(const <dynamic, dynamic>{});

  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
      setAutomaticallyWaitsToMinimizeStalling(
              SetAutomaticallyWaitsToMinimizeStallingRequest request) async =>
          SetAutomaticallyWaitsToMinimizeStallingResponse.fromMap(
              const <dynamic, dynamic>{});

  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
          SetAndroidAudioAttributesRequest request) async =>
      SetAndroidAudioAttributesResponse.fromMap(const <dynamic, dynamic>{});

  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async =>
      DisposeResponse.fromMap(const <dynamic, dynamic>{});

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(
          ConcatenatingInsertAllRequest request) async =>
      ConcatenatingInsertAllResponse.fromMap(const <dynamic, dynamic>{});
}

class _FakeJustAudioPlatform extends JustAudioPlatform {
  _FakeAudioPlayerPlatform? last;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final existing = last;
    if (existing != null) return existing;
    final player = _FakeAudioPlayerPlatform(request.id);
    last = player;
    return player;
  }
}

// ───────────────────────────── fake host ─────────────────────────────────────

abstract class _FakeHostBase implements PlaybackPositionPollingHost {}

class _FakeHost extends _FakeHostBase with PlaybackPositionPollingDriver {
  _FakeHost(this._state, {this.rebuildResult = true});

  PlayerState _state;
  bool rebuildResult;
  int rebuildCalls = 0;
  int nextCalls = 0;
  int playSongCalls = 0;
  int handlePlaybackErrorCalls = 0;
  final List<String> playDbgLines = <String>[];
  DateTime? settleUntil;

  @override
  PlayerState get state => _state;
  @override
  set state(PlayerState value) => _state = value;
  @override
  bool get mounted => true;
  @override
  bool readIsRenderingActive() => true;
  @override
  Duration logicalPlayerPosition(Duration sourcePosition) => sourcePosition;
  @override
  bool shouldPreserveSeekPosition() => false;
  @override
  DateTime? get seekSettleUntil => settleUntil;
  @override
  set seekSettleUntil(DateTime? value) => settleUntil = value;
  @override
  bool get expectingAutoplay => _state.currentSong != null;
  @override
  set expectingAutoplay(bool value) {}
  @override
  int? get streamLoadInFlightGeneration => 1;
  @override
  set streamLoadInFlightGeneration(int? value) {}
  @override
  String? get streamLoadInFlightSongId => _state.currentSong?.id;
  @override
  set streamLoadInFlightSongId(String? value) {}
  @override
  int? get streamLoadInFlightSinceMs =>
      DateTime.now().millisecondsSinceEpoch - 60000;
  @override
  set streamLoadInFlightSinceMs(int? value) {}
  @override
  Duration get sourcePositionOffset => Duration.zero;
  @override
  void markCompletionHandling(String songId) {}
  @override
  int get debugStreamLoadLoadingCeilingMs => 30 * 60 * 1000;
  @override
  int get debugStreamLoadIdleStuckCeilingMs => 0; // 超界立即 act，缩短测试耗时
  @override
  int get debugStreamLoadNoProgressCeilingMs => 30 * 1000;
  @override
  void playDbg(String message) => playDbgLines.add(message);
  @override
  void seekDbg(String message) {}
  @override
  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    int? index,
    bool suppressRemotePause = false,
    Duration? initialPosition,
  }) async {
    playSongCalls += 1;
  }
  @override
  Future<void> next() async => nextCalls += 1;
  @override
  Future<void> onSongCompleted(String completedSongId) async {}
  @override
  void handlePlaybackError(String? songId) => handlePlaybackErrorCalls += 1;
  @override
  Future<bool> rebuildAudioPlayerForStuckStream() async {
    rebuildCalls += 1;
    return rebuildResult;
  }
}

Song _song(String id) => Song(
      id: id,
      title: '曲$id',
      artist: '歌手',
      albumId: 'al1',
      suffix: 'mp3',
      duration: 200,
      starred: false,
    );

Future<bool> _waitUntil(bool Function() cond, {int ticks = 1600}) async {
  for (var i = 0; i < ticks; i++) {
    if (cond()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    final platform = _FakeJustAudioPlatform();
    JustAudioPlatform.instance = platform;
    // 预创建替身：AudioPlayer 懒初始化时会复用它，便于直接投递 idle 事件。
    await platform.init(InitRequest(id: 'b58-pre'));
  });

  test('接口默认实现返回 false（既有宿主/测试替身行为不变）', () async {
    final song = _song('s1');
    final host = _DefaultHost(
      PlayerState(currentSong: song, queue: <Song>[song], currentIndex: 0),
    );
    expect(await host.rebuildAudioPlayerForStuckStream(), isFalse);
  });

  test('idle 档连续 reload 无效 → 重建 AudioPlayer 并重试当前曲，不跳歌', () async {
    final song = _song('s1');
    final host = _FakeHost(
      PlayerState(
        currentSong: song,
        queue: <Song>[song],
        currentIndex: 0,
      ),
      rebuildResult: true,
    );
    final player = AudioPlayer();
    addTearDown(() async => player.dispose());
    // 等 AudioPlayer 懒初始化完成并订阅替身事件流
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // 先发一次 loading 清除 just_audio 的 _platformLoading 掩码，再发 idle，
    // 宿主侧才能真实看到 idle（与 media_kit 非法响应形态一致）。
    final platform = JustAudioPlatform.instance as _FakeJustAudioPlatform;
    platform.last!.emitState = ProcessingStateMessage.loading;
    platform.last!.emit();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    platform.last!.emitState = ProcessingStateMessage.idle;
    platform.last!.emit();

    host.startPositionPolling(player);
    addTearDown(host.stopPositionPolling);

    if (!await _waitUntil(() => host.rebuildCalls > 0)) {
      fail('未触发重建; dbg=${host.playDbgLines.take(8).join(" | ")} '
          'platformState=${platform.last?.emitState} '
          'playerState=${player.processingState} playing=${player.playing}');
    }
    // 等重建的异步回调（.then）落定
    expect(await _waitUntil(() => host.playSongCalls > 0), isTrue);
    expect(host.handlePlaybackErrorCalls, 0);
    expect(host.rebuildCalls, 1);
    expect(
      host.playDbgLines.any((l) => l.contains('REBUILD native player')),
      isTrue,
    );
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('宿主不支持重建时（返回 false）→ 走原 handlePlaybackError 跳歌', () async {
    final song = _song('s1');
    final host = _FakeHost(
      PlayerState(
        currentSong: song,
        queue: <Song>[song],
        currentIndex: 0,
      ),
      rebuildResult: false,
    );
    final player = AudioPlayer();
    addTearDown(() async => player.dispose());
    // 等 AudioPlayer 懒初始化完成并订阅替身事件流
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final platform = JustAudioPlatform.instance as _FakeJustAudioPlatform;
    platform.last!.emitState = ProcessingStateMessage.loading;
    platform.last!.emit();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    platform.last!.emitState = ProcessingStateMessage.idle;
    platform.last!.emit();

    host.startPositionPolling(player);
    addTearDown(host.stopPositionPolling);

    expect(
      await _waitUntil(() => host.handlePlaybackErrorCalls > 0),
      isTrue,
      reason: '重建不可用时仍走原判死跳歌链',
    );
    expect(host.rebuildCalls, 1);
    expect(host.playSongCalls, 1); // 第一次 reload；GIVE_UP 后不再重试
  }, timeout: const Timeout(Duration(seconds: 30)));
}

/// 未覆写重建钩子的最小宿主：验证接口默认 false。
class _DefaultHost extends _FakeHostBase with PlaybackPositionPollingDriver {
  _DefaultHost(this._state);
  PlayerState _state;
  @override
  PlayerState get state => _state;
  @override
  set state(PlayerState value) => _state = value;
  @override
  bool get mounted => true;
  @override
  bool readIsRenderingActive() => true;
  @override
  Duration logicalPlayerPosition(Duration sourcePosition) => sourcePosition;
  @override
  bool shouldPreserveSeekPosition() => false;
  @override
  DateTime? get seekSettleUntil => null;
  @override
  set seekSettleUntil(DateTime? value) {}
  @override
  bool get expectingAutoplay => false;
  @override
  set expectingAutoplay(bool value) {}
  @override
  int? get streamLoadInFlightGeneration => null;
  @override
  set streamLoadInFlightGeneration(int? value) {}
  @override
  String? get streamLoadInFlightSongId => null;
  @override
  set streamLoadInFlightSongId(String? value) {}
  @override
  int? get streamLoadInFlightSinceMs => null;
  @override
  set streamLoadInFlightSinceMs(int? value) {}
  @override
  Duration get sourcePositionOffset => Duration.zero;
  @override
  void markCompletionHandling(String songId) {}
  @override
  int get debugStreamLoadLoadingCeilingMs => 0;
  @override
  int get debugStreamLoadIdleStuckCeilingMs => 0;
  @override
  int get debugStreamLoadNoProgressCeilingMs => 0;
  @override
  void playDbg(String message) {}
  @override
  void seekDbg(String message) {}
  @override
  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    int? index,
    bool suppressRemotePause = false,
    Duration? initialPosition,
  }) async {}
  @override
  Future<void> next() async {}
  @override
  Future<void> onSongCompleted(String completedSongId) async {}
  @override
  void handlePlaybackError(String? songId) {}
}
