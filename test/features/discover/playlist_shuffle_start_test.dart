// 智能随机播放（阶段 6 · Flutter 客户端）：
//   * 本机随机播放歌单不再前端预洗/随机挑起点 → 由服务端按逻辑 playlistId
//     解析并返回权威序列（`/v1/play` 带 `shuffleOrder`），客户端整队按服务端
//     起点起播；
//   * 旧服务端（无权威序列）回退旧整队路径：客户端随机起点 + 切随机模式，
//     服务端按全局默认窗口智能排序、当前曲锚点钉头。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/cast/cast_peer_provider.dart';
import 'package:musicflow_client/providers/cast/dlna_provider.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';

import '../player/test_player_notifier.dart';

class _RecordingPlayer extends TestPlayerNotifier {
  _RecordingPlayer() : super(PlayerState());

  final List<List<String>> queues = <List<String>>[];
  final List<int> startIndices = <int>[];
  final List<bool> shuffleFlags = <bool>[];
  final List<PlaybackMode> modeChanges = <PlaybackMode>[];

  @override
  Future<void> setPlaybackMode(PlaybackMode mode, {bool persist = true}) async {
    modeChanges.add(mode);
    await super.setPlaybackMode(mode, persist: persist);
  }

  @override
  Future<void> playQueue(
    List<Song> songs, {
    int startIndex = 0,
    bool shuffleRandomStart = false,
    Duration? initialPosition,
  }) async {
    queues.add(songs.map((Song s) => s.id).toList());
    startIndices.add(startIndex);
    shuffleFlags.add(shuffleRandomStart);
  }
}

class _FakeCastPeer extends CastPeerController {
  _FakeCastPeer({this.result});

  LocalPlaylistShuffleStart? result;
  final List<String> preparedPlaylistIds = <String>[];
  List<String>? syncedSongIds;
  List<String>? syncedEntryKeys;
  int? syncedIndex;
  String? syncedMode;

  @override
  CastPeerState build() {
    super.build();
    return CastPeerState();
  }

  @override
  Future<LocalPlaylistShuffleStart?> prepareLocalPlaylistShuffle({
    required String playlistId,
    required List<Song> songs,
  }) async {
    preparedPlaylistIds.add(playlistId);
    return result;
  }

  @override
  void markLocalQueueSyncedFromServer({
    required List<Song> songs,
    required List<String> entryKeys,
    required int index,
    required String mode,
  }) {
    syncedSongIds = songs.map((Song s) => s.id).toList();
    syncedEntryKeys = List<String>.of(entryKeys);
    syncedIndex = index;
    syncedMode = mode;
  }
}

class _IdleDlnaCastNotifier extends DlnaCastNotifier {
  @override
  DlnaCastState build() => const DlnaCastState();
}

class _RefProbe extends ConsumerWidget {
  const _RefProbe({required this.onRef});

  final void Function(WidgetRef ref) onRef;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    onRef(ref);
    return const SizedBox(key: ValueKey<String>('probe'));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Song song(String id) => Song(id: id, title: 't-$id', artist: 'a');

  Future<void> pumpApp(
    WidgetTester tester,
    Widget child, {
    required List<Override> overrides,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: overrides,
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('本机歌单随机起播 → 用服务端权威序列/起点（不预洗、不随机挑起点）', (
    tester,
  ) async {
    final player = _RecordingPlayer();
    final cast = _FakeCastPeer(
      result: LocalPlaylistShuffleStart(
        songs: <Song>[song('s3'), song('s1'), song('s2')],
        entryKeys: const <String>['q:s3#0', 'q:s1#0', 'q:s2#0'],
        startIndex: 0,
      ),
    );
    late WidgetRef captured;
    await pumpApp(
      tester,
      _RefProbe(onRef: (WidgetRef ref) => captured = ref),
      overrides: <Override>[
        castPeerControllerProvider.overrideWith(() => cast),
        dlnaCastProvider.overrideWith(_IdleDlnaCastNotifier.new),
        playerProvider.overrideWith(() => player),
      ],
    );

    final ok = await tester.runAsync(
      () => playEffectiveQueue(
        captured,
        <Song>[song('s1'), song('s2'), song('s3')],
        origin: QueueOrigin(QueueOriginKind.playlist, 'pl-kw-abc'),
        playMode: 'shuffle',
      ),
    );

    expect(ok, isTrue);
    expect(cast.preparedPlaylistIds, <String>['pl-kw-abc']);
    expect(cast.syncedMode, 'shuffle');
    expect(cast.syncedIndex, 0);
    expect(cast.syncedEntryKeys, <String>['q:s3#0', 'q:s1#0', 'q:s2#0']);
    expect(player.queues.single, <String>['s3', 's1', 's2']);
    expect(player.startIndices.single, 0);
    expect(player.shuffleFlags.single, isFalse);
    expect(player.modeChanges, contains(PlaybackMode.shuffle));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('旧服务端无权威序列 → 回退旧整队路径（随机起点 + 随机模式）', (
    tester,
  ) async {
    final player = _RecordingPlayer();
    final cast = _FakeCastPeer();
    late WidgetRef captured;
    await pumpApp(
      tester,
      _RefProbe(onRef: (WidgetRef ref) => captured = ref),
      overrides: <Override>[
        castPeerControllerProvider.overrideWith(() => cast),
        dlnaCastProvider.overrideWith(_IdleDlnaCastNotifier.new),
        playerProvider.overrideWith(() => player),
      ],
    );

    final ok = await tester.runAsync(
      () => playEffectiveQueue(
        captured,
        <Song>[song('s1'), song('s2'), song('s3')],
        origin: QueueOrigin(QueueOriginKind.playlist, 'pl-kw-abc'),
        playMode: 'shuffle',
      ),
    );

    expect(ok, isTrue);
    expect(cast.preparedPlaylistIds, <String>['pl-kw-abc']);
    expect(cast.syncedSongIds, isNull);
    expect(player.queues.single, <String>['s1', 's2', 's3']);
    expect(player.startIndices.single, 0);
    expect(player.shuffleFlags.single, isTrue);
    expect(player.modeChanges, contains(PlaybackMode.shuffle));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('非随机模式播放歌单 → 不请求服务端随机序列', (tester) async {
    final player = _RecordingPlayer();
    final cast = _FakeCastPeer();
    late WidgetRef captured;
    await pumpApp(
      tester,
      _RefProbe(onRef: (WidgetRef ref) => captured = ref),
      overrides: <Override>[
        castPeerControllerProvider.overrideWith(() => cast),
        dlnaCastProvider.overrideWith(_IdleDlnaCastNotifier.new),
        playerProvider.overrideWith(() => player),
      ],
    );

    final ok = await tester.runAsync(
      () => playEffectiveQueue(
        captured,
        <Song>[song('s1'), song('s2'), song('s3')],
        origin: QueueOrigin(QueueOriginKind.playlist, 'pl-1'),
      ),
    );

    expect(ok, isTrue);
    expect(cast.preparedPlaylistIds, isEmpty);
    expect(player.queues.single, <String>['s1', 's2', 's3']);
    expect(player.shuffleFlags.single, isFalse);
    expect(player.modeChanges, isEmpty);
    await tester.pump(const Duration(seconds: 1));
  });
}
