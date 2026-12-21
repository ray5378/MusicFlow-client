import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:musicflow_client/core/theme/app_theme.dart';
import 'package:musicflow_client/data/models/keyword.dart';
import 'package:musicflow_client/data/models/peer.dart';
import 'package:musicflow_client/data/models/recommend.dart';
import 'package:musicflow_client/data/models/song.dart';
import 'package:musicflow_client/data/repositories/playlist_repository.dart';
import 'package:musicflow_client/data/sources/subsonic_api_client.dart';
import 'package:musicflow_client/features/discover/discover_page_support.dart';
import 'package:musicflow_client/features/discover/pages/local_channel_page.dart';
import 'package:musicflow_client/features/discover/widgets/local_platform_recommend_section.dart';
import 'package:musicflow_client/features/library/pages/keyword_detail_page.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';
import 'package:musicflow_client/providers/cast/cast_peer_provider.dart';
import 'package:musicflow_client/providers/cast/dlna_provider.dart';
import 'package:musicflow_client/providers/library/playlist_provider.dart';
import 'package:musicflow_client/providers/library/recommend_provider.dart';
import 'package:musicflow_client/providers/library/style_provider.dart';
import 'package:musicflow_client/providers/offline/offline_cache_daemon.dart';
import 'package:musicflow_client/providers/player/effective_playback_provider.dart';
import 'package:musicflow_client/providers/player/player_provider.dart';
import 'package:musicflow_client/providers/player/queue_origin_provider.dart';

import '../player/test_player_notifier.dart';

class _RecordingPlayer extends TestPlayerNotifier {
  _RecordingPlayer() : super(PlayerState());

  final List<List<String>> queues = <List<String>>[];
  final List<int> startIndices = <int>[];

  @override
  Future<void> playQueue(
    List<Song> songs, {
    int startIndex = 0,
    bool shuffleRandomStart = false,
    Duration? initialPosition,
  }) async {
    queues.add(songs.map((Song s) => s.id).toList());
    startIndices.add(startIndex);
  }
}

class _FakePlaylistRepository extends PlaylistRepository {
  _FakePlaylistRepository() : super(SubsonicApiClient(dio: Dio()));

  List<Song> songs = <Song>[];
  final List<String> getAllCalls = <String>[];

  @override
  Future<List<Song>> getAllPlaylistSongs(String playlistId) async {
    getAllCalls.add(playlistId);
    return songs;
  }
}

class _NoopOfflineCacheDaemon extends OfflineCacheDaemon {
  _NoopOfflineCacheDaemon(super.ref);

  @override
  Future<void> onSongStartedOnline({
    required Song song,
    required List<Song> queue,
    required int index,
    Song? upcomingSong,
  }) async {}
}

/// 记录投屏主通道/兜底通道收到的参数(含 playMode)。
class _RecordingCastPeerController extends CastPeerController {
  final List<String> contentCalls = <String>[];
  final List<String> queueCalls = <String>[];

  @override
  CastPeerState build() {
    super.build();
    return CastPeerState(
      activePeer: PeerInfo(
        peerId: 'peer-9',
        name: '客厅设备',
        kind: 'windows',
        available: true,
      ),
      status: const PeerStatus(state: 'PLAYING', active: true),
    );
  }

  @override
  Future<bool> playContentOnPeer({
    required String type,
    required String id,
    String? songId,
    int? startIndex,
    List<Map<String, dynamic>>? localItems,
    int? localStartIndex,
    double? positionSeconds,
    String? playMode,
  }) async {
    contentCalls.add('$type:$id:$songId:${playMode ?? ''}');
    return true;
  }

  @override
  Future<bool> playQueueOnPeer(
    List<Song> songs, {
    int startIndex = 0,
    String? playMode,
  }) async {
    queueCalls.add('${songs.length}:$startIndex:${playMode ?? ''}');
    return true;
  }
}

/// 不投屏的 DLNA 状态桩:避免测试触发真实的 DLNA 初始化。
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

  Future<void> drain(WidgetTester tester, {int frames = 12}) async {
    for (var i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> pumpApp(
    WidgetTester tester,
    Widget child, {
    List<Override> overrides = const <Override>[],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(500, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: overrides,
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Padding(padding: const EdgeInsets.all(16), child: child),
          ),
        ),
      ),
    );
    await tester.pump();
    await drain(tester);
  }

  group('playKeywordRoam · 洗牌漫游', () {
    testWidgets('拉全量 → 不预洗 → 整队起播并标记歌单来源', (tester) async {
      final plRepo = _FakePlaylistRepository()
        ..songs = <Song>[
          Song(id: 'k1', title: '一', artist: 'A'),
          Song(id: 'k2', title: '二', artist: 'A'),
          Song(id: 'k3', title: '三', artist: 'A'),
        ];
      final player = _RecordingPlayer();
      late WidgetRef captured;
      await pumpApp(
        tester,
        _RefProbe(onRef: (WidgetRef ref) => captured = ref),
        overrides: <Override>[
          playlistRepositoryProvider.overrideWithValue(plRepo),
          offlineCacheDaemonProvider.overrideWith(
            (ref) => _NoopOfflineCacheDaemon(ref),
          ),
          playerProvider.overrideWith(() => player),
        ],
      );

      final ok = await tester.runAsync(
        () => playKeywordRoam(captured, 'pl-kw-abc', playlistName: '抖音'),
      );

      expect(ok, isTrue);
      expect(plRepo.getAllCalls, <String>['pl-kw-abc']);
      expect(player.queues.single.length, 3);
      // 客户端不再预洗：顺序保持服务端/仓库原序，随机序列交由服务端生成。
      expect(player.queues.single, <String>['k1', 'k2', 'k3']);
      expect(player.startIndices.single, 0);

      final container = ProviderScope.containerOf(
        tester.element(find.byKey(const ValueKey<String>('probe'))),
      );
      final origin = container.read(queueOriginProvider);
      expect(origin, isNotNull);
      expect(origin!.kind, QueueOriginKind.playlist);
      expect(origin.id, 'pl-kw-abc');
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('空歌单 → 返回 false 且不产生播放', (tester) async {
      final plRepo = _FakePlaylistRepository()..songs = <Song>[];
      final player = _RecordingPlayer();
      late WidgetRef captured;
      await pumpApp(
        tester,
        _RefProbe(onRef: (WidgetRef ref) => captured = ref),
        overrides: <Override>[
          playlistRepositoryProvider.overrideWithValue(plRepo),
          offlineCacheDaemonProvider.overrideWith(
            (ref) => _NoopOfflineCacheDaemon(ref),
          ),
          playerProvider.overrideWith(() => player),
        ],
      );

      final ok = await tester.runAsync(
        () => playKeywordRoam(captured, 'pl-kw-empty'),
      );

      expect(ok, isFalse);
      expect(player.queues, isEmpty);
      await tester.pump(const Duration(seconds: 6));
    });
  });

  group('playEffectiveQueue · 投屏 playMode 透传', () {
    testWidgets('playMode=shuffle 透传到投屏主通道(playContentOnPeer)', (
      tester,
    ) async {
      late _RecordingCastPeerController cast;
      late WidgetRef captured;
      await pumpApp(
        tester,
        _RefProbe(onRef: (WidgetRef ref) => captured = ref),
        overrides: <Override>[
          castPeerControllerProvider.overrideWith(() {
            cast = _RecordingCastPeerController();
            return cast;
          }),
          dlnaCastProvider.overrideWith(_IdleDlnaCastNotifier.new),
          playerProvider.overrideWith(() => _RecordingPlayer()),
        ],
      );

      final songs = <Song>[
        Song(id: 's1', title: 'A', artist: 'a'),
        Song(id: 's2', title: 'B', artist: 'b'),
      ];
      final ok = await tester.runAsync(
        () => playEffectiveQueue(
          captured,
          songs,
          origin: QueueOrigin(QueueOriginKind.playlist, 'pl-kw-abc'),
          playMode: 'shuffle',
        ),
      );

      expect(ok, isTrue);
      expect(cast.contentCalls, <String>['playlist:pl-kw-abc:s1:shuffle']);
      expect(cast.queueCalls, isEmpty);
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('首页平台推荐 · 关键词频道', () {
    testWidgets('关键词卡:点播放走漫游洗牌,点卡片进关键词详情页', (tester) async {
      const keyword = KeywordItem(
        id: 'kw-abc',
        raw: '抖音',
        name: '抖音',
        playlistCount: 1,
        songCount: 5,
        roamPlaylistId: 'pl-kw-abc',
      );
      final plRepo = _FakePlaylistRepository()
        ..songs = <Song>[Song(id: 'k1', title: 'K1', artist: 'a')];
      final player = _RecordingPlayer();
      AppLocalizations? loc;

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: <Override>[
            localRecommendChannelsProvider.overrideWith(
              (Ref ref) async => <LocalRecommendChannel>[
                LocalRecommendChannel(
                  source: 'keyword',
                  name: '类合歌单',
                  count: 1,
                  playlists: <LocalRecommendPlaylist>[
                    LocalRecommendPlaylist(
                      id: 'pl-kw-abc',
                      name: '抖音',
                      songCount: 3,
                      kind: 'keyword',
                    ),
                  ],
                ),
              ],
            ),
            playlistRepositoryProvider.overrideWithValue(plRepo),
            offlineCacheDaemonProvider.overrideWith(
              (ref) => _NoopOfflineCacheDaemon(ref),
            ),
            playerProvider.overrideWith(() => player),
            keywordPlaylistsProvider.overrideWith((
              Ref ref,
              KeywordPlaylistsQuery q,
            ) async {
              return const KeywordPlaylistsPage(
                keyword: keyword,
                total: 1,
                page: 1,
                pageSize: 25,
                items: <KeywordPlaylistItem>[
                  KeywordPlaylistItem(id: 'pl-hit', name: '抖音热歌合集', songCount: 8),
                ],
              );
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            locale: const Locale('zh', 'CN'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            builder: (BuildContext context, Widget? child) {
              loc = AppLocalizations.of(context);
              final media = MediaQuery.of(context);
              return MediaQuery(
                data: media.copyWith(disableAnimations: true),
                child: child!,
              );
            },
            home: const Scaffold(
              body: Padding(
                padding: EdgeInsets.all(16),
                child: LocalPlatformRecommendSection(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await drain(tester);

      // 关键词频道标题用本地化「关键词」,不拼「·平台推荐」后缀。
      expect(
        localChannelTitle(
          loc!,
          LocalRecommendChannel(
            source: 'keyword',
            name: '类合歌单',
            count: 0,
            playlists: <LocalRecommendPlaylist>[],
          ),
        ),
        '类合歌单',
      );
      expect(find.text('抖音'), findsOneWidget);

      // 点封面播放按钮 → 关键词漫游(洗牌播放动态歌单歌曲)。
      await tester.tap(find.bySemanticsLabel('播放歌单'));
      await drain(tester);
      expect(plRepo.getAllCalls, <String>['pl-kw-abc']);
      expect(player.queues.single, <String>['k1']);

      // 点卡片 → 关键词详情页(只显示命中歌单)。
      await tester.tap(find.text('抖音'));
      await drain(tester);
      expect(find.byType(KeywordDetailPage), findsOneWidget);
      expect(find.text('抖音热歌合集'), findsOneWidget);
      expect(find.text('随机漫游'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('频道标题可点击 → 进入该频道全部歌单页(展示后端全量,不受首页截断)', (tester) async {
      final plRepo = _FakePlaylistRepository();
      final player = _RecordingPlayer();
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: <Override>[
            localRecommendChannelsProvider.overrideWith(
              (Ref ref) async => <LocalRecommendChannel>[
                LocalRecommendChannel(
                  source: 'keyword',
                  pluginId: 'keyword-roam',
                  name: '类合歌单',
                  count: 1,
                  playlists: <LocalRecommendPlaylist>[
                    LocalRecommendPlaylist(
                      id: 'pl-kw-abc',
                      name: '抖音',
                      songCount: 3,
                      kind: 'keyword',
                    ),
                  ],
                ),
              ],
            ),
            localChannelProvider.overrideWith((
              Ref ref,
              LocalChannelQuery q,
            ) async {
              expect(q.pluginId, 'keyword-roam');
              expect(q.source, 'keyword');
              return LocalRecommendChannel(
                source: 'keyword',
                pluginId: 'keyword-roam',
                name: '类合歌单',
                count: 3,
                playlists: <LocalRecommendPlaylist>[
                  LocalRecommendPlaylist(
                    id: 'pl-kw-1',
                    name: '抖音',
                    songCount: 10,
                    kind: 'keyword',
                    playlistCount: 2,
                  ),
                  LocalRecommendPlaylist(
                    id: 'pl-kw-2',
                    name: '学习',
                    songCount: 0,
                    kind: 'keyword',
                    playlistCount: 0,
                  ),
                  LocalRecommendPlaylist(
                    id: 'pl-kw-3',
                    name: '美食',
                    songCount: 5,
                    kind: 'keyword',
                    playlistCount: 1,
                  ),
                ],
              );
            }),
            playlistRepositoryProvider.overrideWithValue(plRepo),
            offlineCacheDaemonProvider.overrideWith(
              (ref) => _NoopOfflineCacheDaemon(ref),
            ),
            playerProvider.overrideWith(() => player),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            locale: const Locale('zh', 'CN'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            builder: (BuildContext context, Widget? child) {
              final media = MediaQuery.of(context);
              return MediaQuery(
                data: media.copyWith(disableAnimations: true),
                child: child!,
              );
            },
            home: const Scaffold(
              body: Padding(
                padding: EdgeInsets.all(16),
                child: LocalPlatformRecommendSection(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await drain(tester);

      // 首页分区只展示截断后的 1 个歌单
      expect(find.text('抖音'), findsOneWidget);
      expect(find.text('学习'), findsNothing);

      // 点频道标题 → 频道全部歌单页
      await tester.tap(
        find.byKey(
          const ValueKey<String>('local-channel-title-keyword-keyword-roam'),
        ),
      );
      await drain(tester);

      expect(find.byType(LocalChannelPage), findsOneWidget);
      expect(find.text('3 个歌单'), findsOneWidget);
      expect(find.text('抖音'), findsOneWidget);
      expect(find.text('学习'), findsOneWidget);
      expect(find.text('美食'), findsOneWidget);
      expect(find.text('0 个歌单 · 0 首'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });
  });
}
